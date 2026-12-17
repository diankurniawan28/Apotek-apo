import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/konsinyasi_repository.dart';
import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/supplier_repository.dart';
import '../../../domain/enums/farmasi_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/obat.dart';
import '../../../domain/models/supplier.dart';
import '../../../domain/utils/rupiah.dart';
import '../../theme/app_theme.dart';
import '../../widgets/akses_laporan_prompt.dart';
import '../../widgets/farmasi_badges.dart';
import '../../widgets/sticky_save_bar.dart';
import 'supplier_form_screen.dart';

class KonsinyasiScreen extends StatefulWidget {
  const KonsinyasiScreen({
    super.key,
    required this.repository,
    required this.supplierRepository,
    required this.obatRepository,
    required this.penggunaRepository,
  });

  final KonsinyasiRepository repository;
  final SupplierRepository supplierRepository;
  final ObatRepository obatRepository;
  final PenggunaRepository penggunaRepository;

  @override
  State<KonsinyasiScreen> createState() => _KonsinyasiScreenState();
}

class _KonsinyasiScreenState extends State<KonsinyasiScreen> {
  AksesLaporan? _akses;
  Supplier? _penitip;
  String? _aksesError;
  late Future<List<Supplier>> _supplier;
  Future<KonsinyasiRingkasan>? _ringkasan;

  @override
  void initState() {
    super.initState();
    _supplier = widget.supplierRepository.listSuppliers(includeArchived: true);
  }

  void _pilihPenitip(Supplier? supplier) {
    final akses = _akses;
    setState(() {
      _penitip = supplier;
      _ringkasan = supplier == null || akses == null
          ? null
          : widget.repository.ringkasan(supplier.id, akses);
    });
  }

