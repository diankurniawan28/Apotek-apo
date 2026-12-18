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
    this.embedded = false,
  });

  final ShiftRepository shiftRepository;
  final PenggunaRepository penggunaRepository;
  final PengaturanRepository pengaturanRepository;
  final DocumentPrinterService documentPrinterService;
  final DateTime Function()? clock;
  final ValueListenable<int>? refreshSignal;
  final VoidCallback? onDataMutated;
  final bool embedded;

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
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            title: const Text('Buka Shift Kasir'),
            scrollable: true,
            content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    isExpanded: true,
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
                    isExpanded: true,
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
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            scrollable: true,
            title: const Text('Tutup Shift & Berita Acara'),
            content: Column(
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
      final status = await widget.documentPrinterService.printDocument(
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
      final message = status == 'dialog_dibuka'
          ? 'Dialog cetak berita acara dibuka.'
          : 'PDF $status';
      _showSnack(tertutup == null ? message : 'Shift ditutup. $message');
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
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            scrollable: true,
            title: Text(existing == null ? 'Tambah Pengguna' : 'Ubah Pengguna'),
            content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  TextField(
                    controller: namaCtrl,
                    decoration: const InputDecoration(labelText: 'Nama lengkap'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<PeranPengguna>(
                    isExpanded: true,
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
    final body = Column(
      children: <Widget>[
        Material(
          color: AppTheme.surfaceWhite,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (!widget.embedded)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 4, 0),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Shift & Pengguna',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Muat ulang',
                          onPressed: _loadData,
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TabBar(
                        key: const ValueKey<String>('shift_tabs'),
                        controller: _tabController,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        labelColor: AppTheme.brandBlue,
                        unselectedLabelColor: AppTheme.textSecondary,
                        indicatorColor: AppTheme.brandBlue,
                        indicatorSize: TabBarIndicatorSize.tab,
                        dividerColor: Colors.transparent,
                        labelPadding:
                            const EdgeInsets.symmetric(horizontal: 12),
                        tabs: const <Tab>[
                          Tab(text: 'Shift'),
                          Tab(text: 'Pengguna'),
                          Tab(text: 'Jejak Otorisasi'),
                        ],
                      ),
                    ),
                    if (widget.embedded)
                      IconButton(
                        tooltip: 'Muat ulang',
                        onPressed: _loadData,
                        icon: const Icon(Icons.refresh),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 10),
                            FilledButton(
                              onPressed: _loadData,
                              child: const Text('Coba Lagi'),
                            ),
                          ],
                        ),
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
        ),
      ],
    );
    return widget.embedded ? body : Scaffold(body: SafeArea(child: body));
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
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        scrollable: true,
        title: const Text('Sengketa retur tunai'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (penutupanTertunda != null)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: InfoBannerBox(
                  isWarning: true,
                  icon: Icons.gavel_outlined,
                  text:
                      'Selesaikan sengketa retur sebelum menutup shift ini.',
                ),
              ),
            for (final item in daftar)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${item.nomorRetur} · ${formatRupiah(item.nominal)}',
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Nota ${item.nomorNota}\n'
                    'Shift terkait: ${item.shiftTerkait.map((id) => nomorShift[id] ?? id).join(', ')}\n'
                    '${_statusSengketa(item, nomorShift)}',
                    style: const TextStyle(height: 1.4),
                  ),
                ),
                trailing: _apjAktif.isEmpty
                    ? null
                    : TextButton(
                        onPressed: () => Navigator.pop(ctx, item),
                        child: Text(item.perluKeputusan ? 'Putuskan' : 'Tinjau'),
                      ),
              ),
            if (daftar.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Keputusan memerlukan PIN APJ.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
          ],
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
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          scrollable: true,
          title: const Text('Keputusan retur tunai'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${item.nomorRetur} · Nota ${item.nomorNota}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                '${formatRupiah(item.nominal)} akan dicatat sesuai keputusan. '
                'Berita acara tetap memakai angka saat penutupan.',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _statusSengketa(item, nomorShift),
                style: const TextStyle(fontSize: 12.5, height: 1.4),
              ),
              if (!item.perluKeputusan && item.buktiLuarShift)
                const Text('Bukti sinkronisasi mencatat Luar Shift.'),
              if (item.shiftBuktiSinkron case final String bukti
                  when !item.perluKeputusan)
                Text('Shift pada bukti sinkronisasi: ${nomorShift[bukti] ?? bukti}'),
              const SizedBox(height: 12),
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
              const SizedBox(height: 10),
              TextField(
                enabled: !menyimpan,
                decoration: const InputDecoration(
                  labelText: 'Referensi bukti kas keluar dan alasan',
                ),
                maxLines: 2,
                onChanged: (value) => alasan = value,
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                decoration: const InputDecoration(labelText: 'APJ pemeriksa'),
                isExpanded: true,
                items: [
                  for (final user in _apjAktif)
                    DropdownMenuItem(value: user.id, child: Text(user.nama)),
                ],
                onChanged:
                    menyimpan ? null : (id) => setDialogState(() => aktorId = id),
              ),
              const SizedBox(height: 10),
              TextField(
                enabled: !menyimpan,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(
                  labelText: 'PIN APJ',
                  counterText: '',
                ),
                onChanged: (value) => pin = value,
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    error!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.dangerRed,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
          actions: <Widget>[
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
    final adaSengketa =
        _sengketaRetur.any((item) => item.perluKeputusan);
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          if (adaSengketa) ...<Widget>[
            const InfoBannerBox(
              isWarning: true,
              icon: Icons.gavel_outlined,
              text: 'Ada sengketa retur tunai yang menunggu keputusan APJ. '
                  'Putusan diperlukan sebelum shift terkait ditutup.',
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _lihatSengketaRetur,
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: const Text('Periksa sengketa retur tunai'),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_activeShift != null && _activeRingkasan != null) ...<Widget>[
            Card(
              color: AppTheme.infoBg,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Icon(Icons.lock_clock, color: AppTheme.infoText),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text(
                                'Shift berjalan',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.infoText,
                                ),
                              ),
                              Text(
                                _activeShift!.nomorShift,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.infoText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    _RingkasanShiftView(ringkasan: _activeRingkasan!),
                    if (_sengketaUntukShift(_activeShift!.id)
                        .any((item) => item.perluKeputusan)) ...<Widget>[
                      const SizedBox(height: 8),
                      const Text(
                        'Ada sengketa retur pada shift ini.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.dangerRed,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey<String>('shift_tutup_btn'),
                onPressed: () => _openTutupShift(_activeRingkasan!),
                icon: const Icon(Icons.lock_outline),
                label: const Text('Tutup Shift & Cetak Berita Acara'),
              ),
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
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Buka shift sebelum transaksi di Kasir. Setiap perangkat hanya '
                      'boleh memiliki satu shift berstatus buka.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const ValueKey<String>('shift_buka_btn'),
                        onPressed: _openBukaShift,
                        icon: const Icon(Icons.lock_open),
                        label: const Text('Buka Shift'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Riwayat Shift',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              Text(
                '${_shifts.length} shift',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_shifts.isEmpty)
            const InfoBannerBox(text: 'Belum ada riwayat shift.')
          else
            ..._shifts.map(_kartuShift),
        ],
      ),
    );
  }

  Widget _kartuShift(ShiftKasir shift) {
    final buka = shift.status == StatusShift.buka;
    final sengketa = _sengketaUntukShift(shift.id);
    final detail = <String>[
      'Buka ${_formatWaktu(shift.waktuBuka)}',
      if (shift.waktuTutup != null) 'Tutup ${_formatWaktu(shift.waktuTutup)}',
      'Modal ${formatRupiah(shift.modalAwal)}',
      if (shift.selisihKas != null) 'Selisih ${formatRupiah(shift.selisihKas!)}',
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: buka
            ? () async {
                final ringkasan =
                    await widget.shiftRepository.hitungRingkasanShift(shift.id);
                if (!mounted) return;
                await _openTutupShift(ringkasan);
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                buka ? Icons.lock_open : Icons.check_circle_outline,
                color: buka ? AppTheme.brandBlue : AppTheme.submitTeal,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${shift.nomorShift} · ${_namaPengguna(shift.penggunaId)}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail.join(' · '),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                        height: 1.35,
                      ),
                    ),
                    if (sengketa.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        'Sengketa retur tunai',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: sengketa.any((item) => item.perluKeputusan)
                              ? AppTheme.dangerRed
                              : AppTheme.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    StatusPill(
                      text: shift.status.label,
                      color: buka ? AppTheme.brandBlue : AppTheme.submitTeal,
                      filled: buka,
                    ),
                  ],
                ),
              ),
              if (!buka)
                IconButton(
                  tooltip: 'Cetak berita acara',
                  onPressed:
                      _printing ? null : () => _cetakBeritaAcara(shift.id),
                  icon: const Icon(Icons.print_outlined),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPenggunaTab() {
    if (_users.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Belum ada pengguna',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tambahkan APJ terlebih dahulu sebagai pemilik otorisasi, '
                    'lalu apoteker pendamping, TTK, dan kasir.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const ValueKey<String>('pengguna_tambah_btn'),
                      onPressed: () => _openPenggunaForm(),
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: const Text('Tambah Pengguna Pertama'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final aktif = _users.where((u) => u.isAktif).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: <Widget>[
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonalIcon(
            key: const ValueKey<String>('pengguna_tambah_btn'),
            onPressed: () => _openPenggunaForm(),
            icon: const Icon(Icons.person_add_alt_1_outlined),
            label: const Text('Tambah Pengguna'),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '$aktif aktif dari ${_users.length} pengguna',
          style: const TextStyle(
            fontSize: 12.5,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        ..._users.map(_kartuPengguna),
      ],
    );
  }

  Widget _kartuPengguna(Pengguna u) {
    final sipaKosong = (u.nomorSipa ?? '').trim().isEmpty;
    final masaBerlaku = (u.sipaKadaluarsa ?? '').trim();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openPenggunaForm(u),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              CircleAvatar(
                backgroundColor:
                    u.isAktif ? AppTheme.brandBlue : AppTheme.borderSubtle,
                child: Text(
                  u.nama.trim().isEmpty ? '?' : u.nama.trim()[0].toUpperCase(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      u.nama,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${u.peran.label} · '
                      '${sipaKosong ? 'SIPA belum diisi' : 'SIPA ${u.nomorSipa}'}'
                      '${masaBerlaku.isEmpty ? '' : ' s.d. $masaBerlaku'}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        StatusPill(
                          text: u.isAktif ? 'Aktif' : 'Nonaktif',
                          color:
                              u.isAktif ? AppTheme.submitTeal : AppTheme.textSecondary,
                          filled: u.isAktif,
                        ),
                        if (u.peran == PeranPengguna.apotekerPendamping &&
                            u.delegasiTerimaNpp)
                          const StatusPill(
                            text: 'Delegasi NPP',
                            color: AppTheme.brandBlue,
                          ),
                        Text(
                          'PIN ${u.pinIterations} iterasi',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppTheme.textSecondary),
            ],
          ),
        ),
      ),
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
