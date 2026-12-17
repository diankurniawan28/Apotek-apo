import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/analitik_pembelian_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/models/analitik.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/utils/rupiah.dart';
import '../../theme/app_theme.dart';
import '../../widgets/akses_laporan_prompt.dart';

/// Analitik pembelian: ringkasan periode, Pareto obat dan supplier (80%
/// nilai), serta tren nilai beli per bulan. Semua dihitung on the fly dari
/// faktur PBF yang sudah diposting.
class AnalitikPembelianScreen extends StatefulWidget {
  const AnalitikPembelianScreen({
    super.key,
    required this.repository,
    this.penggunaRepository,
    this.clock,
  });

  final AnalitikPembelianRepository repository;
  final PenggunaRepository? penggunaRepository;
  final DateTime Function()? clock;

  @override
  State<AnalitikPembelianScreen> createState() =>
      _AnalitikPembelianScreenState();
}

class _AnalitikPembelianScreenState extends State<AnalitikPembelianScreen> {
  late final TextEditingController _awalCtrl;
  late final TextEditingController _akhirCtrl;

  bool _loading = false;
  String? _error;
  AksesLaporan? _akses;
  AnalitikPembelian? _data;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final now = _now();
    String dua(int n) => n.toString().padLeft(2, '0');
    _awalCtrl = TextEditingController(
      text: '${now.year}-${dua(now.month)}-01',
    );
    _akhirCtrl = TextEditingController(
      text: '${now.year}-${dua(now.month)}-${dua(_jumlahHari(now))}',
    );
  }

  @override
  void dispose() {
    _awalCtrl.dispose();
    _akhirCtrl.dispose();
    super.dispose();
  }

  int _jumlahHari(DateTime d) => DateTime(d.year, d.month + 1, 0).day;

  Future<void> _muat() async {
    final akses = _akses;
    if (akses == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.repository.hitung(
        tanggalAwal: _awalCtrl.text.trim(),
        tanggalAkhir: _akhirCtrl.text.trim(),
        akses: akses,
      );
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (e is AuthorizationException) {
          _akses = null;
          _data = null;
        }
        _error = 'Gagal memuat analitik pembelian: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_akses == null) {
      return AksesLaporanPrompt(
        namaLaporan: 'Analitik Pembelian',
        repository: widget.penggunaRepository,
        error: _error,
        onVerified: (akses) {
          _akses = akses;
          _muat();
        },
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Analitik Pembelian'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _muat,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _awalCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Tanggal awal',
                          hintText: 'YYYY-MM-DD',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _akhirCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Tanggal akhir',
                          hintText: 'YYYY-MM-DD',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _loading ? null : _muat,
                    icon: const Icon(Icons.calculate_outlined),
                    label: const Text('Hitung'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text(
              'Menghitung analitik pembelian...',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.error_outline, color: AppTheme.dangerRed),
                  const SizedBox(height: 8),
                  Text(
                    'Analitik gagal dimuat',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _error!,
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _muat, child: const Text('Coba Lagi')),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final data = _data;
    if (data == null) {
      return const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.insights_outlined, color: AppTheme.textSecondary),
                SizedBox(height: 8),
                Text(
                  'Belum ada periode dihitung',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 4),
                Text(
                  'Isi tanggal awal dan akhir, lalu tekan Hitung.',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final ringkasan = data.ringkasan;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        _kartu(
          'Ringkasan ${ringkasan.tanggalAwal} s/d ${ringkasan.tanggalAkhir}',
          <String, String>{
            'Total nilai beli': formatRupiah(ringkasan.totalNilai),
            'Total qty (satuan dasar)': '${ringkasan.totalQty}',
            'Jumlah nota': '${ringkasan.jumlahNota}',
            'Supplier aktif': '${ringkasan.jumlahSupplier}',
            'Rata-rata harga per unit': formatRupiah(
              ringkasan.hargaRataRataPerUnit,
            ),
          },
        ),
        if (ringkasan.jumlahNota == 0)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Tidak ada faktur diposting pada periode ini. Angka nol, bukan '
              'kesalahan.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        _bagianPareto(
          'Pareto Obat (80% nilai)',
          data.paretoObat,
          satuan: 'qty',
        ),
        _bagianPareto('Pareto Supplier (80% nilai)', data.paretoSupplier),
        const SizedBox(height: 16),
        Text('Tren nilai beli per bulan', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (data.trenBulanan.isEmpty)
          const Text(
            'Belum ada data pembelian pada rentang ini.',
            style: TextStyle(color: AppTheme.textSecondary),
          )
        else
          ...data.trenBulanan.map(
            (t) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: <Widget>[
                  SizedBox(width: 78, child: Text(t.bulan)),
                  Expanded(
                    child: Text(
                      '${formatRupiah(t.nilai)} · ${t.qty} unit · rata '
                      '${formatRupiah(t.hargaRataRataPerUnit)}/unit',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _kartu(String judul, Map<String, String> baris) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(judul, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final entry in baris.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: <Widget>[
                    Expanded(child: Text(entry.key)),
                    Text(
                      entry.value,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bagianPareto(
    String judul,
    List<BarisPareto> baris, {
    String? satuan,
  }) {
    if (baris.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: 16),
          Text(judul, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'Belum ada data pada periode ini.',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 16),
        Text(judul, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        for (final b in baris.take(25))
          Container(
            padding: const EdgeInsets.symmetric(vertical: 4),
            color: b.dalamKelompok80
                ? AppTheme.brandBlue.withValues(alpha: 0.06)
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(b.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: <Widget>[
                      Text(formatRupiah(b.nilai)),
                      Text('Porsi ${(b.persenPermil / 10).toStringAsFixed(1)}%'),
                      Text(
                        'Kumulatif ${(b.kumulatifPermil / 10).toStringAsFixed(1)}%',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (satuan != null)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Baris berlatar adalah kelompok 80% nilai. Kolom kanan: nilai '
              'beli; persen kumulatif dihitung dari total periode.',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}
