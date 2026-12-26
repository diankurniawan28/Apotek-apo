import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/obat_repository.dart';
import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/pengguna_repository.dart';
import '../../data/repositories/resep_repository.dart';
import '../../data/repositories/shift_repository.dart';
import '../../data/repositories/stok_repository.dart';
import '../../data/repositories/sync_db_helper.dart';
import '../../data/repositories/sync_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/sync_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/resep.dart';
import '../../domain/models/shift_kasir.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/kasir_foto.dart';
import '../../domain/utils/fefo_allocator.dart';
import '../../domain/utils/kepatuhan_evaluator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/barcode_scanner_service.dart';
import '../../services/document_printer_service.dart';
import '../../services/thermal_printer_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/kasir_action_bar.dart';
import '../../services/gemini_foto_service.dart';
import 'ai/foto.dart';
import 'ai/kasir_foto.dart';
import 'swamedikasi_screen.dart';
import 'kasir_checkout_screen.dart';

class _KasirCartLine {
  _KasirCartLine({
    required this.lineKey,
    required this.obat,
    required this.satuanList,
    required this.satuan,
    required this.qtyInput,
  });

  final String lineKey;
  Obat obat;
  List<SatuanObat> satuanList;
  SatuanObat satuan;
  int qtyInput;
  int diskonItem = 0;
  int satuanDropdownRev = 0;

  bool get satuanHilang => !satuanList.any((s) => s.id == satuan.id);

  int get qtyDasar => konversiKeSatuanDasar(
        qtyInput: qtyInput,
        faktorKeDasar: satuan.faktorKeDasar,
      );

  int get gross => qtyInput * satuan.hargaJual;

  int get subtotalItem => gross - diskonItem;

  CartItemRequest toRequest() => CartItemRequest(
        obat: obat,
        satuan: satuan,
        qtyInput: qtyInput,
        diskonItem: diskonItem,
      );
}

class KasirScreen extends StatefulWidget {
  const KasirScreen({
    super.key,
    required this.obatRepository,
    required this.stokRepository,
    required this.transaksiRepository,
    required this.pengaturanRepository,
    required this.thermalPrinterService,
    this.syncRepository,
    this.penggunaRepository,
    this.shiftRepository,
    this.resepRepository,
    this.pendingResepIdNotifier,
    this.documentPrinterService,
    this.barcodeScanner,
    this.clock,
    this.refreshSignal,
    this.onTransactionCompleted,
  });

  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final TransaksiRepository transaksiRepository;
  final PengaturanRepository pengaturanRepository;
  final ThermalPrinterService thermalPrinterService;
  final SyncRepository? syncRepository;
  final PenggunaRepository? penggunaRepository;
  final ShiftRepository? shiftRepository;
  final ResepRepository? resepRepository;
  final ValueNotifier<ResepDetail?>? pendingResepIdNotifier;
  final DocumentPrinterService? documentPrinterService;
  final BarcodeScanLauncher? barcodeScanner;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onTransactionCompleted;

  @override
  State<KasirScreen> createState() => _KasirScreenState();
}