  Future<void> _tambahPenitip() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => SupplierFormScreen(supplierRepository: widget.supplierRepository),
    ));
    if (saved == true && mounted) {
      setState(() => _supplier = widget.supplierRepository.listSuppliers(includeArchived: true));
    }
  }

  Future<void> _buka(AksesLaporan akses) async {
    try {
      await widget.repository.periksaAkses(akses);
      if (mounted) setState(() => _akses = akses);
    } on AuthorizationException catch (error) {
      if (mounted) setState(() => _aksesError = error.message);
    }
  }

  Future<void> _terima(Supplier supplier, AksesLaporan akses) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _PenerimaanTitipanScreen(
        supplier: supplier, akses: akses, repository: widget.repository,
        obatRepository: widget.obatRepository,
      ),
    ));
    if (saved == true && mounted) _pilihPenitip(supplier);
  }

  Future<void> _aksiBukti({
    required String judul,
    required String labelJumlah,
    required String labelPilihan,
    required Future<void> Function(int, String, bool, bool) simpan,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _BuktiTitipanDialog(
        judul: judul, labelJumlah: labelJumlah, labelPilihan: labelPilihan, simpan: simpan,
      ),
    );
    if (saved == true && mounted) _pilihPenitip(_penitip);
  }

  @override
  Widget build(BuildContext context) {
    final akses = _akses;
    final penitip = _penitip;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Konsinyasi'),
        actions: [
          if (akses != null)
            IconButton(
              tooltip: 'Muat ulang',
              onPressed: () => _pilihPenitip(penitip),
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: akses == null
          ? AksesLaporanPrompt(
              namaLaporan: 'Konsinyasi', repository: widget.penggunaRepository,
              onVerified: _buka, error: _aksesError,
            )
          : FutureBuilder<List<Supplier>>(
              future: _supplier,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              InfoBannerBox(
                                isWarning: true,
                                icon: Icons.error_outline,
                                text: 'Daftar penitip gagal dimuat: ${snapshot.error}',
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton(
                                onPressed: () => setState(() {
                                  _supplier = widget.supplierRepository
                                      .listSuppliers(includeArchived: true);
                                }),
                                child: const Text('Coba Lagi'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }
                final suppliers = snapshot.data;
                if (suppliers == null) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text(
                          'Memuat daftar penitip...',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  );
                }
                final pilihan = suppliers.where((s) => s.id == penitip?.id).firstOrNull;
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    DropdownButtonFormField<Supplier>(
                      key: ValueKey(pilihan?.id),
                      initialValue: pilihan,
                      decoration: const InputDecoration(labelText: 'Penitip'),
                      isExpanded: true,
                      items: [
                        for (final supplier in suppliers)
                          DropdownMenuItem(
                            value: supplier,
                            child: Text('${supplier.namaSupplier} · ${supplier.kodeSupplier}'),
                          ),
                      ],
                      onChanged: _pilihPenitip,
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _tambahPenitip,
                        icon: const Icon(Icons.person_add_alt_1),
                        label: const Text('Tambah Penitip'),
                      ),
                    ),
                    if (pilihan == null)
                      const _KonsinyasiEmptyCard(
                        icon: Icons.storefront_outlined,
                        title: 'Pilih penitip',
                        body:
                            'Pilih supplier titipan untuk melihat saldo, batch, dan bukti setoran.',
                      )
                    else ...[
                      if (pilihan.isAktif)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: () => _terima(pilihan, akses),
                              icon: const Icon(Icons.add),
                              label: const Text('Terima Titipan'),
                            ),
                          ),
                        )
                      else
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: InfoBannerBox(
                            isWarning: true,
                            icon: Icons.archive_outlined,
                            text:
                                'Penitip ini diarsipkan. Penerimaan titipan baru tidak dapat dicatat.',
                          ),
                        ),
                      FutureBuilder<KonsinyasiRingkasan>(
                        future: _ringkasan,
                        builder: (context, result) {
                          if (result.hasError) {
                            return InfoBannerBox(
                              isWarning: true,
                              icon: Icons.error_outline,
                              text: 'Ringkasan gagal dimuat: ${result.error}',
                            );
                          }
                          if (result.connectionState != ConnectionState.done) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: LinearProgressIndicator(),
                            );
                          }
                          final ringkasan = result.data;
                          return ringkasan == null
                              ? const SizedBox.shrink()
                              : _detail(ringkasan, pilihan, akses);
                        },
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }

  Widget _detail(KonsinyasiRingkasan data, Supplier supplier, AksesLaporan akses) {
    final saldo = data.nilaiTerjual - data.totalSetor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.bolehSetor)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Saldo titipan',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      StatusPill(
                        text: data.buktiDitahan > 0 ? 'Perlu rekonsiliasi' : 'Tercatat',
                        color: data.buktiDitahan > 0
                            ? const Color(0xFFB45309)
                            : const Color(0xFF1B7F3A),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Nilai titipan terjual ${formatRupiah(data.nilaiTerjual)}'),
                  Text('Sudah disetor ${formatRupiah(data.totalSetor)}'),
                  Text(
                    saldo >= 0
                        ? 'Sisa setoran ${formatRupiah(saldo)}'
                        : 'Kelebihan setoran ${formatRupiah(-saldo)}. Periksa bukti dengan APJ.',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (data.buktiDitahan > 0) ...[
                    const SizedBox(height: 8),
                    InfoBannerBox(
                      isWarning: true,
                      text:
                          'Menunggu rekonsiliasi. Bukti bank bernomor sama senilai '
                          '${formatRupiah(data.nominalDitahan)} masih ditahan di luar saldo setoran '
                          'dan pengeluaran bank. Periksa di Sinkronisasi → Rekonsiliasi Sync.',
                    ),
                  ],
                  if (saldo > 0) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => _aksiBukti(
                          judul: 'Catat Setoran', labelJumlah: 'Nominal Rupiah',
                          labelPilihan: 'Bayar dari bank (kas mengikuti shift perangkat ini)',
                          simpan: (nominal, bukti, bank, menungguApj) async {
                            await widget.repository.setor(
                              akses: akses, supplierId: supplier.id,
                              nominal: nominal, bukti: bukti, lewatBank: bank,
                              simpanMenungguApj: menungguApj,
                            );
                          },
                        ),
                        icon: const Icon(Icons.payments_outlined),
                        label: const Text('Catat Setoran'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        _sectionTitle('Batch Titipan'),
        if (data.batch.isEmpty)
          const _KonsinyasiEmptyCard(
            icon: Icons.inventory_2_outlined,
            title: 'Belum ada titipan',
            body: 'Batch titipan muncul setelah penerimaan titipan dicatat.',
          ),
        for (final batch in data.batch)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text('${batch['nama_obat']} · ${batch['nomor_batch']}'),
              subtitle: Text(
                'ED ${batch['tanggal_ed']} · Aktif ${batch['aktif']} · '
                'Karantina ${batch['karantina']} · Terjual ${batch['terjual']} '
                '${batch['satuan_dasar']}'
                '${batch['ditahan'] == true ? '\nDitahan · Periksa Rekonsiliasi Sync' : ''}',
              ),
              trailing: (batch['aktif'] as int) > 0 || (batch['karantina'] as int) > 0
                  ? TextButton(
                      onPressed: () => _aksiBukti(
                        judul: 'Kembalikan ke Penitip',
                        labelJumlah: 'Jumlah (${batch['satuan_dasar']})',
                        labelPilihan: 'Ambil dari karantina',
                        simpan: (qty, bukti, karantina, _) => widget.repository.returKePenitip(
                          akses: akses, batchId: batch['id'] as String,
                          qtyDasar: qty, bukti: bukti, dariKarantina: karantina,
                        ),
                      ),
                      child: const Text('Retur'),
                    )
                  : null,
            ),
          ),
        const SizedBox(height: 4),
        _sectionTitle('Riwayat dan Bukti'),
        if (data.riwayat.isEmpty)
          const _KonsinyasiEmptyCard(
            icon: Icons.receipt_long_outlined,
            title: 'Belum ada bukti',
            body: 'Setoran dan retur yang dicatat akan muncul di sini.',
          ),
        for (final row in data.riwayat)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(row['jenis'] == 'setoran'
                  ? 'Setoran ${formatRupiah(row['nominal'] as int)}'
                  : '${JenisMutasi.fromDb(row['jenis'] as String).label} · '
                    '${row['nama']} (${row['nomor_batch']}) · ${row['qty']} unit'),
              subtitle: Text(_rincianRiwayat(row)),
              trailing: row['status_setoran'] == 'ditahan'
                  ? const StatusPill(text: 'Ditahan', color: Color(0xFFB45309))
                  : (row['status_setoran'] == 'menunggu_jurnal'
                      ? const StatusPill(text: 'Menunggu jurnal', color: Color(0xFF155EEF))
                      : null),
            ),
          ),
      ],
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      ),
    );
  }
  String _rincianRiwayat(Map<String, Object?> row) {
    final status = switch (row['status_setoran']) {
      'ditahan' => 'Ditahan untuk APJ',
      'menunggu_jurnal' => 'Menunggu jurnal dari sinkronisasi',
      'dikoreksi' => 'Dikoreksi sebagai pencatatan ganda',
      _ => row['bukti_keputusan'] == null ? null : 'Dikonfirmasi sebagai pembayaran terpisah',
    };
    return [
      '${row['waktu']} · Bukti ${row['bukti'] ?? row['id']}',
      ?status,
      if (row['nomor_jurnal'] != null) "Jurnal ${row['nomor_jurnal']}",
      if (row['nomor_jurnal_koreksi'] != null) "Koreksi ${row['nomor_jurnal_koreksi']}",
      if (row['bukti_keputusan'] != null)
        "Bukti pemeriksaan ${row['bukti_keputusan']} · ${row['apj']} · ${row['alasan']}",
    ].join('\n');
  }

}

