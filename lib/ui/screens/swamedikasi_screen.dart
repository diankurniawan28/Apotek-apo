import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../data/repositories/obat_repository.dart';
import '../../data/repositories/pengguna_repository.dart';
import '../../data/repositories/swamedikasi_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/swamedikasi.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/pembayaran_calculator.dart';
import '../../domain/utils/rupiah.dart';
import '../widgets/akses_laporan_prompt.dart';

class SwamedikasiScreen extends StatefulWidget {
  const SwamedikasiScreen({
    super.key,
    required this.repository,
    required this.penggunaRepository,
    required this.transaksiRepository,
    required this.obatRepository,
    required this.onPenjualan,
  });

  final SwamedikasiRepository repository;
  final PenggunaRepository penggunaRepository;
  final TransaksiRepository transaksiRepository;
  final ObatRepository obatRepository;
  final VoidCallback onPenjualan;

  @override
  State<SwamedikasiScreen> createState() => _SwamedikasiScreenState();
}

class _SwamedikasiScreenState extends State<SwamedikasiScreen>
    with WidgetsBindingObserver {
  AksesLaporan? _akses;
  Pengguna? _petugas;
  LayananSwamedikasi? _layanan;
  Future<List<LayananSwamedikasi>>? _daftar;
  int _batas = 50;
  String _permintaanId = const Uuid().v4();
  String? _pesan;
  String? _kodeTerakhir;
  bool _sibuk = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) _kunci();
  }

  void _kunci() {
    setState(() {
      _akses = null;
      _petugas = null;
      _layanan = null;
      _daftar = null;
      _batas = 50;
      _pesan = null;
      _kodeTerakhir = null;
      _sibuk = false;
    });
  }

  Future<void> _verifikasi(AksesLaporan akses) async {
    setState(() => _akses = akses);
    try {
      final petugas = await widget.repository.petugas(akses);
      if (!mounted || _akses != akses) return;
      setState(() {
        _petugas = petugas;
        if (petugas.peran.isTenagaKefarmasian) _muat(akses);
      });
    } catch (e) {
      if (!mounted || _akses != akses) return;
      _kunci();
      setState(() => _pesan = _pesanAman(e));
    }
  }

  void _muat(AksesLaporan akses) {
    _daftar = widget.repository.daftar(akses, batas: _batas);
  }

  Future<void> _buka(AksesLaporan akses) async {
    if (_sibuk) return;
    setState(() {
      _sibuk = true;
      _pesan = null;
    });
    try {
      final kode = await widget.repository.bukaPermintaan(akses, _permintaanId);
      _permintaanId = const Uuid().v4();
      if (!mounted || _akses != akses) return;
      setState(() {
        _kodeTerakhir = kode;
        if (_petugas?.peran.isTenagaKefarmasian == true) _muat(akses);
      });
    } on KodePermintaanSwamedikasiBentrok catch (e) {
      _permintaanId = const Uuid().v4();
      if (mounted && _akses == akses) setState(() => _pesan = e.message);
    } catch (e) {
      if (mounted && _akses == akses) setState(() => _pesan = _pesanAman(e));
    } finally {
      if (mounted && _akses == akses) setState(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final akses = _akses;
    final petugas = _petugas;
    final layanan = _layanan;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Swamedikasi'),
        leading: layanan == null ? null : BackButton(onPressed: () {
          setState(() {
            _layanan = null;
            _muat(akses!);
          });
        }),
        actions: [
          if (petugas != null)
            IconButton(tooltip: 'Kunci catatan', onPressed: _kunci, icon: const Icon(Icons.lock_outline)),
        ],
      ),
      body: akses == null
          ? AksesLaporanPrompt(
              namaLaporan: 'Swamedikasi', repository: widget.penggunaRepository,
              onVerified: _verifikasi, error: _pesan,
            )
          : petugas == null
              ? const Center(child: CircularProgressIndicator())
              : layanan != null
                  ? _FormLayanan(
                      key: ValueKey(layanan.id), repository: widget.repository,
                      obatRepository: widget.obatRepository, transaksiRepository: widget.transaksiRepository,
                      akses: akses, pengguna: petugas, layanan: layanan,
                      onPenjualan: widget.onPenjualan,
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Text('Petugas: ${petugas.nama}'),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _sibuk ? null : () => _buka(akses), child: const Text('Buka permintaan')),
                        if (_pesan case final pesan?) Text(pesan),
                        if (_kodeTerakhir case final kode?)
                          Semantics(
                            liveRegion: true,
                            child: Card(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Permintaan dibuka'),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Kode $kode',
                                      style: Theme.of(context).textTheme.titleLarge,
                                    ),
                                    const SizedBox(height: 4),
                                    const Text('Sampaikan kode kepada petugas farmasi.'),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        if (_daftar case final daftar?)
                          FutureBuilder<List<LayananSwamedikasi>>(
                            future: daftar,
                            builder: (context, snapshot) {
                              if (snapshot.hasError) return Text(_pesanAman(snapshot.error!));
                              final rows = snapshot.data;
                              if (rows == null) return const LinearProgressIndicator();
                              if (rows.isEmpty) return const Text('Belum ada permintaan pada perangkat ini.');
                              return Column(
                                children: [
                                  for (final row in rows)
                                    ListTile(
                                      title: Text('Kode ${kodePermintaanSwamedikasi(row.id)}'),
                                      subtitle: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(row.status.label),
                                          Text(_waktu(row.waktuBuka)),
                                        ],
                                      ),
                                      isThreeLine: true,
                                      onTap: () => setState(() => _layanan = row),
                                    ),
                                  if (rows.length >= _batas)
                                    TextButton(onPressed: () => setState(() {
                                      _batas += 50;
                                      _muat(akses);
                                    }), child: const Text('Muat lebih banyak')),
                                ],
                              );
                            },
                          ),
                      ],
                    ),
    );
  }
}

