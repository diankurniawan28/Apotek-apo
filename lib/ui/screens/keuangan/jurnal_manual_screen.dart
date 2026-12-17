import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/akuntansi_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/enums/akuntansi_enums.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/akuntansi.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/utils/rupiah.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'keuangan_widgets.dart';

/// Layar Jurnal Manual bertemplate (Fase 5): beban, modal, prive, aset tetap,
/// dan koreksi. Tidak ada jurnal umum bebas. Setelah simpan, draf berstatus
/// menunggu otorisasi dan hanya bisa disetujui APJ kedua yang berbeda dari
/// pembuat (otorisasi kedua, brief Bagian 10).
class JurnalManualScreen extends StatefulWidget {
  const JurnalManualScreen({
    super.key,
    required this.akuntansiRepository,
    this.penggunaRepository,
    this.clock,
    this.onDataMutated,
  });

  final AkuntansiRepository akuntansiRepository;
  final PenggunaRepository? penggunaRepository;
  final DateTime Function()? clock;
  final VoidCallback? onDataMutated;

  @override
  State<JurnalManualScreen> createState() => _JurnalManualScreenState();
}

class _JurnalManualScreenState extends State<JurnalManualScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nominalC = TextEditingController();
  final _tanggalC = TextEditingController();
  final _noBuktiC = TextEditingController();
  final _keteranganC = TextEditingController();
  final _jurnalAsalC = TextEditingController();

  bool _loading = true;
  String? _error;
  TemplateJurnalManual _template = TemplateJurnalManual.beban;
  String? _akunDebitId;
  String? _akunKreditId;
  List<Akun> _akunList = const <Akun>[];
  List<JurnalManualDraf> _drafList = const <JurnalManualDraf>[];
  List<Pengguna> _apjList = const <Pengguna>[];
  String? _aktorId;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final now = _now();
    String two(int n) => n.toString().padLeft(2, '0');
    _tanggalC.text = '${now.year}-${two(now.month)}-${two(now.day)}';
    _muat();
  }

  @override
  void dispose() {
    _nominalC.dispose();
    _tanggalC.dispose();
    _noBuktiC.dispose();
    _keteranganC.dispose();
    _jurnalAsalC.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final akunList = await widget.akuntansiRepository.listAkun();
      final drafList = await widget.akuntansiRepository.listJurnalManualDraf();
      final penggunaRepo = widget.penggunaRepository;
      final apj = penggunaRepo == null
          ? const <Pengguna>[]
          : (await penggunaRepo.listPengguna(hanyaAktif: true))
              .where((u) => u.peran == PeranPengguna.apj)
              .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _akunList = akunList;
        _drafList = drafList;
        _apjList = apj;
        _aktorId ??= apj.isEmpty ? null : apj.first.id;
        _akunDebitId ??=
            akunList.isEmpty ? null : _akunDefault(template: _template);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat jurnal manual: $e';
        _loading = false;
      });
    }
  }

  /// Akun awal yang masuk akal per template, agar form tidak kosong total.
  String? _akunDefault({required TemplateJurnalManual template}) {
    String? byKode(String kode) {
      for (final a in _akunList) {
        if (a.kode == kode) return a.id;
      }
      return null;
    }

    switch (template) {
      case TemplateJurnalManual.beban:
        return byKode('6-1300') ?? byKode('1-1000');
      case TemplateJurnalManual.modal:
        return byKode('1-1000');
      case TemplateJurnalManual.prive:
        return byKode('3-1100');
      case TemplateJurnalManual.asetTetap:
        return byKode('1-1500');
      case TemplateJurnalManual.koreksi:
        return byKode('1-1000');
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Pengguna? get _aktor {
    for (final p in _apjList) {
      if (p.id == _aktorId) return p;
    }
    return null;
  }

  Akun? _akunById(String? id) {
    if (id == null) return null;
    for (final a in _akunList) {
      if (a.id == id) return a;
    }
    return null;
  }

  Future<void> _simpanDraf() async {
    final aktor = _aktor;
    if (aktor == null) {
      _showSnack('Pilih pengguna APJ terlebih dahulu.');
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_akunDebitId == null || _akunKreditId == null) {
      _showSnack('Pilih akun debit dan kredit.');
      return;
    }
    try {
      await widget.akuntansiRepository.buatJurnalManualDraf(
        template: _template,
        akunDebitId: _akunDebitId!,
        akunKreditId: _akunKreditId!,
        nominal: int.parse(_nominalC.text.trim()),
        tanggal: _tanggalC.text.trim(),
        noBukti: _noBuktiC.text.trim(),
        keterangan: _keteranganC.text.trim(),
        jurnalAsalId: _template == TemplateJurnalManual.koreksi
            ? _jurnalAsalC.text.trim()
            : null,
        dibuatOleh: aktor.id,
        aktorPeran: aktor.peran,
      );
      _nominalC.clear();
      _noBuktiC.clear();
      _keteranganC.clear();
      _jurnalAsalC.clear();
      widget.onDataMutated?.call();
      await _muat();
      _showSnack('Draf jurnal tersimpan, menunggu otorisasi APJ kedua.');
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (e) {
      _showSnack('Gagal menyimpan draf jurnal: $e');
    }
  }

  Future<void> _setujui(JurnalManualDraf draf) async {
    final penyetuju = _pilihAktorPembeda(pembuatId: draf.dibuatOleh);
    if (penyetuju == null) {
      _showSnack(
        'Tidak ada APJ lain untuk menyetujui; pembuat tidak bisa menyetujui '
        'jurnalnya sendiri.',
      );
      return;
    }
    try {
      final peringatan =
          await widget.akuntansiRepository.peringatanKoreksiReturTempo(draf);
      if (!mounted) return;
      final pesan = peringatan == null
          ? null
          : peringatan.pembalikanTanpaBukti > 0
              ? 'Periksa bukti nota ${peringatan.nomorNota}. Pembalikan '
                  'melebihi pengembalian tercatat sebesar '
                  '${formatRupiah(peringatan.pembalikanTanpaBukti)}.'
              : 'Pengembalian pada nota ${peringatan.nomorNota} akan melebihi '
                  'sisa sebesar ${formatRupiah(peringatan.kelebihan)}.';
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Setujui jurnal manual?'),
          content: SingleChildScrollView(
            child: Text(
              'Jurnal akan diposting atas nama ${penyetuju.nama} sebagai '
              'otorisasi kedua.'
              '${pesan == null ? '' : '\n\n$pesan\n\nCocokkan bukti sebelum mencatat kejadian ini.'}',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Setujui'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      await widget.akuntansiRepository.setujuiJurnalManualDraf(
        drafId: draf.id,
        disetujuiOleh: penyetuju.id,
        aktorPeran: penyetuju.peran,
        peringatanTerbaca: peringatan,
      );
      widget.onDataMutated?.call();
      await _muat();
      _showSnack('Jurnal manual diposting.');
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (e) {
      _showSnack('Gagal menyetujui jurnal: $e');
    }
  }

  Future<void> _tolak(JurnalManualDraf draf) async {
    final penyetuju = _pilihAktorPembeda(pembuatId: draf.dibuatOleh);
    if (penyetuju == null) {
      _showSnack('Tidak ada APJ lain yang dapat menolak draf ini.');
      return;
    }
    final alasanC = TextEditingController();
    final alasan = await showDialog<String>(
      context: context,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: alasanC.dispose,
        child: AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          title: const Text('Tolak jurnal manual'),
          content: TextField(
            controller: alasanC,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Alasan penolakan (wajib)',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(alasanC.text),
              child: const Text('Tolak'),
            ),
          ],
        ),
      ),
    );
    if (alasan == null || !mounted) return;
    if (alasan.trim().isEmpty) {
      _showSnack('Alasan penolakan wajib diisi.');
      return;
    }
    try {
      await widget.akuntansiRepository.tolakJurnalManualDraf(
        drafId: draf.id,
        alasan: alasan.trim(),
        disetujuiOleh: penyetuju.id,
        aktorPeran: penyetuju.peran,
      );
      widget.onDataMutated?.call();
      await _muat();
      _showSnack('Draf jurnal ditolak.');
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (e) {
      _showSnack('Gagal menolak draf: $e');
    }
  }

  Pengguna? _pilihAktorPembeda({required String? pembuatId}) {
    for (final p in _apjList) {
      if (p.id != pembuatId) return p;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text(
              'Memuat bagan akun dan draf jurnal...',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return ListView(
        padding: keuanganPadding,
        children: <Widget>[
          StatusKeuangan(pesan: _error!, galat: true, onRetry: _muat),
        ],
      );
    }
    final bisaBuat = _aktor != null;
    final akunDebit = _akunById(_akunDebitId);
    final akunKredit = _akunById(_akunKreditId);
    final nominal = int.tryParse(_nominalC.text.trim()) ?? 0;

    return ListView(
      key: const ValueKey('jurnal-manual-scroll'),
      padding: keuanganPadding,
      children: <Widget>[
        PanelKeuangan(
          judul: 'Buat Jurnal Manual',
          children: <Widget>[
            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Bertindak sebagai APJ',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                      DropdownButton<String>(
                        value: _aktorId,
                        isExpanded: true,
                        hint: const Text('Pilih APJ'),
                        items: <DropdownMenuItem<String>>[
                          for (final p in _apjList)
                            DropdownMenuItem<String>(
                              value: p.id,
                              child: Text(
                                p.nama,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: bisaBuat
                            ? (v) => setState(() => _aktorId = v)
                            : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<TemplateJurnalManual>(
                    key: ValueKey<TemplateJurnalManual>(_template),
                    initialValue: _template,
                    decoration: const InputDecoration(
                        labelText: 'Template', border: OutlineInputBorder()),
                    items: <DropdownMenuItem<TemplateJurnalManual>>[
                      for (final t in TemplateJurnalManual.values)
                        DropdownMenuItem<TemplateJurnalManual>(
                          value: t,
                          child: Text(t.label),
                        ),
                    ],
                    onChanged: bisaBuat
                        ? (t) => setState(() {
                              _template = t ?? TemplateJurnalManual.beban;
                              _akunDebitId = _akunDefault(template: _template);
                            })
                        : null,
                  ),
                  const SizedBox(height: 12),
                  PasanganKolomKeuangan(
                    kiri: DropdownButtonFormField<String>(
                      key: ValueKey<String>('debit-$_akunDebitId-$_template'),
                      initialValue: _akunDebitId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Akun debit',
                        border: OutlineInputBorder(),
                      ),
                      items: <DropdownMenuItem<String>>[
                        for (final a in _akunList)
                          DropdownMenuItem<String>(
                            value: a.id,
                            child: Text(
                              '${a.kode} - ${a.nama}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: bisaBuat
                          ? (v) => setState(() => _akunDebitId = v)
                          : null,
                    ),
                    kanan: DropdownButtonFormField<String>(
                      key: ValueKey<String>('kredit-$_akunKreditId-$_template'),
                      initialValue: _akunKreditId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Akun kredit',
                        border: OutlineInputBorder(),
                      ),
                      items: <DropdownMenuItem<String>>[
                        for (final a in _akunList)
                          DropdownMenuItem<String>(
                            value: a.id,
                            child: Text(
                              '${a.kode} - ${a.nama}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: bisaBuat
                          ? (v) => setState(() => _akunKreditId = v)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  PasanganKolomKeuangan(
                    kiri: TextFormField(
                      controller: _nominalC,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Nominal (Rupiah)',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) =>
                          (int.tryParse(v ?? '') == null || int.parse(v!) <= 0)
                              ? 'Nominal harus lebih dari 0'
                              : null,
                    ),
                    kanan: TextFormField(
                      controller: _tanggalC,
                      decoration: const InputDecoration(
                        labelText: 'Tanggal (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) =>
                          ((v ?? '').trim().length != 10)
                              ? 'Format YYYY-MM-DD'
                              : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _noBuktiC,
                    decoration: InputDecoration(
                        labelText:
                            'Nomor bukti${_template == TemplateJurnalManual.koreksi ? ' (wajib)' : ' (opsional)'}',
                        border: const OutlineInputBorder()),
                  ),
                  if (_template == TemplateJurnalManual.koreksi) ...<Widget>[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _jurnalAsalC,
                      decoration: const InputDecoration(
                          labelText: 'ID jurnal asal (wajib untuk koreksi)',
                          border: OutlineInputBorder()),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _keteranganC,
                    decoration: InputDecoration(
                        labelText:
                            'Keterangan${_template == TemplateJurnalManual.koreksi ? ' (wajib)' : ' (opsional)'}',
                        border: const OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.fieldFill,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Pratinjau jurnal',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        BarisNilaiKeuangan(
                          label: 'Debit ${akunDebit?.kode ?? '?'}',
                          nilai: formatRupiah(nominal),
                        ),
                        BarisNilaiKeuangan(
                          label: 'Kredit ${akunKredit?.kode ?? '?'}',
                          nilai: formatRupiah(nominal),
                        ),
                        const Text(
                          'Draf masuk laporan setelah disetujui APJ kedua.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: bisaBuat ? _simpanDraf : null,
                      child: const Text('Simpan Draf'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Daftar Draf', style: Theme.of(context).textTheme.titleMedium),
        if (_drafList.isEmpty)
          const StatusKeuangan(
            pesan: 'Belum ada jurnal manual. Buat draf di form atas; jurnal '
                'baru masuk laporan setelah disetujui APJ kedua.',
          )
        else
          for (final draf in _drafList)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${draf.template.label} - ${formatRupiah(draf.nominal)}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${draf.tanggal} · '
                        '${_akunById(draf.akunDebitId)?.kode ?? '?'} / '
                        '${_akunById(draf.akunKreditId)?.kode ?? '?'}',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      Text(
                        'Status: ${draf.status.label}',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      if (draf.keterangan != null)
                        Text(
                          draf.keterangan!,
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      if (draf.status ==
                          StatusJurnalManualDraf.menungguOtorisasi)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              IconButton(
                                tooltip: 'Setujui',
                                icon: const Icon(Icons.check),
                                onPressed: () => _setujui(draf),
                              ),
                              IconButton(
                                tooltip: 'Tolak',
                                icon: const Icon(Icons.close),
                                onPressed: () => _tolak(draf),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