class _KonsinyasiEmptyCard extends StatelessWidget {
  const _KonsinyasiEmptyCard({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppTheme.textSecondary),
          const SizedBox(height: 8),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(body, style: const TextStyle(color: AppTheme.textSecondary)),
        ],
      ),
    ),
  );
}

class _PenerimaanTitipanScreen extends StatefulWidget {
  const _PenerimaanTitipanScreen({
    required this.supplier, required this.akses, required this.repository,
    required this.obatRepository,
  });

  final Supplier supplier;
  final AksesLaporan akses;
  final KonsinyasiRepository repository;
  final ObatRepository obatRepository;

  @override
  State<_PenerimaanTitipanScreen> createState() => _PenerimaanTitipanScreenState();
}

class _PenerimaanTitipanScreenState extends State<_PenerimaanTitipanScreen> {
  final _jumlah = TextEditingController();
  final _batch = TextEditingController();
  final _ed = TextEditingController();
  final _tarif = TextEditingController();
  final _bukti = TextEditingController();
  late final _obat = widget.obatRepository.listObatSummaries();
  ObatSummary? _pilihan;
  SatuanObat? _satuan;
  bool _simpanAktif = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_jumlah, _batch, _ed, _tarif, _bukti]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _simpan() async {
    if (_simpanAktif || _pilihan == null || _satuan == null) return;
    setState(() {
      _simpanAktif = true;
      _error = null;
    });
    try {
      await widget.repository.terima(
        akses: widget.akses, supplierId: widget.supplier.id,
        obatId: _pilihan!.obat.id, satuanId: _satuan!.id,
        qty: int.tryParse(_jumlah.text.trim()) ?? 0,
        nomorBatch: _batch.text, ed: _ed.text, bukti: _bukti.text,
        setoranSatuanDasar: parseRupiahInput(_tarif.text, allowEmptyAsZero: false),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _simpanAktif = false;
        _error = error is DomainValidationException ? error.message : '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final satuanDasar = _pilihan?.obat.satuanDasar ?? 'satuan dasar';
    return Scaffold(
      appBar: AppBar(title: const Text('Terima Titipan')),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: StickySaveBar(
          label: 'Simpan Penerimaan',
          isSaving: _simpanAktif,
          enabled: _satuan != null,
          onPressed: _simpan,
        ),
      ),
      body: FutureBuilder<BerandaLoadResult>(
        future: _obat,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: InfoBannerBox(
                  isWarning: true,
                  icon: Icons.error_outline,
                  text: 'Daftar obat gagal dimuat: ${snapshot.error}',
                ),
              ),
            );
          }
          final obat = snapshot.data?.items;
          if (obat == null) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text(
                    'Memuat daftar obat...',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              Text(
                widget.supplier.namaSupplier,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              const SizedBox(height: 12),
              if (_error != null) ...[
                InfoBannerBox(
                  isWarning: true,
                  icon: Icons.error_outline,
                  text: _error!,
                ),
                const SizedBox(height: 12),
              ],
              DropdownButtonFormField<ObatSummary>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Obat'),
                items: [
                  for (final item in obat)
                    if (item.obat.isAktif && item.obat.statusDijual)
                      DropdownMenuItem(value: item, child: Text(item.obat.namaObat)),
                ],
                onChanged: _simpanAktif
                    ? null
                    : (item) => setState(() {
                          _pilihan = item;
                          _satuan = item?.satuanList.firstOrNull;
                        }),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<SatuanObat>(
                key: ValueKey(_pilihan?.obat.id),
                initialValue: _satuan,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Satuan penerimaan'),
                items: [
                  for (final satuan in _pilihan?.satuanList ?? const <SatuanObat>[])
                    DropdownMenuItem(value: satuan, child: Text(satuan.namaSatuan)),
                ],
                onChanged: _simpanAktif
                    ? null
                    : (item) => setState(() => _satuan = item),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _jumlah,
                enabled: !_simpanAktif,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Jumlah',
                  helperText: 'Dalam satuan penerimaan yang dipilih',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _batch,
                enabled: !_simpanAktif,
                decoration: const InputDecoration(labelText: 'Nomor batch'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _ed,
                enabled: !_simpanAktif,
                decoration: const InputDecoration(
                  labelText: 'ED (MM/YYYY atau YYYY-MM-DD)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tarif,
                enabled: !_simpanAktif,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Setoran Rp per $satuanDasar',
                  helperText: 'Nilai setoran ke penitip per unit dasar',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _bukti,
                enabled: !_simpanAktif,
                decoration: const InputDecoration(
                  labelText: 'Nomor bukti penitipan',
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BuktiTitipanDialog extends StatefulWidget {
  const _BuktiTitipanDialog({
    required this.judul, required this.labelJumlah, required this.labelPilihan,
    required this.simpan,
  });
  final String judul;
  final String labelJumlah;
  final String labelPilihan;
  final Future<void> Function(int, String, bool, bool) simpan;

  @override
  State<_BuktiTitipanDialog> createState() => _BuktiTitipanDialogState();
}

class _BuktiTitipanDialogState extends State<_BuktiTitipanDialog> {
  final _jumlah = TextEditingController();
  final _bukti = TextEditingController();
  bool _pilihan = false;
  bool _sibuk = false;
  bool _menungguApj = false;
  String? _error;

  @override
  void dispose() {
    _jumlah.dispose();
    _bukti.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    setState(() {
      _sibuk = true;
      _error = null;
    });
    try {
      final jumlah = parseRupiahInput(_jumlah.text, fieldName: widget.labelJumlah);
      await widget.simpan(jumlah, _bukti.text, _pilihan, _menungguApj);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sibuk = false;
        _menungguApj = error is BuktiBankKonsinyasiSamaException;
        _error = error is DomainValidationException ? error.message : '$error';
      });
    }
  }

  void _ubahBukti() {
    if (_menungguApj) {
      setState(() {
        _menungguApj = false;
        _error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      title: Text(widget.judul),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: _jumlah, keyboardType: TextInputType.number,
                enabled: !_sibuk, onChanged: (_) => _ubahBukti(),
                decoration: InputDecoration(labelText: widget.labelJumlah)),
            TextField(controller: _bukti,
                enabled: !_sibuk, onChanged: (_) => _ubahBukti(),
                decoration: const InputDecoration(labelText: 'Nomor bukti')),
            CheckboxListTile(
              title: Text(widget.labelPilihan), value: _pilihan,
              onChanged: _sibuk ? null : (value) {
                _ubahBukti();
                setState(() => _pilihan = value ?? false);
              },
            ),
            if (_error != null) Text(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _sibuk ? null : () => Navigator.pop(context),
            child: const Text('Batal')),
        FilledButton(
          onPressed: _sibuk ? null : _simpan,
          child: Text(_menungguApj ? 'Simpan untuk APJ' : 'Simpan'),
        ),
      ],
    );
  }
}