class _FormLayanan extends StatefulWidget {
  const _FormLayanan({
    super.key,
    required this.repository,
    required this.obatRepository,
    required this.transaksiRepository,
    required this.akses,
    required this.pengguna,
    required this.layanan,
    required this.onPenjualan,
  });

  final SwamedikasiRepository repository;
  final ObatRepository obatRepository;
  final TransaksiRepository transaksiRepository;
  final AksesLaporan akses;
  final Pengguna pengguna;
  final LayananSwamedikasi layanan;
  final VoidCallback onPenjualan;

  @override
  State<_FormLayanan> createState() => _FormLayananState();
}

class _FormLayananState extends State<_FormLayanan> {
  late LayananSwamedikasi _layanan = widget.layanan;
  late final _keluhan = TextEditingController(text: _layanan.catatan.keluhan);
  late final _durasi = TextEditingController(text: _layanan.catatan.durasi);
  late final _info = TextEditingController(text: _layanan.catatan.informasi);
  late final _kondisi = TextEditingController(text: _layanan.kondisiRujukan);
  late final _edukasi = TextEditingController(text: _layanan.edukasi);
  late final _alasan = TextEditingController(text: _layanan.alasan);
  final _cari = TextEditingController();
  final _jumlah = TextEditingController(text: '1');
  final _tunai = TextEditingController();
  final _items = <CartItemRequest>[];
  List<Obat>? _obat;
  ObatWithSatuan? _pilihan;
  SatuanObat? _satuan;
  TransaksiDetail? _nota;
  RingkasanPembayaran? _tagihan;
  MetodeBayar _metodeBayar = MetodeBayar.tunai;
  StatusSwamedikasi _hasil = StatusSwamedikasi.diserahkan;
  late bool _perluRujukan = _layanan.perluRujukan;
  bool _cekLasa = false;
  bool _sibuk = false;
  String? _pesan;

