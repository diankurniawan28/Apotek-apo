import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/shift_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/shift_kasir.dart';
import '../../../domain/utils/etiket_and_docs_pdf_layout.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../services/document_printer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';

class ShiftHubScreen extends StatefulWidget {
  const ShiftHubScreen({
    super.key,
    required this.shiftRepository,
    required this.penggunaRepository,
    required this.pengaturanRepository,
    required this.documentPrinterService,
    this.clock,
    this.refreshSignal,
    this.onDataMutated,
  });

  final ShiftRepository shiftRepository;
  final PenggunaRepository penggunaRepository;
  final PengaturanRepository pengaturanRepository;
  final DocumentPrinterService documentPrinterService;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;

  @override
  State<ShiftHubScreen> createState() => _ShiftHubScreenState();
}

class _ShiftHubScreenState extends State<ShiftHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  bool _loading = true;
  bool _printing = false;
  String? _error;
  ShiftKasir? _activeShift;
  ShiftRingkasan? _activeRingkasan;
  List<ShiftKasir> _shifts = const <ShiftKasir>[];
  List<Pengguna> _users = const <Pengguna>[];
  List<AuditApotekEntry> _audits = const <AuditApotekEntry>[];
  List<SengketaReturTunaiTransisi> _sengketaRetur = const [];

  Iterable<Pengguna> get _apjAktif =>
      _users.where((user) => user.isAktif && user.peran == PeranPengguna.apj);

  Iterable<SengketaReturTunaiTransisi> _sengketaUntukShift(String shiftId) =>
      _sengketaRetur.where((item) => item.shiftTerkait.contains(shiftId));

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) setState(() {});
    });
    widget.refreshSignal?.addListener(_loadData);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant ShiftHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_loadData);
      widget.refreshSignal?.addListener(_loadData);
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_loadData);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final shiftRepo = widget.shiftRepository;
      final penggunaRepo = widget.penggunaRepository;
      final active = await shiftRepo.getShiftAktif();
      final shifts = await shiftRepo.listShifts(limit: 60);
      final users = await penggunaRepo.listPengguna();
      final audits = await penggunaRepo.listAuditLogs(limit: 120);
      final sengketaRetur = await shiftRepo.sengketaReturTransisi();
      ShiftRingkasan? ringkasan;
      if (active != null) {
        ringkasan = await shiftRepo.hitungRingkasanShift(active.id);
      }
      if (!mounted) return;
      setState(() {
        _activeShift = active;
        _activeRingkasan = ringkasan;
        _shifts = shifts;
        _users = users;
        _audits = audits;
        _sengketaRetur = sengketaRetur;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat data shift & pengguna: $e';
        _loading = false;
      });
    }
  }

  List<Pengguna> get _activeUsers =>
      _users.where((u) => u.isAktif).toList(growable: false);

  List<Pengguna> get _apotekerUsers => _activeUsers
      .where(
        (u) =>
            u.peran.isApoteker &&
            (u.peran == PeranPengguna.apj || u.hasValidSipaOn(_now())),
      )
      .toList(growable: false);

  String _namaPengguna(String? id) {
    if (id == null) return '-';
    for (final u in _users) {
      if (u.id == id) return u.nama;
    }
    return id;
  }

  String _formatWaktu(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '-';
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final local = dt.isUtc ? dt.toLocal() : dt;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openBukaShift() async {
    final kandidat = _activeUsers;
    if (kandidat.isEmpty) {
      _showSnack(
        'Belum ada pengguna aktif. Tambahkan pengguna di tab Pengguna terlebih dahulu.',
      );
      return;
    }
    String selectedUserId = kandidat.first.id;
    String apotekerJagaId = '';
    final modalCtrl = TextEditingController(text: '0');
    final pinCtrl = TextEditingController();
    final catatanCtrl = TextEditingController();
    var submitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          modalCtrl.dispose();
          pinCtrl.dispose();
          catatanCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (ctx, setDlgState) => PopScope<bool>(
          canPop: !submitting,
          child: AlertDialog(
            title: const Text('Buka Shift Kasir'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    initialValue: selectedUserId,
                    decoration: const InputDecoration(
                      labelText: 'Kasir penanggung jawab shift',
                    ),
                    items: kandidat
                        .map(
                          (u) => DropdownMenuItem<String>(
                            value: u.id,
                            child: Text('${u.nama} (${u.peran.label})'),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: submitting
                        ? null
                        : (v) {
                            if (v == null) return;
                            setDlgState(() => selectedUserId = v);
                          },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: apotekerJagaId,
                    decoration: const InputDecoration(
                      labelText: 'Apoteker jaga (opsional)',
                    ),
                    items: <DropdownMenuItem<String>>[
                      const DropdownMenuItem<String>(
                        value: '',
                        child: Text('Tidak ada apoteker jaga'),
                      ),
                      ..._apotekerUsers.map(
                        (u) => DropdownMenuItem<String>(
                          value: u.id,
                          child: Text('${u.nama} (${u.peran.label})'),
                        ),
                      ),
                    ],
                    onChanged: submitting
                        ? null
                        : (v) => setDlgState(() => apotekerJagaId = v ?? ''),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: modalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Modal awal kas (Rupiah)',
                      prefixText: 'Rp ',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pinCtrl,
                    obscureText: true,
                    maxLength: 6,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'PIN 6 digit kasir',
                      counterText: '',
                    ),
                  ),
                  TextField(
                    controller: catatanCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan (opsional)',
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: submitting ? null : () => Navigator.of(ctx).pop(false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: submitting
                    ? null
                    : () async {
                        setDlgState(() => submitting = true);
                        try {
                          final modal = parseRupiahInput(
                            modalCtrl.text,
                            fieldName: 'Modal awal',
                          );
                          await widget.shiftRepository.bukaShift(
                            penggunaId: selectedUserId,
                            modalAwal: modal,
                            apotekerJagaId: apotekerJagaId.isEmpty ? null : apotekerJagaId,
                            pinVerifikasi: pinCtrl.text.trim(),
                            catatan: catatanCtrl.text.trim().isEmpty
                                ? null
                                : catatanCtrl.text.trim(),
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => submitting = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                child: const Text('Buka Shift'),
              ),
            ],
          ),
        ),
      ),
      ),
    );

    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
      _showSnack('Shift berhasil dibuka.');
    }
  }

  Future<void> _openTutupShift(ShiftRingkasan ringkasan) async {
    final sengketa = await widget.shiftRepository.sengketaReturTransisi();
    if (!mounted) return;
    final tertunda = sengketa.where((item) =>
        item.perluKeputusan && item.shiftTerkait.contains(ringkasan.shift.id)).toList();
    if (tertunda.isNotEmpty) {
      await _lihatSengketaRetur(tertunda);
      return;
    }
    final kandidat = await widget.shiftRepository
        .kandidatReturTunaiTransisi(ringkasan.shift.id);
    if (!mounted) return;
    final kasCtrl = TextEditingController(text: '${ringkasan.ekspektasiKas}');
    final catatanCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    final alasanReturCtrl = TextEditingController();
    final dibayarDariLaci = <String>{};
    var buktiDiperiksa = false;
    String apjPenutupId = '';
    var submitting = false;

    final closed = await showDialog<ShiftRingkasan>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          kasCtrl.dispose();
          catatanCtrl.dispose();
          pinCtrl.dispose();
          alasanReturCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (ctx, setDlgState) => PopScope<ShiftRingkasan>(
          canPop: !submitting,
          child: AlertDialog(
            title: const Text('Tutup Shift & Berita Acara'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _RingkasanShiftView(ringkasan: ringkasan),
                  if (kandidat.isNotEmpty) ...<Widget>[
                    const Divider(),
                    const Text('Periksa bukti retur tunai'),
                    const Text(
                      'Pilih bukti yang dibayar dari laci shift ini. '
                      'Kosongkan pilihan jika tidak ada. Jika belum yakin, '
                      'batalkan penutupan dan periksa buktinya.',
                    ),
                    for (final item in kandidat)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${item.nomorRetur} · ${formatRupiah(item.nominal)}'),
                        subtitle: Text('Nota ${item.nomorNota} · ${_formatWaktu(item.waktuRetur)}'),
                        value: dibayarDariLaci.contains(item.id),
                        onChanged: submitting ? null : (value) => setDlgState(() {
                          if (value == true) {
                            dibayarDariLaci.add(item.id);
                          } else {
                            dibayarDariLaci.remove(item.id);
                          }
                          buktiDiperiksa = false;
                        }),
                      ),
                    Text(
                      'Ekspektasi kas setelah pilihan: '
                      '${formatRupiah(ringkasan.ekspektasiKas - kandidat.where(
                        (item) => dibayarDariLaci.contains(item.id),
                      ).fold(0, (total, item) => total + item.nominal))}',
                    ),
                    TextField(
                      controller: alasanReturCtrl,
                      enabled: !submitting,
                      decoration: const InputDecoration(labelText: 'Alasan konfirmasi retur'),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Bukti retur sudah diperiksa'),
                      value: buktiDiperiksa,
                      onChanged: submitting ? null : (value) => setDlgState(
                        () => buktiDiperiksa = value == true,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: kasCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Kas fisik dihitung (Rupiah)',
                      prefixText: 'Rp ',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: catatanCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Catatan (wajib bila selisih kas ≠ 0)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_activeShift?.penggunaId != null)
                    DropdownButtonFormField<String>(
                      initialValue: apjPenutupId,
                      decoration: const InputDecoration(
                        labelText: 'Otorisator APJ penutup (bila diperlukan)',
                      ),
                      items: <DropdownMenuItem<String>>[
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('Tidak ada / bukan APJ'),
                        ),
                        ..._activeUsers
                            .where((u) => u.peran == PeranPengguna.apj)
                            .map(
                              (u) => DropdownMenuItem<String>(
                                value: u.id,
                                child: Text(u.nama),
                              ),
                            ),
                      ],
                      onChanged: submitting
                          ? null
                          : (v) => setDlgState(() => apjPenutupId = v ?? ''),
                    ),
                  if (apjPenutupId.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    TextField(
                      controller: pinCtrl,
                      obscureText: true,
                      maxLength: 6,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'PIN otorisator APJ',
                        counterText: '',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: submitting || (kandidat.isNotEmpty && !buktiDiperiksa)
                    ? null
                    : () async {
                        setDlgState(() => submitting = true);
                        try {
                          final kas =
                              parseRupiahInput(kasCtrl.text, fieldName: 'Kas fisik');
                          if (apjPenutupId.isNotEmpty) {
                            await widget.penggunaRepository.verifikasiPin(
                              penggunaId: apjPenutupId,
                              pin: pinCtrl.text.trim(),
                            );
                          }
                          final hasil = await widget.shiftRepository.tutupShift(
                            shiftId: ringkasan.shift.id,
                            aktorId: ringkasan.shift.penggunaId,
                            kasFisik: kas,
                            catatan: catatanCtrl.text.trim().isEmpty
                                ? null
                                : catatanCtrl.text.trim(),
                            apjPenutupId:
                                apjPenutupId.isEmpty ? null : apjPenutupId,
                            konfirmasiRetur: kandidat.isEmpty ? null : (
                              ditinjau: kandidat.map((item) => item.id).toSet(),
                              dibayarDariLaci: dibayarDariLaci,
                              alasan: alasanReturCtrl.text,
                            ),
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop(hasil);
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => submitting = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                child: const Text('Tutup Shift'),
              ),
            ],
          ),
        ),
      ),
      ),
    );

    if (closed != null && mounted) {
      await _loadData();
      if (!mounted) return;
      widget.onDataMutated?.call();
      await _cetakBeritaAcara(closed.shift.id, tertutup: closed);
    }
  }

  Future<void> _cetakBeritaAcara(String shiftId, {ShiftRingkasan? tertutup}) async {
    if (_printing) return;
    setState(() => _printing = true);
    try {
      final ringkasan = tertutup ??
          await widget.shiftRepository.hitungRingkasanShift(shiftId);
      final pengaturan = await widget.pengaturanRepository.getPengaturan();
      final sengketa = await widget.shiftRepository.sengketaReturTransisi();
      if (!mounted) return;
      final apjId = ringkasan.shift.apjPenutupId;
      await widget.documentPrinterService.printDocument(
        jobName: 'Berita Acara Shift ${ringkasan.shift.nomorShift}',
        pageWidthMm: 210,
        pageHeightMm: 297,
        lines: EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
          ringkasan: ringkasan,
          pengaturan: pengaturan,
          namaApjPenutup: apjId == null ? null : _namaPengguna(apjId),
          sengketaRetur: sengketa.where((item) => item.shiftTerkait.contains(shiftId)),
        ),
      );
      _showSnack(tertutup == null
          ? 'Dialog cetak berita acara dibuka.'
          : 'Shift ditutup. Dialog cetak berita acara dibuka.');
    } catch (e) {
      _showSnack(tertutup == null
          ? 'Gagal membuka dialog cetak: $e'
          : 'Shift ditutup. Gagal membuka dialog cetak: $e');
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _openPenggunaForm([Pengguna? existing]) async {
    final namaCtrl = TextEditingController(text: existing?.nama ?? '');
    final pinCtrl = TextEditingController();
    final sipaCtrl = TextEditingController(text: existing?.nomorSipa ?? '');
    final expCtrl = TextEditingController(text: existing?.sipaKadaluarsa ?? '');
    var peran = existing?.peran ?? PeranPengguna.kasir;
    var delegasi = existing?.delegasiTerimaNpp ?? false;
    var aktif = existing?.isAktif ?? true;
    String otorisatorId = '';
    final otorisatorPinCtrl = TextEditingController();
    var submitting = false;

    final apjUsers =
        _activeUsers.where((u) => u.peran == PeranPengguna.apj).toList(growable: false);
    final butuhOtorisator = _users.isNotEmpty;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          namaCtrl.dispose();
          pinCtrl.dispose();
          sipaCtrl.dispose();
          expCtrl.dispose();
          otorisatorPinCtrl.dispose();
        },
        child: StatefulBuilder(
        builder: (ctx, setDlgState) => PopScope<bool>(
          canPop: !submitting,
          child: AlertDialog(
            title: Text(existing == null ? 'Tambah Pengguna' : 'Ubah Pengguna'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  TextField(
                    controller: namaCtrl,
                    decoration: const InputDecoration(labelText: 'Nama lengkap'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<PeranPengguna>(
                    initialValue: peran,
                    decoration: const InputDecoration(labelText: 'Peran'),
                    items: PeranPengguna.values
                        .map(
                          (p) => DropdownMenuItem<PeranPengguna>(
                            value: p,
                            child: Text(p.label),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: submitting
                        ? null
                        : (v) {
                            if (v == null) return;
                            setDlgState(() => peran = v);
                          },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pinCtrl,
                    obscureText: true,
                    maxLength: 6,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: existing == null
                          ? 'PIN 6 digit'
                          : 'PIN baru (kosongkan bila tidak diubah)',
                      counterText: '',
                    ),
                  ),
                  if (peran == PeranPengguna.apj ||
                      peran == PeranPengguna.apotekerPendamping) ...<Widget>[
                    const SizedBox(height: 10),
                    TextField(
                      controller: sipaCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nomor SIPA (wajib untuk APJ)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: expCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Masa berlaku SIPA (YYYY-MM-DD)',
                      ),
                    ),
                  ],
                  if (peran == PeranPengguna.apotekerPendamping) ...<Widget>[
                    const SizedBox(height: 4),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Delegasi tertulis menerima NPP'),
                      value: delegasi,
                      onChanged: submitting
                          ? null
                          : (v) => setDlgState(() => delegasi = v),
                    ),
                  ],
                  if (existing != null) ...<Widget>[
                    const SizedBox(height: 4),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Akun aktif'),
                      value: aktif,
                      onChanged: submitting
                          ? null
                          : (v) => setDlgState(() => aktif = v),
                    ),
                  ],
                  if (butuhOtorisator) ...<Widget>[
                    const Divider(height: 24),
                    DropdownButtonFormField<String>(
                      initialValue: otorisatorId,
                      decoration: const InputDecoration(
                        labelText: 'Otorisator APJ',
                      ),
                      items: <DropdownMenuItem<String>>[
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('Pilih APJ'),
                        ),
                        ...apjUsers.map(
                          (u) => DropdownMenuItem<String>(
                            value: u.id,
                            child: Text(u.nama),
                          ),
                        ),
                      ],
                      onChanged: submitting
                          ? null
                          : (v) => setDlgState(() => otorisatorId = v ?? ''),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: otorisatorPinCtrl,
                      obscureText: true,
                      maxLength: 6,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'PIN otorisator APJ',
                        counterText: '',
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'PIN disimpan sebagai hash PBKDF2-HMAC-SHA256 dengan salt acak; '
                    'PIN polos tidak pernah disimpan maupun disinkronkan.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: submitting ? null : () => Navigator.of(ctx).pop(false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: submitting
                    ? null
                    : () async {
                        setDlgState(() => submitting = true);
                        try {
                          if (butuhOtorisator) {
                            if (otorisatorId.isEmpty) {
                              throw const DomainValidationException(
                                'Pilih APJ sebagai otorisator perubahan pengguna.',
                              );
                            }
                            await widget.penggunaRepository.verifikasiPin(
                              penggunaId: otorisatorId,
                              pin: otorisatorPinCtrl.text.trim(),
                            );
                          }
                          final sipa = sipaCtrl.text.trim();
                          final exp = expCtrl.text.trim();
                          if (existing == null) {
                            await widget.penggunaRepository.buatPengguna(
                              nama: namaCtrl.text,
                              peran: peran,
                              pin: pinCtrl.text.trim(),
                              nomorSipa: sipa.isEmpty ? null : sipa,
                              sipaKadaluarsa: exp.isEmpty ? null : exp,
                              delegasiTerimaNpp: delegasi,
                              aktorId:
                                  otorisatorId.isEmpty ? null : otorisatorId,
                            );
                          } else {
                            await widget.penggunaRepository.ubahPengguna(
                              penggunaId: existing.id,
                              nama: namaCtrl.text,
                              peran: peran,
                              nomorSipa: sipa.isEmpty ? null : sipa,
                              clearNomorSipa: sipa.isEmpty,
                              sipaKadaluarsa: exp.isEmpty ? null : exp,
                              clearSipaKadaluarsa: exp.isEmpty,
                              delegasiTerimaNpp: delegasi,
                              isAktif: aktif,
                              pinBaru: pinCtrl.text.trim().isEmpty
                                  ? null
                                  : pinCtrl.text.trim(),
                              aktorId:
                                  otorisatorId.isEmpty ? null : otorisatorId,
                            );
                          }
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() => submitting = false);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                child: Text(existing == null ? 'Simpan' : 'Simpan Perubahan'),
              ),
            ],
          ),
        ),
      ),
      ),
    );

    if (saved == true) {
      await _loadData();
      widget.onDataMutated?.call();
      _showSnack('Data pengguna tersimpan.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabIdx = _tabController.index;
    final fab = tabIdx == 0
        ? (_activeShift == null ? 'Buka Shift' : 'Tutup Shift')
        : (tabIdx == 1 ? 'Tambah Pengguna' : null);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Shift & Pengguna'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const <Tab>[
            Tab(text: 'Shift'),
            Tab(text: 'Pengguna'),
            Tab(text: 'Jejak Otorisasi'),
          ],
        ),
      ),
      floatingActionButton: fab == null
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_shift_hub',
              onPressed: tabIdx == 0
                  ? (_activeShift == null
                      ? _openBukaShift
                      : () => _openTutupShift(_activeRingkasan!))
                  : () => _openPenggunaForm(),
              icon: const Icon(Icons.add),
              label: Text(fab),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        onPressed: _loadData,
                        child: const Text('Coba Lagi'),
                      ),
                    ],
                  ),
                )
              : TabBarView(
                  controller: _tabController,
                  children: <Widget>[
                    _buildShiftTab(),
                    _buildPenggunaTab(),
                    _buildAuditTab(),
                  ],
                ),
    );
  }

  Future<void> _lihatSengketaRetur([
    List<SengketaReturTunaiTransisi>? penutupanTertunda,
  ]) async {
    final daftar = penutupanTertunda ?? _sengketaRetur;
    final nomorShift = {
      for (final shift in _shifts) shift.id: shift.nomorShift,
    };
    for (final id in daftar.expand((item) => item.shiftTerkait).toSet()) {
      if (!nomorShift.containsKey(id)) {
        final shift = await widget.shiftRepository.getShiftById(id);
        if (shift != null) nomorShift[id] = shift.nomorShift;
      }
    }
    if (!mounted) return;
    final pilihan = await showDialog<SengketaReturTunaiTransisi?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sengketa retur tunai'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (penutupanTertunda != null)
                const Text('Selesaikan sengketa retur sebelum menutup shift ini.'),
              for (final item in daftar)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${item.nomorRetur} · ${formatRupiah(item.nominal)}'),
                  subtitle: Text(
                    'Nota ${item.nomorNota}\n'
                    'Shift terkait: ${item.shiftTerkait.map((id) => nomorShift[id] ?? id).join(', ')}\n'
                    '${_statusSengketa(item, nomorShift)}',
                  ),
                  trailing: _apjAktif.isEmpty ? null : TextButton(
                    onPressed: () => Navigator.pop(ctx, item),
                    child: Text(item.perluKeputusan ? 'Putuskan' : 'Tinjau'),
                  ),
                ),
              if (daftar.isNotEmpty)
                const Text('Keputusan memerlukan PIN APJ.'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _tabController.animateTo(2);
            },
            child: const Text('Buka Jejak Otorisasi'),
          ),
        ],
      ),
    );
    if (pilihan != null && mounted) await _putusSengketaRetur(pilihan, nomorShift);
  }

  String _statusSengketa(
    SengketaReturTunaiTransisi item,
    Map<String, String> nomorShift,
  ) {
    final pembayar = item.shiftPembayar;
    final bukti = item.shiftBuktiSinkron;
    if (item.perluKeputusan) {
      if (item.buktiLuarShift) {
        return 'Menunggu keputusan petugas. Bukti sinkronisasi mencatat Luar Shift.';
      }
      if (bukti != null) {
        return 'Menunggu keputusan petugas. Bukti sinkronisasi menunjuk ${nomorShift[bukti] ?? bukti}.';
      }
      return 'Menunggu keputusan petugas';
    }
    final alokasi = pembayar == null ? 'Luar Shift' : nomorShift[pembayar] ?? pembayar;
    return 'Keputusan petugas: $alokasi.';
  }

  Future<void> _putusSengketaRetur(
    SengketaReturTunaiTransisi item,
    Map<String, String> nomorShift,
  ) async {
    ({String? shiftId})? alokasi;
    String? aktorId;
    var pin = '';
    var alasan = '';
    var menyimpan = false;
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Keputusan retur tunai'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${item.nomorRetur} · Nota ${item.nomorNota}'),
                Text(
                  '${formatRupiah(item.nominal)} akan dicatat sesuai keputusan. '
                  'Berita acara tetap memakai angka saat penutupan.',
                ),
                Text(_statusSengketa(item, nomorShift)),
                if (!item.perluKeputusan && item.buktiLuarShift)
                  const Text('Bukti sinkronisasi mencatat Luar Shift.'),
                if (item.shiftBuktiSinkron case final String bukti when !item.perluKeputusan)
                  Text('Shift pada bukti sinkronisasi: ${nomorShift[bukti] ?? bukti}'),
                DropdownButtonFormField<({String? shiftId})>(
                  decoration: const InputDecoration(labelText: 'Alokasi pembayaran'),
                  isExpanded: true,
                  items: [
                    for (final id in item.shiftTerkait)
                      DropdownMenuItem(
                        value: (shiftId: id),
                        child: Text(nomorShift[id] ?? id),
                      ),
                    if (item.buktiLuarShift)
                      const DropdownMenuItem(
                        value: (shiftId: null),
                        child: Text('Luar Shift'),
                      ),
                  ],
                  onChanged: menyimpan
                      ? null
                      : (pilihan) => setDialogState(() => alokasi = pilihan),
                ),
                TextField(
                  enabled: !menyimpan,
                  decoration: const InputDecoration(labelText: 'Referensi bukti kas keluar dan alasan'),
                  maxLines: 2,
                  onChanged: (value) => alasan = value,
                ),
                DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'APJ pemeriksa'),
                  isExpanded: true,
                  items: [
                    for (final user in _apjAktif)
                      DropdownMenuItem(value: user.id, child: Text(user.nama)),
                  ],
                  onChanged: menyimpan ? null : (id) => setDialogState(() => aktorId = id),
                ),
                TextField(
                  enabled: !menyimpan,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(labelText: 'PIN APJ'),
                  onChanged: (value) => pin = value,
                ),
                if (error != null) Text(error!),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: menyimpan ? null : () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: menyimpan || alokasi == null || aktorId == null
                  ? null
                  : () async {
                      setDialogState(() {
                        menyimpan = true;
                        error = null;
                      });
                      try {
                        await widget.shiftRepository.putusSengketaReturTunai(
                          sengketa: item,
                          shiftPembayarId: alokasi!.shiftId,
                          aktorId: aktorId!,
                          pin: pin.trim(),
                          alasan: alasan,
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } on DomainValidationException catch (e) {
                        if (ctx.mounted) {
                          setDialogState(() {
                            menyimpan = false;
                            error = e.toString();
                          });
                        }
                      } catch (_) {
                        if (ctx.mounted) {
                          setDialogState(() {
                            menyimpan = false;
                            error = 'Keputusan belum tersimpan. Coba lagi.';
                          });
                        }
                      }
                    },
              child: const Text('Simpan keputusan'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
    if (saved == true && mounted) {
      widget.onDataMutated?.call();
      _showSnack('Keputusan retur tersimpan.');
    }
  }

  Widget _buildShiftTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: <Widget>[
        if (_sengketaRetur.isNotEmpty)
          OutlinedButton(
            onPressed: _lihatSengketaRetur,
            child: const Text('Periksa sengketa retur tunai'),
          ),
        if (_activeShift != null && _activeRingkasan != null) ...<Widget>[
          Card(
            color: AppTheme.infoBg,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.lock_clock, color: AppTheme.infoText),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Shift aktif ${_activeShift!.nomorShift}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppTheme.infoText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _RingkasanShiftView(ringkasan: _activeRingkasan!),
                  if (_sengketaUntukShift(_activeShift!.id).any((item) => item.perluKeputusan))
                    const Text('Ada sengketa retur pada shift ini.'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => _openTutupShift(_activeRingkasan!),
            icon: const Icon(Icons.lock_outline),
            label: const Text('Tutup Shift & Cetak Berita Acara'),
          ),
        ] else ...<Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Belum ada shift berjalan',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Buka shift sebelum transaksi di Kasir. Setiap perangkat hanya '
                    'boleh memiliki satu shift berstatus buka.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _openBukaShift,
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Buka Shift'),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          'Riwayat Shift',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (_shifts.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('Belum ada riwayat shift.'),
          )
        else
          ..._shifts.map(
            (s) => Card(
              child: ListTile(
                leading: Icon(
                  s.status == StatusShift.buka
                      ? Icons.lock_open
                      : Icons.check_circle_outline,
                  color: s.status == StatusShift.buka
                      ? AppTheme.brandBlue
                      : AppTheme.submitTeal,
                ),
                title: Text(
                  '${s.nomorShift} · ${_namaPengguna(s.penggunaId)}',
                ),
                subtitle: Text(
                  'Buka ${_formatWaktu(s.waktuBuka)}'
                  '${s.waktuTutup == null ? '' : ' · Tutup ${_formatWaktu(s.waktuTutup)}'}'
                  ' · Modal ${formatRupiah(s.modalAwal)}'
                  '${s.selisihKas == null ? '' : ' · Selisih ${formatRupiah(s.selisihKas!)}'}'
                  '${_sengketaUntukShift(s.id).isNotEmpty ? '\nSengketa retur tunai' : ''}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Chip(
                      label: Text(s.status.label),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (s.status == StatusShift.ditutup)
                      IconButton(
                        tooltip: 'Cetak berita acara',
                        onPressed: _printing ? null : () => _cetakBeritaAcara(s.id),
                        icon: const Icon(Icons.print_outlined),
                      ),
                  ],
                ),
                onTap: s.status == StatusShift.buka
                    ? () async {
                        final ringkasan =
                            await widget.shiftRepository.hitungRingkasanShift(s.id);
                        if (!mounted) return;
                        await _openTutupShift(ringkasan);
                      }
                    : null,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPenggunaTab() {
    if (_users.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                'Belum ada pengguna. Tambahkan APJ terlebih dahulu sebagai pemilik '
                'otorisasi, lalu apoteker pendamping, TTK, dan kasir.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _openPenggunaForm(),
                child: const Text('Tambah Pengguna Pertama'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      itemCount: _users.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final u = _users[index];
        final sipaInfo = (u.nomorSipa ?? '').trim().isEmpty
            ? 'SIPA belum diisi'
            : 'SIPA ${u.nomorSipa}'
                '${(u.sipaKadaluarsa ?? '').trim().isEmpty ? '' : ' (s.d. ${u.sipaKadaluarsa})'}';
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor:
                  u.isAktif ? AppTheme.brandBlue : AppTheme.borderSubtle,
              child: Text(
                u.nama.trim().isEmpty ? '?' : u.nama.trim()[0].toUpperCase(),
                style: const TextStyle(color: Colors.white),
              ),
            ),
            title: Text('${u.nama} · ${u.peran.label}'),
            subtitle: Text('$sipaInfo\nPIN PBKDF2 (${u.pinIterations} iterasi)'),
            isThreeLine: true,
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Chip(
                  label: Text(u.isAktif ? 'Aktif' : 'Nonaktif'),
                  visualDensity: VisualDensity.compact,
                ),
                if (u.peran == PeranPengguna.apotekerPendamping &&
                    u.delegasiTerimaNpp)
                  const Text('Delegasi NPP', style: TextStyle(fontSize: 10)),
              ],
            ),
            onTap: () => _openPenggunaForm(u),
          ),
        );
      },
    );
  }

  Widget _buildAuditTab() {
    if (_audits.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Belum ada jejak otorisasi.'),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: _audits.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final a = _audits[index];
        if (a.aksi == 'putus_sengketa_retur_tunai') {
          return _auditKeputusanRetur(a);
        }
        if (a.aksi == 'konfirmasi_retur_tunai_transisi') {
          return _auditKonfirmasiRetur(a);
        }
        return ListTile(
          leading: const Icon(Icons.history),
          title: Text(a.aksi.replaceAll('_', ' ')),
          subtitle: Text(
            '${a.aktorNama ?? a.aktorId ?? 'sistem'} · ${a.aktorPeran} · '
            '${a.entitas}${a.entitasId == null ? '' : ' (${a.entitasId})'}\n'
            '${_formatWaktu(a.waktu)}',
          ),
          isThreeLine: true,
        );
      },
    );
  }

  Widget _auditKeputusanRetur(AuditApotekEntry audit) {
    final isi = <Widget>[];
    try {
      final detail = jsonDecode(audit.detailJson ?? '{}');
      if (detail case {
        'nomor_retur': final String nomor,
        'nomor_nota': final String nota,
        'nominal': final int nominal,
        'shift_pembayar_id': final String? pembayar,
        'shift_bukti_sinkron_id': final String? bukti,
        'shift_terkait': final Map shift,
        'alasan': final String alasan,
      } when pembayar != null || detail['bukti_luar_shift'] == true) {
        final alokasi = pembayar == null ? 'Luar Shift' : shift[pembayar] ?? pembayar;
        final buktiSinkron = detail['bukti_luar_shift'] == true
            ? 'Luar Shift'
            : bukti == null ? 'Belum ada' : shift[bukti] ?? bukti;
        isi.add(ListTile(
          title: Text('$nomor · ${formatRupiah(nominal)}'),
          subtitle: Text(
            'Nota $nota\n'
            'Alokasi pembayaran: $alokasi\n'
            'Bukti sinkronisasi: $buktiSinkron\n'
            'Referensi dan alasan: $alasan',
          ),
        ));
      }
    } on FormatException {
      isi.add(const ListTile(title: Text('Rincian keputusan tidak terbaca.')));
    }
    return ExpansionTile(
      leading: const Icon(Icons.history),
      title: const Text('Keputusan sengketa retur tunai'),
      subtitle: Text('${audit.aktorNama ?? audit.aktorId ?? 'sistem'} · ${_formatWaktu(audit.waktu)}'),
      children: isi,
    );
  }

  Widget _auditKonfirmasiRetur(AuditApotekEntry audit) {
    final children = <Widget>[];
    try {
      final detail = jsonDecode(audit.detailJson ?? '{}');
      if (detail is Map && detail['bukti'] is List) {
        children.add(ListTile(title: Text('Alasan: ${detail['alasan'] ?? '-'}')));
        for (final item in detail['bukti'] as List) {
          if (item case {'nomor_retur': final String nomor,
              'nomor_nota': final String nota, 'nominal': final int nominal,
              'dibayar_dari_laci': final bool dibayar}) {
            children.add(ListTile(
              title: Text('$nomor · ${formatRupiah(nominal)}'),
              subtitle: Text('Nota $nota · ${dibayar ? 'Dibayar dari laci' : 'Tidak dikonfirmasi dari laci'}'),
            ));
          }
        }
      }
    } on FormatException {
      children.add(const ListTile(title: Text('Rincian konfirmasi tidak terbaca.')));
    }
    return ExpansionTile(
      leading: const Icon(Icons.history),
      title: const Text('Konfirmasi retur tunai sebelum pembaruan'),
      subtitle: Text('${audit.aktorNama ?? audit.aktorId ?? 'sistem'} · ${_formatWaktu(audit.waktu)}'),
      children: children,
    );
  }
}