class _KasirScreenState extends State<KasirScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  int _loadSeq = 0;

  bool _isLoading = true;
  String? _errorMessage;
  List<ObatSummary> _catalog = const <ObatSummary>[];
  final Map<String, List<BatchStokSummary>> _batchesByObat =
      <String, List<BatchStokSummary>>{};
  String? _batchesLoadedDateIso;

  final List<_KasirCartLine> _cart = <_KasirCartLine>[];
  String? _scanInfoBanner;
  int _lineCounter = 0;

  bool _companionLocked = false;
  bool _hasActiveUsers = false;
  ShiftKasir? _activeShift;
  Pengguna? _activePetugas;
  Pengguna? _activeApotekerJaga;
  ResepDetail? _attachedResep;

  bool get _shiftHasActiveApoteker {
    if (!_hasActiveUsers) return true;
    final today = _now();
    bool isLicensedApoteker(Pengguna? p) =>
        p != null &&
        p.isAktif &&
        p.peran.isApoteker &&
        p.hasValidSipaOn(today);
    return isLicensedApoteker(_activePetugas) ||
        isLicensedApoteker(_activeApotekerJaga);
  }

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onExternalRefresh);
    widget.pendingResepIdNotifier?.addListener(_onPendingResepChanged);
    _loadCatalog();
    final initialResepId = widget.pendingResepIdNotifier?.value;
    if (initialResepId != null) {
      _loadPendingResep(initialResepId);
    }
  }

  @override
  void didUpdateWidget(covariant KasirScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_onExternalRefresh);
      widget.refreshSignal?.addListener(_onExternalRefresh);
    }
    if (oldWidget.pendingResepIdNotifier != widget.pendingResepIdNotifier) {
      oldWidget.pendingResepIdNotifier?.removeListener(_onPendingResepChanged);
      widget.pendingResepIdNotifier?.addListener(_onPendingResepChanged);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    widget.refreshSignal?.removeListener(_onExternalRefresh);
    widget.pendingResepIdNotifier?.removeListener(_onPendingResepChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onPendingResepChanged() {
    final resepId = widget.pendingResepIdNotifier?.value;
    if (resepId != null) {
      _loadPendingResep(resepId);
    }
  }

  Future<void> _loadPendingResep(ResepDetail pilihan) async {
    final resepRepo = widget.resepRepository;
    if (resepRepo == null) return;
    widget.pendingResepIdNotifier?.value = null;
    try {
      final detail = await resepRepo.validasiSiapSerahKeKasir(pilihan.resep.id,
          versiDiperiksa: pilihan.versiDiperiksa);
      final newLines = <_KasirCartLine>[];
      final today = _now();
      for (final itemDetail in detail.items) {
        final obatWithSatuan = await widget.obatRepository.getObatWithSatuan(
          itemDetail.item.obatId,
        );
        if (obatWithSatuan == null || obatWithSatuan.satuanList.isEmpty) {
          throw const DomainValidationException(
            'Obat atau satuan resep tidak tersedia. Periksa master obat.',
          );
        }
        final satuan = obatWithSatuan.satuanList.firstWhere(
          (s) => s.id == itemDetail.item.satuanId,
          orElse: () => throw const DomainValidationException(
            'Satuan resep tidak cocok dengan obat. Periksa master obat.',
          ),
        );
        final batches = await widget.stokRepository.listBatchSummaries(
          obatWithSatuan.obat.id,
          hariIni: today,
        );
        _batchesByObat[obatWithSatuan.obat.id] = batches;
        newLines.add(
          _KasirCartLine(
            lineKey: 'line_${++_lineCounter}',
            obat: obatWithSatuan.obat,
            satuanList: obatWithSatuan.satuanList,
            satuan: satuan,
            qtyInput: itemDetail.item.qtyInput,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _attachedResep = detail;
        _cart
          ..clear()
          ..addAll(newLines);
        _deduplicateCartInPlace();
        _scanInfoBanner =
            'Resep ${detail.resep.nomorResep} (Pasien: ${detail.resep.namaPasien}) dimuat ke Kasir.';
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      _showSnack(e.message);
    } catch (e) {
      if (!mounted) return;
      _showSnack('Gagal memuat resep ke Kasir: $e');
    }
  }

  void _deduplicateCartInPlace() {
    final merged = <_KasirCartLine>[];
    for (final line in _cart) {
      final idx = merged.indexWhere(
        (m) => m.obat.id == line.obat.id && m.satuan.id == line.satuan.id,
      );
      if (idx >= 0) {
        final target = merged[idx];
        target.qtyInput += line.qtyInput;
        target.diskonItem += line.diskonItem;
      } else {
        merged.add(line);
      }
    }
    _cart
      ..clear()
      ..addAll(merged);
  }

  void _onExternalRefresh() {
    _loadCatalog();
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), _loadCatalog);
  }

  Future<void> _loadCatalog() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final today = _now();
      final todayIso = formatIsoDate(today);
      final res = await widget.obatRepository.listObatSummaries(
        hariIni: today,
        query: _searchController.text,
      );
      var companionLocked = false;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        final syncState = await syncRepo.getSyncState();
        companionLocked = syncState.deviceRole == DeviceRole.pendamping &&
            syncState.batasiTerkendaliUtama;
      }
      var hasActiveUsers = false;
      ShiftKasir? activeShift;
      Pengguna? activePetugas;
      Pengguna? activeApotekerJaga;
      final penggunaRepo = widget.penggunaRepository;
      final shiftRepo = widget.shiftRepository;
      if (penggunaRepo != null) {
        final activeUsers = await penggunaRepo.listPengguna(hanyaAktif: true);
        hasActiveUsers = activeUsers.isNotEmpty;
      }
      if (shiftRepo != null) {
        activeShift = await shiftRepo.getShiftAktif();
        if (activeShift != null && penggunaRepo != null) {
          activePetugas = await penggunaRepo.getPenggunaById(
            activeShift.penggunaId,
          );
          if (activeShift.apotekerJagaId != null) {
            activeApotekerJaga = await penggunaRepo.getPenggunaById(
              activeShift.apotekerJagaId!,
            );
          }
        }
      }
      if (!mounted || seq != _loadSeq) return;

      // Invalidate seluruh cache batch lama agar restock/void/SO langsung terbaca.
      final freshBatches = <String, List<BatchStokSummary>>{};
      final cartSnapshot = List<_KasirCartLine>.of(_cart);
      final removedObatNames = <String>[];
      final toRemove = <_KasirCartLine>[];

      for (final line in cartSnapshot) {
        final detail =
            await widget.obatRepository.getObatWithSatuan(line.obat.id);
        final batches = await widget.stokRepository.listBatchSummaries(
          line.obat.id,
          hariIni: today,
        );
        if (!mounted || seq != _loadSeq) return;
        if (detail == null ||
            !detail.obat.isAktif ||
            !detail.obat.statusDijual ||
            detail.satuanList.isEmpty) {
          toRemove.add(line);
          removedObatNames.add(line.obat.namaObat);
          continue;
        }
        line.obat = detail.obat;
        line.satuanList = detail.satuanList;
        final matched = detail.satuanList
            .cast<SatuanObat?>()
            .firstWhere((s) => s!.id == line.satuan.id, orElse: () => null);
        if (matched != null) {
          if (_berubah(line.satuan, matched)) {
            line.satuanList = [
              for (final s in detail.satuanList) s.id == matched.id ? line.satuan : s,
            ];
          } else {
            line.satuan = matched;
          }
        }
        freshBatches[line.obat.id] = batches;
      }

      setState(() {
        _batchesByObat
          ..clear()
          ..addAll(freshBatches);
        _batchesLoadedDateIso = todayIso;
        if (toRemove.isNotEmpty) {
          for (final r in toRemove) {
            _cart.remove(r);
          }
          _scanInfoBanner =
              'Item dikeluarkan dari keranjang karena diarsipkan/tidak dijual: ${removedObatNames.join(', ')}.';
        }
        _companionLocked = companionLocked;
        _hasActiveUsers = hasActiveUsers;
        _activeShift = activeShift;
        _activePetugas = activePetugas;
        _activeApotekerJaga = activeApotekerJaga;
        _catalog = res.items;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _errorMessage = 'Gagal memuat katalog kasir: $e';
        _isLoading = false;
      });
    }
  }

  Future<List<BatchStokSummary>> _ensureBatchesLoaded(String obatId) async {
    final today = _now();
    final todayIso = formatIsoDate(today);
    if (_batchesLoadedDateIso != todayIso) {
      _batchesByObat.clear();
      _batchesLoadedDateIso = todayIso;
    }
    final cached = _batchesByObat[obatId];
    if (cached != null) return cached;
    final loaded = await widget.stokRepository.listBatchSummaries(
      obatId,
      hariIni: today,
    );
    _batchesByObat[obatId] = loaded;
    return loaded;
  }

  int _totalQtyDasarInCartForObat(String obatId) {
    var total = 0;
    for (final line in _cart) {
      if (line.obat.id == obatId) {
        total += line.qtyDasar;
      }
    }
    return total;
  }

  bool _berubah(SatuanObat lama, SatuanObat baru) =>
      lama.hargaJual != baru.hargaJual ||
      lama.faktorKeDasar != baru.faktorKeDasar;

  Future<bool> _setujuiPerubahan(
    _KasirCartLine line,
    SatuanObat baru, {
    required int jumlah,
  }) async {
    final lama = line.satuan;
    final awal = line.qtyInput;
    final seq = _loadSeq;
    bool sudahAda() => lama.id != baru.id && _cart.any((other) =>
        other.obat.id == line.obat.id && other.satuan.id == baru.id);
    if (sudahAda()) {
      _showSnack('Satuan sudah ada di keranjang. Hapus baris lama lalu ubah jumlah pada baris yang sesuai.');
      return false;
    }
    final diskon = line.diskonItem;
    final subtotal = jumlah * baru.hargaJual - diskon;
    if (subtotal < 0) {
      _showSnack('Sesuaikan diskon item sebelum melanjutkan.');
      return false;
    }
    String rincian(SatuanObat s) =>
        '${formatRupiah(s.hargaJual)} per ${s.namaSatuan}, isi ${s.faktorKeDasar} ${line.obat.satuanDasar}';
    var selesai = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        void pilih(bool setuju) {
          if (selesai) return;
          selesai = true;
          Navigator.pop(ctx, setuju);
        }

        return AlertDialog(
          scrollable: true,
          title: Text(lama.id == baru.id
              ? 'Harga atau isi berubah' : 'Konfirmasi penggantian satuan'),
          content: Text('${line.obat.namaObat} (${line.obat.kodeSku})\n'
              'Keranjang: ${line.qtyInput} × ${rincian(lama)}\n'
              'Baru: $jumlah × ${rincian(baru)}\n'
              'Jumlah dasar: ${line.qtyDasar} → ${jumlah * baru.faktorKeDasar} ${line.obat.satuanDasar}\n'
              'Diskon item: ${formatRupiah(diskon)}\n'
              'Subtotal setelah diskon: ${formatRupiah(subtotal)}\n'
              'Gunakan nilai baru untuk seluruh baris ini?'),
          actions: [
            TextButton(onPressed: () => pilih(false), child: const Text('Batal')),
            FilledButton(onPressed: () => pilih(true), child: const Text('Setujui perubahan')),
          ],
        );
      },
    );
    bool masihSama() => mounted && seq == _loadSeq && _cart.contains(line) &&
        line.qtyInput == awal && line.satuan == lama && line.diskonItem == diskon && !sudahAda();
    if (ok != true || !masihSama()) return false;
    final batches = await widget.stokRepository.listBatchSummaries(
      line.obat.id, hariIni: _now(),
    );
    final detail = await widget.obatRepository.getObatWithSatuan(line.obat.id);
    if (!masihSama()) return false;
    if (detail == null || !detail.obat.isAktif || !detail.obat.statusDijual ||
        !detail.satuanList.any((s) => mapEquals(s.toDbMap(), baru.toDbMap()))) {
      _showSnack('Katalog berubah. Periksa kembali keranjang.');
      return false;
    }
    final diperlukan = _totalQtyDasarInCartForObat(line.obat.id) -
        line.qtyDasar + jumlah * baru.faktorKeDasar;
    if (!previewFefoAllocation(batches: batches, qtyDasarDiminta: diperlukan,
        hariIni: _now()).cukup) {
      _showSnack('Stok layak jual tidak cukup untuk isi baru.');
      return false;
    }
    setState(() {
      _batchesByObat[line.obat.id] = batches;
      line.obat = detail.obat;
      line.satuanList = detail.satuanList;
      line.satuan = baru;
      line.satuanDropdownRev++;
      line.qtyInput = jumlah;
    });
    return true;
  }

  Future<bool> _periksaKeranjang() async {
    final seq = _loadSeq;
    for (final line in List.of(_cart)) {
      final detail = await widget.obatRepository.getObatWithSatuan(line.obat.id);
      if (!mounted || seq != _loadSeq || !_cart.contains(line)) return false;
      final baru = detail?.satuanList.where((s) => s.id == line.satuan.id).firstOrNull;
      if (detail == null || !detail.obat.isAktif || !detail.obat.statusDijual) {
        _showSnack('Produk tidak tersedia. Periksa kembali keranjang.');
        return false;
      }
      if (baru == null) {
        setState(() => line.satuanList = detail.satuanList);
        _showSnack('Satuan tidak tersedia. Pilih ulang atau hapus item.');
        return false;
      }
      if (_berubah(line.satuan, baru) &&
          !await _setujuiPerubahan(line, baru, jumlah: line.qtyInput)) {
        return false;
      }
    }
    return mounted && _cart.isNotEmpty && seq == _loadSeq;
  }

  Future<void> _addSummaryToCart(
    ObatSummary summary, {
    SatuanObat? preferredSatuan,
    String? scannedBatchNumber,
    int? photoSequence,
  }) async {
    final obat = summary.obat;
    if (!obat.isAktif) {
      _showSnack('Obat "${obat.namaObat}" sedang diarsipkan.');
      return;
    }
    if (!obat.statusDijual) {
      _showSnack('Obat "${obat.namaObat}" berstatus Tidak Dijual.');
      return;
    }
    if (summary.satuanList.isEmpty) {
      _showSnack('Obat "${obat.namaObat}" belum memiliki satuan jual.');
      return;
    }
    final isTerkendali = isObatTerkendali(
      golonganObat: obat.golonganObat,
      jenisSp: obat.jenisSp,
    );
    if (_companionLocked && isTerkendali) {
      _showSnack(
        'Obat terkendali "${obat.namaObat}" (NPP/OOT/Prekursor) dikunci di Perangkat Pendamping. Proses di Perangkat Utama atau minta APJ membuka kunci sementara di menu Sinkronisasi.',
      );
      return;
    }
    final isObatResepKetat = obat.wajibResep && !obat.isOwa;
    if (_hasActiveUsers && isObatResepKetat) {
      if (_activePetugas?.peran == PeranPengguna.kasir) {
        _showSnack(
          'Peran Kasir tidak berwenang memilih atau menyerahkan obat keras/resep. Wewenang ada pada APJ atau Apoteker Pendamping ber-SIPA aktif.',
        );
        return;
      }
      if (!_shiftHasActiveApoteker) {
        _showSnack(
          'Shift aktif tidak memiliki Apoteker ber-SIPA. Obat keras/NPP/psikotropika/OOT keras diblokir; hanya Obat Bebas dan OBT yang diizinkan.',
        );
        return;
      }
      if (_attachedResep == null) {
        _showSnack(
          'Obat keras/NPP/psikotropika/OOT keras hanya dapat diserahkan melalui Resep terskrin. Buka tab Resep lalu pilih "Serahkan ke Kasir".',
        );
        return;
      }
    }

    final candidateSatuan = preferredSatuan ??
        summary.satuanList.firstWhere(
          (s) => s.isSatuanJualDefault,
          orElse: () => summary.satuanList.first,
        );
    var targetSatuan = summary.satuanList.firstWhere(
      (s) => s.id == candidateSatuan.id,
      orElse: () => summary.satuanList.first,
    );

    final batches = await _ensureBatchesLoaded(obat.id);
    if (!mounted) return;
    if (photoSequence != null && !_fotoAktif(photoSequence)) return;
    final availableLayak = batches
        .where((b) => b.bisaDijualFefo)
        .fold<int>(0, (sum, b) => sum + b.saldoAktif);

    final alreadyInCart = _totalQtyDasarInCartForObat(obat.id);
    final remainingLayak = availableLayak - alreadyInCart;
    String? autoFallbackMsg;

    if (preferredSatuan == null &&
        remainingLayak > 0 &&
        remainingLayak < targetSatuan.faktorKeDasar) {
      final fitting = summary.satuanList
          .where((s) => s.faktorKeDasar <= remainingLayak)
          .toList()
        ..sort((a, b) => b.faktorKeDasar.compareTo(a.faktorKeDasar));
      if (fitting.isNotEmpty) {
        final originalSatuan = targetSatuan;
        targetSatuan = fitting.first;
        autoFallbackMsg =
            'Sisa stok layak jual "${obat.namaObat}" ($remainingLayak ${obat.satuanDasar}) tidak cukup untuk 1 ${originalSatuan.namaSatuan}; otomatis dipilih ${targetSatuan.namaSatuan}.';
      }
    }

    final existing = _cart.where(
      (c) => c.obat.id == obat.id && c.satuan.id == targetSatuan.id,
    ).firstOrNull;
    final jumlah = (existing?.qtyInput ?? 0) + 1;
    final neededAfterAdd = alreadyInCart - (existing?.qtyDasar ?? 0) +
        jumlah * targetSatuan.faktorKeDasar;

    if (availableLayak < neededAfterAdd) {
      _showSnack(
        'Stok layak jual "${obat.namaObat}" tidak cukup (tersedia $availableLayak ${obat.satuanDasar}, butuh $neededAfterAdd ${obat.satuanDasar}).',
      );
      return;
    }

    if (existing != null && _berubah(existing.satuan, targetSatuan)) {
      await _setujuiPerubahan(existing, targetSatuan, jumlah: jumlah);
      return;
    }

    String? batchMismatchMsg;
    if (scannedBatchNumber != null && scannedBatchNumber.trim().isNotEmpty) {
      final eligibleFefo = batches.where((b) => b.bisaDijualFefo).toList()
        ..sort((a, b) => compareBatchFefo(a.batch, b.batch));
      if (eligibleFefo.isNotEmpty &&
          eligibleFefo.first.batch.nomorBatch != scannedBatchNumber.trim()) {
        batchMismatchMsg =
            'Info scan: Batch ${scannedBatchNumber.trim()} berbeda dengan batch FEFO terdepan (${eligibleFefo.first.batch.nomorBatch}). Alokasi tetap mengikuti FEFO.';
      }
    }

    if (autoFallbackMsg != null) {
      _showSnack(autoFallbackMsg);
    }

    setState(() {
      _scanInfoBanner = batchMismatchMsg ?? autoFallbackMsg;
      if (existing != null) {
        existing.qtyInput++;
      } else {
        _cart.add(
          _KasirCartLine(
            lineKey: 'line_${++_lineCounter}',
            obat: obat,
            satuanList: summary.satuanList,
            satuan: targetSatuan,
            qtyInput: 1,
          ),
        );
      }
    });
  }

  bool _membacaFoto = false;

  bool _fotoAktif(int sequence) => mounted && sequence == _loadSeq &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<void> _cariFoto() async {
    if (_membacaFoto) return;
    _membacaFoto = true;
    FocusScope.of(context).unfocus();
    if (_searchDebounce?.isActive == true) {
      _searchDebounce!.cancel();
      _loadCatalog();
    }
    final sequence = _loadSeq;
    try {
      final draft = await Navigator.push<AiDraft>(context, MaterialPageRoute(
        builder: (_) => const FotoPage(AiDraftKind.produk, jalur: FotoJalur.kasir),
      ));
      if (!_fotoAktif(sequence) || draft == null) return;
      final katalog = await widget.obatRepository.listObatSummaries(hariIni: _now());
      if (!mounted || !_fotoAktif(sequence)) return;
      final pilihan = cocokkanFoto(draft.fields, katalog.items).toList();
      if (pilihan.isEmpty) {
        _showSnack('Kemasan tidak cocok. Ketik nama obat atau scan kode.');
        return;
      }
      final hasil = await Navigator.push<PilihanFoto>(context,
          MaterialPageRoute(builder: (_) => PilihKemasanPage(pilihan)));
      if (hasil == null || !_fotoAktif(sequence)) return;

      final id = hasil.produk.obat.id;
      final terbaru = await widget.obatRepository.getObatSummary(id, hariIni: _now());
      if (!_fotoAktif(sequence)) return;
      if (terbaru == null ||
          !mapEquals(terbaru.obat.toDbMap(), hasil.produk.obat.toDbMap()) ||
          !terbaru.satuanList.any((s) => mapEquals(s.toDbMap(), hasil.satuan.toDbMap()))) {
        _showSnack('Katalog berubah. Cari ulang obat sebelum menambah.');
        return;
      }
      _batchesByObat.remove(id);
      await _addSummaryToCart(terbaru,
          preferredSatuan: hasil.satuan, photoSequence: sequence);
    } catch (_) {
      if (_fotoAktif(sequence)) _showSnack('Foto tidak tersedia. Ketik nama obat atau scan kode.');
    } finally {
      _membacaFoto = false;
    }
  }

  Future<void> _scanDanTambah() async {
    final launcher = widget.barcodeScanner ?? openDefaultBarcodeScanner;
    final raw = await launcher(context, title: 'Scan Barcode / QR di Kasir');
    if (!mounted || raw == null || raw.trim().isEmpty) return;

    final lookup = await widget.obatRepository.findObatByScannedBarcode(
      raw,
      hariIni: _now(),
      includeArchived: true,
    );
    if (!mounted) return;

    if (lookup == null) {
      _showSnack('Barcode atau kode BPOM hasil scan tidak ditemukan.');
      return;
    }

    final summary = lookup.obatSummary;
    if (!summary.obat.isAktif) {
      _showSnack('Obat "${summary.obat.namaObat}" sedang diarsipkan.');
      return;
    }
    if (!summary.obat.statusDijual) {
      _showSnack('Obat "${summary.obat.namaObat}" berstatus Tidak Dijual.');
      return;
    }

    SatuanObat? chosenSatuan = lookup.matchedSatuan;
    if (chosenSatuan == null && summary.satuanList.length > 1) {
      chosenSatuan = await _pickSatuanDialog(summary);
      if (!mounted || chosenSatuan == null) return;
    }

    await _addSummaryToCart(
      summary,
      preferredSatuan: chosenSatuan,
      scannedBatchNumber: lookup.parsed.batchNumber,
    );
  }

  Future<SatuanObat?> _pickSatuanDialog(ObatSummary summary) {
    return showDialog<SatuanObat>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Pilih Satuan - ${summary.obat.namaObat}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: summary.satuanList.map((s) {
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${s.namaSatuan}${s.isSatuanJualDefault ? ' (Default)' : ''}',
              ),
              subtitle: Text(
                'Isi ${s.faktorKeDasar} ${summary.obat.satuanDasar} | ${formatRupiah(s.hargaJual)}',
              ),
              trailing: const Icon(Icons.add_circle_outline),
              onTap: () => Navigator.of(ctx).pop(s),
            );
          }).toList(),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
        ],
      ),
    );
  }

  void _ubahQty(_KasirCartLine line, int delta) {
    final nextQty = line.qtyInput + delta;
    if (nextQty <= 0) {
      setState(() => _cart.remove(line));
      return;
    }
    if (delta > 0) {
      final batches = _batchesByObat[line.obat.id] ?? const <BatchStokSummary>[];
      final availableLayak = batches
          .where((b) => b.bisaDijualFefo)
          .fold<int>(0, (sum, b) => sum + b.saldoAktif);
      final currentOthers =
          _totalQtyDasarInCartForObat(line.obat.id) - line.qtyDasar;
      final needed = currentOthers + (nextQty * line.satuan.faktorKeDasar);
      if (needed > availableLayak) {
        _showSnack(
          'Stok layak jual "${line.obat.namaObat}" tidak mencukupi ($availableLayak ${line.obat.satuanDasar}).',
        );
        return;
      }
    }
    if (line.diskonItem > nextQty * line.satuan.hargaJual) {
      _showSnack('Sesuaikan diskon item sebelum mengurangi jumlah.');
      return;
    }
    setState(() => line.qtyInput = nextQty);
  }

  Future<void> _editDiskonItem(_KasirCartLine line) async {
    final ctrl = TextEditingController(text: '${line.diskonItem}');
    String? dialogError;
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: ctrl.dispose,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text('Diskon Item (${line.obat.namaObat})'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Subtotal kotor: ${formatRupiah(line.gross)}'),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Diskon Item (Rp)',
                    prefixText: 'Rp ',
                  ),
                ),
                if (dialogError != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style:
                        const TextStyle(color: AppTheme.dangerRed, fontSize: 12),
                  ),
                ],
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Batal'),
              ),
              ElevatedButton(
                onPressed: () {
                  try {
                    final val =
                        parseRupiahInput(ctrl.text, fieldName: 'Diskon');
                    if (val > line.gross) {
                      setDialogState(
                        () => dialogError =
                            'Diskon tidak boleh melebihi subtotal item.',
                      );
                      return;
                    }
                    Navigator.of(ctx).pop(val);
                  } on DomainValidationException catch (e) {
                    setDialogState(() => dialogError = e.message);
                  }
                },
                child: const Text('Terapkan'),
              ),
            ],
          ),
        ),
      ),
    );
    if (result != null && mounted) {
      setState(() => line.diskonItem = result);
    }
  }

  Map<String, List<FefoAllocationItem>> _computeSequentialFefoPreviews() {
    final result = <String, List<FefoAllocationItem>>{};
    final today = _now();
    final workingBatchesByObat = <String, List<BatchStokSummary>>{
      for (final entry in _batchesByObat.entries)
        entry.key: List<BatchStokSummary>.from(entry.value),
    };

    for (final line in _cart) {
      final batches = workingBatchesByObat[line.obat.id];
      if (batches == null) {
        result[line.lineKey] = const <FefoAllocationItem>[];
        continue;
      }
      final sisa = line.qtyDasar - _sudahDiracik(line.obat.id, line.satuan.id);
      if (sisa <= 0) {
        result[line.lineKey] = const <FefoAllocationItem>[];
        continue;
      }
      final preview = previewFefoAllocation(
        batches: batches,
        qtyDasarDiminta: sisa,
        hariIni: today,
      );
      result[line.lineKey] = preview.items;
      final sisaById = <String, int>{
        for (final alloc in preview.items)
          alloc.batchSummary.batch.id: alloc.saldoSesudah,
      };
      workingBatchesByObat[line.obat.id] = batches.map((b) {
        final nextSaldo = sisaById[b.batch.id];
        if (nextSaldo == null) return b;
        return BatchStokSummary(
          batch: b.batch,
          saldoAktif: nextSaldo,
          saldoKarantina: b.saldoKarantina,
          sisaHari: b.sisaHari,
          statusEd: b.statusEd,
        );
      }).toList();
    }
    return result;
  }

  int _sudahDiracik(String obatId, [String? satuanId]) {
    final resep = _attachedResep;
    if (resep == null) return 0;
    return resep.items.where((r) => r.item.obatId == obatId &&
        (satuanId == null || r.item.satuanId == satuanId) &&
        r.item.isRacikan && r.racikan?.isAktif == true)
        .fold<int>(0, (n, r) => n + r.item.qtyDasar);
  }

  bool _isCartStockEnough(EvaluasiKepatuhan evaluasi) {
    if (_cart.isEmpty) return false;
    final today = _now();
    for (final entry in evaluasi.totalQtyDasarPerObat.entries) {
      final batches = _batchesByObat[entry.key];
      if (batches == null) return false;
      final sisa = entry.value - _sudahDiracik(entry.key);
      if (sisa <= 0) continue;
      final preview = previewFefoAllocation(
        batches: batches,
        qtyDasarDiminta: sisa,
        hariIni: today,
      );
      if (!preview.cukup) return false;
    }
    return true;
  }

  bool _checkoutOpening = false;
  bool _memeriksaKeranjang = false;

  Future<void> _lanjutCheckout() async {
    if (_memeriksaKeranjang || _checkoutOpening || _cart.isEmpty) return;
    if (_hasActiveUsers && _activeShift == null) {
      _showSnack(
        'Belum ada shift kasir yang dibuka. Buka shift terlebih dahulu di tab Shift & Pengguna sebelum mencatat penjualan.',
      );
      return;
    }
    _memeriksaKeranjang = true;
    try {
      if (!await _periksaKeranjang() || !mounted) return;
      final terkait = _attachedResep;
      if (terkait != null) {
        await widget.resepRepository!.validasiSiapSerahKeKasir(terkait.resep.id,
            versiDiperiksa: terkait.versiDiperiksa);
        if (!mounted || terkait != _attachedResep) return;
      }
    } on DomainValidationException catch (e) {
      if (mounted) _showSnack(e.message);
      return;
    } catch (_) {
      if (mounted) _showSnack('Gagal memeriksa keranjang. Coba lagi.');
      return;
    } finally {
      _memeriksaKeranjang = false;
    }
    final resep = _attachedResep;
    final requests = _cart.map((l) => l.toRequest()).toList();
    final evaluasi = evaluasiKepatuhanKeranjang(requests);
    if (resep != null) {
      try {
        evaluasi.validasiPenyerahanPenuh(resep.items.map((row) => row.item), requests);
      } on DomainValidationException catch (e) {
        _showSnack(e.message);
        return;
      }
    }
    setState(() => _checkoutOpening = true);
    if (_hasActiveUsers &&
        (evaluasi.requiresResep || evaluasi.requiresNppOotKerasCheck)) {
      if (!_shiftHasActiveApoteker) {
        setState(() => _checkoutOpening = false);
        _showSnack(
          'Penyerahan obat keras/NPP/psikotropika/OOT keras ditolak karena tidak ada Apoteker ber-SIPA pada shift aktif.',
        );
        return;
      }
      if (_attachedResep == null) {
        setState(() => _checkoutOpening = false);
        _showSnack(
          'Penjualan obat keras/NPP/psikotropika/OOT keras wajib melalui Resep terskrin di tab Resep.',
        );
        return;
      }
    }
    bool? completed;
    try {
      final pengaturan = await widget.pengaturanRepository.getPengaturan();
      if (!mounted) return;
      completed = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => KasirCheckoutScreen(
            items: requests,
            evaluasi: evaluasi,
            pengaturan: pengaturan,
            transaksiRepository: widget.transaksiRepository,
            pengaturanRepository: widget.pengaturanRepository,
            thermalPrinterService: widget.thermalPrinterService,
            documentPrinterService: widget.documentPrinterService,
            resepDetail: resep,
            resepRepository: widget.resepRepository,
            activeShift: _activeShift,
            activePetugas: _activePetugas,
            clock: widget.clock,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        _showSnack('Gagal membuka layar checkout: $e');
      }
      return;
    } finally {
      if (mounted) {
        setState(() => _checkoutOpening = false);
      } else {
        _checkoutOpening = false;
      }
    }
    if (!mounted) return;
    if (completed == true) {
      setState(() {
        _cart.clear();
        _attachedResep = null;
        _scanInfoBanner = null;
      });
      await _loadCatalog();
      widget.onTransactionCompleted?.call();
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final requests = _cart.map((c) => c.toRequest()).toList();
    final evaluasi = _cart.isEmpty ? null : evaluasiKepatuhanKeranjang(requests);
    final subtotal = _cart.fold<int>(0, (sum, c) => sum + c.subtotalItem);
    final totalQtyInput = _cart.fold<int>(0, (sum, c) => sum + c.qtyInput);
    final canCheckout = evaluasi != null &&
        !_cart.any((line) => line.satuanHilang) && _isCartStockEnough(evaluasi);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kasir Apotek'),
        actions: <Widget>[
          if (widget.penggunaRepository case final pengguna?)
            IconButton(
              tooltip: 'Swamedikasi',
              icon: const Icon(Icons.medical_services_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => SwamedikasiScreen(
                  repository: widget.transaksiRepository.swamedikasi,
                  penggunaRepository: pengguna,
                  transaksiRepository: widget.transaksiRepository,
                  obatRepository: widget.obatRepository,
                  onPenjualan: () {
                    if (!mounted) return;
                    _loadCatalog();
                    widget.onTransactionCompleted?.call();
                  },
                )),
              ),
            ),
          if (_cart.isNotEmpty)
            IconButton(
              tooltip: 'Kosongkan Keranjang',
              onPressed: () => setState(() {
                _cart.clear();
                _scanInfoBanner = null;
              }),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: Column(
        children: [
          _buildSearchBar(),
          if (_isLoading && _catalog.isNotEmpty) const LinearProgressIndicator(),
          Expanded(child: _buildBody(evaluasi)),
          KasirActionBar(
            caption: _cart.isEmpty ? 'Keranjang kosong' : 'Subtotal · $totalQtyInput item',
            amount: formatRupiah(subtotal),
            action: 'Bayar',
            actionKey: const ValueKey<String>('kasir_bayar'),
            isSaving: _checkoutOpening,
            onPressed: canCheckout ? _lanjutCheckout : null,
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Material(
      color: AppTheme.surfaceWhite,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                onChanged: (_) => _onSearchChanged(),
                onSubmitted: (_) {
                  _searchDebounce?.cancel();
                  _loadCatalog();
                },
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Cari obat',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Hapus pencarian',
                          onPressed: () {
                            _searchDebounce?.cancel();
                            _searchController.clear();
                            _loadCatalog();
                          },
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            for (final (label, icon, action) in [
              ('Foto', Icons.photo_camera_outlined, _cariFoto),
              ('Scan', Icons.qr_code_scanner, _scanDanTambah),
            ])
              Tooltip(
                message: label == 'Scan' ? 'Scan Barcode / QR' : 'Foto kemasan',
                child: TextButton(
                  onPressed: action,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 20),
                    Text(label),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(EvaluasiKepatuhan? evaluasi) {
    if (_isLoading && _catalog.isEmpty) {
      return const Center(child: CircularProgressIndicator(semanticsLabel: 'Memuat katalog'));
    }
    if (_errorMessage != null && _catalog.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.error_outline,
                size: 44,
                color: AppTheme.dangerRed,
              ),
              const SizedBox(height: 12),
              Text(_errorMessage!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: _loadCatalog,
                child: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }

    final fefoPreviews = _computeSequentialFefoPreviews();
    final mencari = _searchController.text.trim().isNotEmpty;
    final keranjang =
        evaluasi == null ? null : _buildCartSection(evaluasi, fefoPreviews);

    return RefreshIndicator(
      onRefresh: _loadCatalog,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: <Widget>[
          if (_companionLocked) ...<Widget>[
            const InfoBannerBox(
              key: ValueKey<String>('kasir_companion_lock_banner'),
              isWarning: true,
              icon: Icons.lock_outline,
              text:
                  'Kunci Perangkat Pendamping aktif: penjualan offline obat terkendali (NPP/OOT/Prekursor) dibatasi ke Perangkat Utama. Obat Bebas dan OBT non-terkendali tetap dapat dilayani.',
            ),
            const SizedBox(height: 10),
          ],
          if (_hasActiveUsers) ...<Widget>[
            if (_activeShift == null)
              const InfoBannerBox(
                key: ValueKey<String>('kasir_no_shift_banner'),
                isWarning: true,
                icon: Icons.schedule_outlined,
                text:
                    'Belum ada shift kasir aktif. Buka shift terlebih dahulu di tab Shift & Pengguna sebelum mencatat transaksi.',
              )
            else
              InfoBannerBox(
                key: const ValueKey<String>('kasir_active_shift_banner'),
                isWarning: !_shiftHasActiveApoteker,
                icon: _shiftHasActiveApoteker
                    ? Icons.verified_user_outlined
                    : Icons.warning_amber_rounded,
                text:
                    '${_activeShift!.nomorShift} aktif · ${_activePetugas?.nama ?? '-'}'
                    '${_activeApotekerJaga != null ? '\nApoteker jaga: ${_activeApotekerJaga!.nama}' : ''}'
                    '${!_shiftHasActiveApoteker ? '\nTanpa apoteker ber-SIPA. Obat yang memerlukan apoteker diblokir.' : ''}',
              ),
            const SizedBox(height: 10),
          ],
          if (_attachedResep != null) ...<Widget>[
            Card(
              color: const Color(0xFFEFF6FF),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.medical_information_outlined,
                      color: AppTheme.brandBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Resep Terskrin: ${_attachedResep!.resep.nomorResep} | Pasien: ${_attachedResep!.resep.namaPasien} | Dokter: ${_attachedResep!.resep.namaDokter}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _attachedResep = null;
                        _cart.clear();
                      }),
                      child: const Text('Lepas'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (_scanInfoBanner != null) ...<Widget>[
            const SizedBox(height: 10),
            InfoBannerBox(
              text: _scanInfoBanner!,
              icon: Icons.info_outline,
            ),
          ],
          if (_errorMessage != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text(_errorMessage!),
                trailing: IconButton(
                  onPressed: _loadCatalog,
                  tooltip: 'Coba Lagi',
                  icon: const Icon(Icons.refresh),
                ),
              ),
            ),
          if (!mencari && keranjang != null) keranjang,
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text('Katalog obat', style: Theme.of(context).textTheme.titleMedium),
          ),
          if (_catalog.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(
                      mencari
                          ? 'Tidak ada obat yang cocok.'
                          : 'Katalog siap jual kosong. Tambah obat di Beranda → Lihat stok.',
                    ),
                    if (mencari)
                      TextButton(
                        onPressed: () {
                          _searchDebounce?.cancel();
                          _searchController.clear();
                          _loadCatalog();
                        },
                        child: const Text('Hapus pencarian'),
                      ),
                  ],
                ),
              ),
            )
          else
            ..._catalog.map(_buildCatalogCard),
          if (mencari && keranjang != null) keranjang,
        ],
      ),
    );
  }

  Widget _buildCartSection(
    EvaluasiKepatuhan evaluasi,
    Map<String, List<FefoAllocationItem>> fefoPreviews,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Keranjang Penjualan',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                StatusPill(
                  text: evaluasi.kategori.label,
                  color: const Color(0xFF1E40AF),
                ),
              ],
            ),
            if (evaluasi.hasLasa ||
                evaluasi.hasColdChain ||
                evaluasi.requiresFullOwaResep) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  if (evaluasi.hasLasa)
                    const StatusPill(
                      text: 'Cek Ganda LASA',
                      color: Color(0xFFB45309),
                      filled: true,
                    ),
                  if (evaluasi.hasColdChain)
                    const StatusPill(
                      text: 'Rantai Dingin (2-8 C / Beku)',
                      color: Color(0xFF0369A1),
                      filled: true,
                    ),
                  if (evaluasi.owaMelebihiBatas.isNotEmpty)
                    const StatusPill(
                      text: 'OWA > Batas: Wajib Resep',
                      color: AppTheme.dangerRed,
                      filled: true,
                    ),
                  if (evaluasi.owaTanpaBatas.isNotEmpty)
                    const StatusPill(
                      text: 'OWA Tanpa Batas: Wajib Resep',
                      color: AppTheme.dangerRed,
                      filled: true,
                    ),
                ],
              ),
              if (evaluasi.owaTanpaBatas.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                const InfoBannerBox(
                  isWarning: true,
                  icon: Icons.warning_amber_rounded,
                  text:
                      'Batas maksimal OWA belum diisi di Master Obat — penyerahan tanpa resep dinonaktifkan. Hanya dapat diproses dengan resep dokter lengkap sampai batas OWA dilengkapi.',
                ),
              ],
            ],
            const SizedBox(height: 10),
            const Divider(height: 1, color: AppTheme.borderSubtle),
            const SizedBox(height: 10),
            ..._cart.map((line) {
              final allocs = fefoPreviews[line.lineKey] ?? const <FefoAllocationItem>[];
              final obat = line.obat;
              final kekuatanBentuk = <String>[
                if ((obat.kekuatan ?? '').isNotEmpty) obat.kekuatan!,
                if ((obat.bentukSediaan ?? '').isNotEmpty) obat.bentukSediaan!,
              ].join(' ');

              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                obat.namaObat,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                ),
                              ),
                              if (kekuatanBentuk.isNotEmpty)
                                Text(
                                  kekuatanBentuk,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: obat.isLasa
                                        ? FontWeight.w800
                                        : FontWeight.w400,
                                    color: obat.isLasa
                                        ? const Color(0xFFB45309)
                                        : AppTheme.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Hapus item',
                          onPressed: () => setState(() => _cart.remove(line)),
                          icon: const Icon(
                            Icons.delete_outline,
                            color: AppTheme.dangerRed,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (line.satuanHilang) ...[
                      Text('${line.satuan.namaSatuan} (isi ${line.satuan.faktorKeDasar} '
                          '${obat.satuanDasar}, ${formatRupiah(line.satuan.hargaJual)}) '
                          'tidak tersedia. Pilih ulang satuan atau hapus item.',
                          style: const TextStyle(color: AppTheme.dangerRed)),
                      for (final s in line.satuanList)
                        OutlinedButton(
                          onPressed: () => _setujuiPerubahan(line, s, jumlah: line.qtyInput),
                          child: Text('Pilih ${s.namaSatuan} (isi ${s.faktorKeDasar} '
                              '${obat.satuanDasar}) · ${formatRupiah(s.hargaJual)}'),
                        ),
                    ] else
                      DropdownButtonFormField<String>(
                        key: ValueKey<String>(
                          '${line.lineKey}_${line.satuan.id}_${line.satuanDropdownRev}',
                        ),
                        initialValue: line.satuan.id,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Satuan',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        items: line.satuanList
                            .map(
                              (s) => DropdownMenuItem<String>(
                                value: s.id,
                                child: Text(
                                  '${s.namaSatuan} (${formatRupiah(s.hargaJual)})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (val) async {
                          if (val == null || val == line.satuan.id) return;
                          final picked = line.satuanList.where((s) => s.id == val).firstOrNull;
                          // DropdownButtonFormField mencatat pilihan sebelum konfirmasi kasir.
                          setState(() => line.satuanDropdownRev++);
                          if (picked == null) return;
                          try {
                            await _setujuiPerubahan(line, picked, jumlah: line.qtyInput);
                          } catch (_) {
                            if (mounted) _showSnack('Gagal memeriksa satuan. Coba lagi.');
                          }
                        },
                      ),
                    Row(
                      children: [
                        const Expanded(child: Text('Jumlah')),
                        IconButton.outlined(
                          tooltip: 'Kurangi',
                          onPressed: () => _ubahQty(line, -1),
                          icon: const Icon(Icons.remove),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            '${line.qtyInput}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton.outlined(
                          tooltip: 'Tambah',
                          onPressed: () => _ubahQty(line, 1),
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'FEFO: ${allocs.isEmpty ? (_sudahDiracik(line.obat.id, line.satuan.id) > 0 ? 'Bahan sudah diracik' : 'Stok kurang') : allocs.map((a) => '${a.batchSummary.batch.nomorBatch} (${a.qtyDasarDiambil})').join(', ')}'
                      '${(line.obat.lokasiRak ?? '').trim().isEmpty ? '' : ' · Rak ${line.obat.lokasiRak!.trim()}'}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: () => _editDiskonItem(line),
                          child: Text(
                            line.diskonItem > 0
                                ? 'Diskon -${formatRupiah(line.diskonItem)}'
                                : '+ Diskon',
                          ),
                        ),
                        Text(
                          formatRupiah(line.subtotalItem),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildCatalogCard(ObatSummary summary) {
    final obat = summary.obat;
    final blockedCompanion = _companionLocked &&
        isObatTerkendali(golonganObat: obat.golonganObat, jenisSp: obat.jenisSp);
    final blockedResepKetat = _hasActiveUsers &&
        obat.wajibResep &&
        !obat.isOwa &&
        _attachedResep == null;
    final blockedByRoleOrShift = _hasActiveUsers &&
        obat.wajibResep &&
        !obat.isOwa &&
        (_activePetugas?.peran == PeranPengguna.kasir ||
            !_shiftHasActiveApoteker);
    final canSell = obat.isAktif &&
        obat.statusDijual &&
        summary.totalStokLayakJual > 0 &&
        summary.satuanList.isNotEmpty &&
        !blockedCompanion &&
        !blockedResepKetat &&
        !blockedByRoleOrShift;
    final defaultSatuan = summary.satuanList.isNotEmpty
        ? summary.satuanList.firstWhere(
            (s) => s.isSatuanJualDefault,
            orElse: () => summary.satuanList.first,
          )
        : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      obat.namaObat,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Layak jual: ${summary.totalStokLayakJual} ${obat.satuanDasar} | ${defaultSatuan != null ? '${formatRupiah(defaultSatuan.hargaJual)}/${defaultSatuan.namaSatuan}' : formatRupiah(obat.hargaJualDasar)}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: <Widget>[
                        GolonganBadge(golongan: obat.golonganObat),
                        if (obat.isOwa)
                          const StatusPill(
                            text: 'OWA',
                            color: Color(0xFF0F766E),
                          ),
                        if (obat.isLasa)
                          const StatusPill(
                            text: 'LASA',
                            color: Color(0xFFB45309),
                          ),
                        if (obat.kondisiSuhu == KondisiSuhu.dinginKulkas ||
                            obat.kondisiSuhu == KondisiSuhu.beku)
                          StatusPill(
                            text: obat.kondisiSuhu.shortLabel,
                            color: const Color(0xFF0369A1),
                          ),
                        if (!obat.statusDijual)
                          const StatusPill(
                            text: 'Tidak Dijual',
                            color: Color(0xFF9A3412),
                          ),
                        if (blockedCompanion)
                          const StatusPill(
                            text: 'Dikunci (Pendamping)',
                            color: AppTheme.dangerRed,
                          ),
                        if (blockedResepKetat || blockedByRoleOrShift)
                          const StatusPill(
                            text: 'Lewat Tab Resep',
                            color: AppTheme.dangerRed,
                          ),
                        if (summary.edTerdekatIso != null &&
                            summary.statusEdTerdekat != null)
                          StatusPill(
                            text: 'ED ${formatTanggalId(summary.edTerdekatIso!)}',
                            color: colorForStatusEd(summary.statusEdTerdekat!),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ElevatedButton(
                    onPressed: canSell ? () => _addSummaryToCart(summary) : null,
                    child: const Text('+ Tambah'),
                  ),
                  if (canSell && summary.satuanList.length > 1)
                    TextButton(
                      onPressed: () async {
                        final picked = await _pickSatuanDialog(summary);
                        if (picked != null && mounted) {
                          await _addSummaryToCart(
                            summary,
                            preferredSatuan: picked,
                          );
                        }
                      },
                      child: const Text(
                        'Pilih Satuan',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