  @override
  void initState() {
    super.initState();
    final id = _layanan.transaksiId;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _jalankan(() async {
          _nota = await widget.transaksiRepository.getTransaksiDetail(id);
        });
      });
    }
  }

  @override
  void dispose() {
    for (final controller in [_keluhan, _durasi, _info, _kondisi, _edukasi, _alasan, _cari, _jumlah, _tunai]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _jalankan(Future<void> Function() aksi) async {
    if (_sibuk) return;
    setState(() {
      _sibuk = true;
      _pesan = null;
    });
    try {
      await aksi();
    } on TagihanSwamedikasiBerubah catch (e) {
      _tagihan = null;
      if (mounted) _pesan = e.message;
    } catch (e) {
      if (mounted) _pesan = _pesanAman(e);
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  Future<void> _muatLayanan() async {
    _layanan = await widget.repository.ambilUntukDitinjau(widget.akses, _layanan.id);
  }

  Future<void> _simpanDraf() async {
    await widget.repository.simpanDraf(
      widget.akses, _layanan,
      CatatanSwamedikasi(keluhan: _keluhan.text, durasi: _durasi.text, informasi: _info.text),
      kondisiRujukan: widget.pengguna.peran.isApoteker && _perluRujukan ? _kondisi.text : null,
    );
    await _muatLayanan();
    _pesan = 'Draf tersimpan.';
  }

  Future<void> _simpanHasil() async {
    if (_keluhan.text.trim() != _layanan.catatan.keluhan ||
        _durasi.text.trim() != _layanan.catatan.durasi ||
        _info.text.trim() != _layanan.catatan.informasi ||
        (_perluRujukan && _kondisi.text.trim() != _layanan.kondisiRujukan)) {
      throw const DomainValidationException('Simpan perubahan draf sebelum menetapkan hasil.');
    }
    final hasil = _perluRujukan ? StatusSwamedikasi.dirujuk : _hasil;
    if (hasil == StatusSwamedikasi.diserahkan) {
      final tagihan = _tagihan;
      if (tagihan == null) {
        throw const DomainValidationException('Periksa total sebelum mencatat pembayaran.');
      }
      _nota = await widget.transaksiRepository.simpanPenyerahanSwamedikasi(
        penyerahan: PenyerahanSwamedikasi(
          akses: widget.akses, id: _layanan.id, revisi: _layanan.revisi, edukasi: _edukasi.text,
        ),
        items: _items,
        metodeBayar: _metodeBayar,
        totalDisetujui: tagihan.totalBayar,
        nominalDiterima: _metodeBayar == MetodeBayar.tunai
            ? parseRupiahInput(_tunai.text, fieldName: 'Tunai diterima', allowEmptyAsZero: false)
            : tagihan.totalBayar,
        konfirmasiCekLasa: _cekLasa,
      );
      widget.onPenjualan();
    } else {
      await widget.repository.tutupTanpaPenjualan(
        akses: widget.akses, layanan: _layanan, hasil: hasil, alasan: _alasan.text, edukasi: _edukasi.text,
      );
    }
    await _muatLayanan();
  }

  @override
  Widget build(BuildContext context) {
    final selesai = _layanan.status.selesai;
    final apoteker = widget.pengguna.peran.isApoteker;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(_layanan.status.label, style: Theme.of(context).textTheme.titleLarge),
        _isian(_keluhan, 'Keluhan', bacaSaja: selesai, lines: 2),
        _isian(_durasi, 'Durasi', bacaSaja: selesai),
        _isian(_info, 'Alergi dan obat saat ini', bacaSaja: selesai, lines: 2),
        if (apoteker && !selesai)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _perluRujukan,
            onChanged: _sibuk || _layanan.perluRujukan ? null : (value) => setState(() => _perluRujukan = value!),
            title: const Text('Perlu rujukan'),
          ),
        if (_perluRujukan)
          _isian(_kondisi, 'Kondisi yang memerlukan rujukan', bacaSaja: selesai || !apoteker, lines: 2),
        if (!selesai) OutlinedButton(onPressed: _sibuk ? null : () => _jalankan(_simpanDraf), child: const Text('Simpan draf')),
        if (_pesan case final pesan? when !apoteker || _layanan.status != StatusSwamedikasi.draf) Text(pesan),
        if (selesai) ..._ringkasan(),
        if (apoteker && _layanan.status == StatusSwamedikasi.draf) ...[
          const Divider(height: 32),
          Text('Putusan apoteker', style: Theme.of(context).textTheme.titleLarge),
          if (_perluRujukan)
            const Text('Hasil: Dirujuk')
          else
            DropdownButton<StatusSwamedikasi>(
              isExpanded: true, value: _hasil,
              items: [for (final hasil in [StatusSwamedikasi.diserahkan, StatusSwamedikasi.tidakDiserahkan])
                DropdownMenuItem(value: hasil, child: Text(hasil.label))],
              onChanged: _sibuk ? null : (value) => setState(() => _hasil = value!),
            ),
          _isian(_edukasi, 'Edukasi yang diberikan', lines: 2),
          if (_perluRujukan || _hasil != StatusSwamedikasi.diserahkan)
            _isian(_alasan, 'Alasan putusan', lines: 2)
          else
            ..._penyerahan(),
          if (_pesan case final pesan?) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(pesan)),
          FilledButton(
            onPressed: _sibuk || (!_perluRujukan && _hasil == StatusSwamedikasi.diserahkan && _tagihan == null)
                ? null : () => _jalankan(_simpanHasil),
            child: Text(_perluRujukan || _hasil != StatusSwamedikasi.diserahkan
                ? 'Simpan putusan' : 'Simpan penyerahan dan penjualan'),
          ),
        ],
      ],
    );
  }

  List<Widget> _ringkasan() => [
    _isian(_edukasi, 'Edukasi yang diberikan', bacaSaja: true, lines: 2),
    if (_layanan.alasan != null) _isian(_alasan, 'Alasan putusan', bacaSaja: true, lines: 2),
    if (_layanan.waktuPutusan case final waktu?) Text('Waktu putusan: ${_waktu(waktu)}'),
    if (_nota case final nota?) ...[
      Text('Nota ${nota.transaksi.nomorNota}'),
      Text('Total bayar ${formatRupiah(nota.transaksi.totalBayar)}'),
      if (nota.transaksi.metodeBayar == MetodeBayar.tunai) ...[
        Text('Tunai diterima ${formatRupiah(nota.transaksi.nominalDiterima)}'),
        Text('Kembalian ${formatRupiah(nota.transaksi.kembalian)}'),
      ],
      for (final baris in nota.items) ...[
        Text('${baris.item.namaObatSnapshot}: ${baris.item.qtyInput} ${baris.item.satuanNamaSnapshot}'),
        for (final batch in baris.batches)
          Text('Batch ${batch.nomorBatchSnapshot}, ED ${batch.tanggalEdSnapshot}, ${batch.qtyDasar} satuan dasar'),
      ],
    ],
  ];

  List<Widget> _penyerahan() => [
    _isian(_cari, 'Nama atau kode obat'),
    OutlinedButton(onPressed: _sibuk ? null : () => _jalankan(() async {
      _obat = await widget.repository.cariObat(widget.akses, _cari.text);
      _pilihan = null;
      _satuan = null;
    }), child: const Text('Cari obat')),
    if (_obat case final hasil?) ...[
      if (hasil.isEmpty) const Text('Obat yang memenuhi syarat tidak ditemukan.'),
      for (final obat in hasil)
        ListTile(
          title: Text(obat.namaObat), subtitle: Text(obat.golonganObat.label),
          onTap: _sibuk ? null : () => _jalankan(() async {
            _pilihan = await widget.obatRepository.getObatWithSatuan(obat.id);
            _satuan = _pilihan?.satuanList.firstOrNull;
            _obat = null;
          }),
        ),
    ],
    if (_pilihan case final pilihan?) ...[
      Text(pilihan.obat.namaObat),
      DropdownButton<SatuanObat>(
        isExpanded: true, value: _satuan,
        items: [for (final satuan in pilihan.satuanList)
          DropdownMenuItem(value: satuan, child: Text('${satuan.namaSatuan} (${formatRupiah(satuan.hargaJual)})'))],
        onChanged: _sibuk ? null : (value) => setState(() => _satuan = value),
      ),
      _isian(_jumlah, 'Jumlah', angka: true),
      OutlinedButton(onPressed: _sibuk || _satuan == null ? null : () => _jalankan(() async {
        final jumlah = int.tryParse(_jumlah.text);
        if (jumlah == null || jumlah <= 0) {
          throw const DomainValidationException('Masukkan jumlah lebih dari nol.');
        }
        _items.add(CartItemRequest(obat: pilihan.obat, satuan: _satuan!, qtyInput: jumlah));
        _tagihan = null;
        _pilihan = null;
        _satuan = null;
        _jumlah.text = '1';
        _cekLasa = false;
      }), child: const Text('Tambahkan obat')),
    ],
    for (final item in _items)
      ListTile(title: Text(item.obat.namaObat), subtitle: Text('${item.qtyInput} ${item.satuan.namaSatuan}'),
        trailing: IconButton(tooltip: 'Hapus obat', icon: const Icon(Icons.close),
          onPressed: _sibuk ? null : () => setState(() {
            _items.remove(item);
            _tagihan = null;
          })),
      ),
    if (_items.any((item) => item.obat.isLasa))
      CheckboxListTile(
        value: _cekLasa, onChanged: _sibuk ? null : (value) => setState(() => _cekLasa = value!),
        title: const Text('Saya sudah memeriksa obat dengan nama atau rupa mirip (LASA).'),
      ),
    DropdownButton<MetodeBayar>(
      isExpanded: true, value: _metodeBayar,
      items: [for (final metode in MetodeBayar.metodeUangMasuk) DropdownMenuItem(value: metode, child: Text(metode.label))],
      onChanged: _sibuk ? null : (value) => setState(() {
        _metodeBayar = value!;
        _tagihan = null;
      }),
    ),
    OutlinedButton(
      onPressed: _sibuk || _items.isEmpty ? null : () => _jalankan(() async {
        final tinjauan = await widget.transaksiRepository.tinjauPembayaranSwamedikasi(_items, _metodeBayar);
        _items
          ..clear()
          ..addAll(tinjauan.items);
        _tagihan = tinjauan.ringkasan;
      }),
      child: const Text('Periksa total'),
    ),
    if (_tagihan case final tagihan?) ...[
      Text('Subtotal ${formatRupiah(tagihan.subtotal)}'),
      if (tagihan.pembulatanNominal != 0)
        Text('Pembulatan ${formatRupiah(tagihan.pembulatanNominal)}'),
      Text('Total bayar ${formatRupiah(tagihan.totalBayar)}'),
      if (_metodeBayar == MetodeBayar.tunai) ...[
        _isian(_tunai, 'Tunai diterima (Rp)', angka: true),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _tunai,
          builder: (_, input, _) {
            try {
              final tunai = parseRupiahInput(input.text, allowEmptyAsZero: false);
              return Text(tunai < tagihan.totalBayar
                  ? 'Kurang ${formatRupiah(tagihan.totalBayar - tunai)}'
                  : 'Kembalian ${formatRupiah(tunai - tagihan.totalBayar)}');
            } on DomainValidationException {
              return const SizedBox.shrink();
            }
          },
        ),
      ],
    ],
  ];

  Widget _isian(TextEditingController controller, String label, {
    bool bacaSaja = false, bool angka = false, int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      controller: controller, readOnly: bacaSaja || _sibuk,
      minLines: lines, maxLines: lines == 1 ? 1 : 5,
      keyboardType: angka ? TextInputType.number : null,
      autocorrect: false, enableSuggestions: false, enableIMEPersonalizedLearning: false,
      decoration: InputDecoration(labelText: label, floatingLabelBehavior: FloatingLabelBehavior.always),
    ),
  );
}

String _pesanAman(Object error) => switch (error) {
  DomainValidationException(:final message) || InsufficientStockException(:final message) => message,
  _ => 'Swamedikasi gagal disimpan atau dimuat. Buka kembali dari daftar.',
};

String _waktu(String iso) => DateTime.parse(iso).toLocal().toString().substring(0, 16);