class _RingkasanShiftView extends StatelessWidget {
  const _RingkasanShiftView({required this.ringkasan});

  final ShiftRingkasan ringkasan;

  @override
  Widget build(BuildContext context) {
    final shift = ringkasan.shift;
    Widget row(String label, String value, {bool bold = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              flex: 3,
              child: Text(
                label,
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ),
            Expanded(
              flex: 4,
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        row('Kasir', '${ringkasan.namaKasir} (${ringkasan.peranKasir.label})'),
        if (ringkasan.namaApotekerJaga != null)
          row('Apoteker jaga', ringkasan.namaApotekerJaga!),
        row('Jumlah transaksi', '${ringkasan.jumlahTransaksi}'),
        row('Tunai', formatRupiah(ringkasan.totalTunai)),
        row('Non-tunai', formatRupiah(ringkasan.totalNonTunai)),
        row('Retur', formatRupiah(ringkasan.totalRetur)),
        row('Void', formatRupiah(ringkasan.totalVoid)),
        row('Pelunasan piutang', formatRupiah(ringkasan.totalPelunasanPiutang)),
        const Divider(height: 16),
        row('Modal awal', formatRupiah(shift.modalAwal)),
        if (ringkasan.totalReturTunai > 0)
          row(
            'Pengembalian tunai dari laci',
            formatRupiah(ringkasan.totalReturTunai),
          ),
        if (ringkasan.totalSetoranKonsinyasiTunai > 0)
          row(
            'Setoran titipan dari laci',
            formatRupiah(ringkasan.totalSetoranKonsinyasiTunai),
          ),
        row('Ekspektasi kas', formatRupiah(ringkasan.ekspektasiKas), bold: true),
        if (shift.kasFisik != null)
          row('Kas fisik', formatRupiah(shift.kasFisik!)),
        if (shift.selisihKas != null)
          row('Selisih', formatRupiah(shift.selisihKas!), bold: true),
        if (ringkasan.adaTransaksiTerkendali)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Shift memuat transaksi obat terkendali: selisih kas wajib otorisasi APJ.',
              style: TextStyle(fontSize: 12, color: AppTheme.dangerRed),
            ),
          ),
      ],
    );
  }
}
