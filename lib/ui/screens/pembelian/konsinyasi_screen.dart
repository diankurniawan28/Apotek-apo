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
import '../../widgets/akses_laporan_prompt.dart';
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
                if (snapshot.hasError) return Center(child: Text('${snapshot.error}'));
                final suppliers = snapshot.data;
                if (suppliers == null) return const Center(child: CircularProgressIndicator());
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
                    TextButton(onPressed: _tambahPenitip, child: const Text('Tambah Penitip')),
                    if (pilihan != null) ...[
                      if (pilihan.isAktif)
                        FilledButton.icon(
                          onPressed: () => _terima(pilihan, akses),
                          icon: const Icon(Icons.add),
                          label: const Text('Terima Titipan'),
                        ),
                      FutureBuilder<KonsinyasiRingkasan>(
                        future: _ringkasan,
                        builder: (context, result) {
                          if (result.hasError) return Text('${result.error}');
                          if (result.connectionState != ConnectionState.done) {
                            return const LinearProgressIndicator();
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
        if (data.bolehSetor) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Nilai titipan terjual ${formatRupiah(data.nilaiTerjual)}'),
                  Text('Sudah disetor ${formatRupiah(data.totalSetor)}'),
                  Text(saldo >= 0
                      ? 'Sisa setoran ${formatRupiah(saldo)}'
                      : 'Kelebihan setoran ${formatRupiah(-saldo)}. Periksa bukti dengan APJ.'),
                  if (data.buktiDitahan > 0)
                    Text(
                      'Menunggu rekonsiliasi. Bukti bank bernomor sama senilai '
                      '${formatRupiah(data.nominalDitahan)} masih ditahan di luar saldo setoran '
                      'dan pengeluaran bank. Periksa di Sinkronisasi → Rekonsiliasi Sync.',
                    ),
                  if (saldo > 0)
                    TextButton(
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
                      child: const Text('Catat Setoran'),
                    ),
                ],
              ),
            ),
          ),
        ],
        const ListTile(title: Text('Batch Titipan')),
        if (data.batch.isEmpty) const ListTile(title: Text('Belum ada titipan.')),
        for (final batch in data.batch)
          ListTile(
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
        const ListTile(title: Text('Riwayat dan Bukti')),
        if (data.riwayat.isEmpty) const ListTile(title: Text('Belum ada bukti.')),
        for (final row in data.riwayat)
          ListTile(
            title: Text(row['jenis'] == 'setoran'
                ? 'Setoran ${formatRupiah(row['nominal'] as int)}'
                : '${JenisMutasi.fromDb(row['jenis'] as String).label} · '
                  '${row['nama']} (${row['nomor_batch']}) · ${row['qty']} unit'),
            subtitle: Text(_rincianRiwayat(row)),
          ),
      ],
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
      body: FutureBuilder<BerandaLoadResult>(
        future: _obat,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('${snapshot.error}'));
          final obat = snapshot.data?.items;
          if (obat == null) return const Center(child: CircularProgressIndicator());
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(widget.supplier.namaSupplier),
              DropdownButtonFormField<ObatSummary>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Obat'),
                items: [
                  for (final item in obat)
                    if (item.obat.isAktif && item.obat.statusDijual)
                      DropdownMenuItem(value: item, child: Text(item.obat.namaObat)),
                ],
                onChanged: (item) => setState(() {
                  _pilihan = item;
                  _satuan = item?.satuanList.firstOrNull;
                }),
              ),
              DropdownButtonFormField<SatuanObat>(
                key: ValueKey(_pilihan?.obat.id),
                initialValue: _satuan,
                decoration: const InputDecoration(labelText: 'Satuan penerimaan'),
                items: [
                  for (final satuan in _pilihan?.satuanList ?? const <SatuanObat>[])
                    DropdownMenuItem(value: satuan, child: Text(satuan.namaSatuan)),
                ],
                onChanged: (item) => setState(() => _satuan = item),
              ),
              TextField(controller: _jumlah, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Jumlah')),
              TextField(controller: _batch,
                  decoration: const InputDecoration(labelText: 'Nomor batch')),
              TextField(controller: _ed,
                  decoration: const InputDecoration(labelText: 'ED (MM/YYYY atau YYYY-MM-DD)')),
              TextField(controller: _tarif, keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: 'Setoran Rp per $satuanDasar')),
              TextField(controller: _bukti,
                  decoration: const InputDecoration(labelText: 'Nomor bukti penitipan')),
              if (_error != null) Padding(
                padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _simpanAktif || _satuan == null ? null : _simpan,
                child: const Text('Simpan Penerimaan'),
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
