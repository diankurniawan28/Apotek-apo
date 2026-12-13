import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/kpi_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/models/analitik.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/utils/rupiah.dart';
import '../../theme/app_theme.dart';
import '../../widgets/akses_laporan_prompt.dart';

/// Dashboard KPI: penjualan, margin kotor, nota, pergerakan obat, nilai
/// stok, dan batch mendekati ED. Semua on the fly, tanpa snapshot.
class KpiScreen extends StatefulWidget {
  const KpiScreen({
    super.key,
    required this.repository,
    this.penggunaRepository,
    this.clock,
  });

  final KpiRepository repository;
  final PenggunaRepository? penggunaRepository;
  final DateTime Function()? clock;

  @override
  State<KpiScreen> createState() => _KpiScreenState();
}

class _KpiScreenState extends State<KpiScreen> {
  bool _loading = false;
  String? _error;
  AksesLaporan? _akses;
  KpiRingkasan? _data;

  Future<void> _muat() async {
    final akses = _akses;
    if (akses == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.repository.ringkasan(akses: akses);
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
        _error = 'Gagal memuat KPI: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_akses == null) {
      return AksesLaporanPrompt(
        namaLaporan: 'KPI',
        repository: widget.penggunaRepository,
        error: _error,
        onVerified: (akses) {
          _akses = akses;
          _muat();
        },
      );
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 10),
              ElevatedButton(onPressed: _muat, child: const Text('Coba Lagi')),
            ],
          ),
        ),
      );
    }
    final data = _data;
    if (data == null) return const SizedBox.shrink();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(
              child: Text(
                'Ringkasan hari ini dan bulan berjalan',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
              ),
            ),
            IconButton(
              tooltip: 'Muat Ulang',
              onPressed: _muat,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _kpi('Penjualan hari ini', formatRupiah(data.penjualanHariIni)),
            _kpi('Penjualan bulan', formatRupiah(data.penjualanBulan)),
            _kpi('Margin kotor bulan', formatRupiah(data.marginKotorBulan)),
            _kpi('Jumlah nota bulan', '${data.jumlahNotaBulan}'),
            _kpi('Rata-rata nota', formatRupiah(data.rataRataNotaBulan)),
            _kpi('Fast moving (30 hari)', '${data.jumlahFastMoving} obat'),
            _kpi('Slow moving (30 hari)', '${data.jumlahSlowMoving} obat'),
            _kpi('Nilai stok layak jual', formatRupiah(data.nilaiStok)),
            _kpi('Batch layak jual, ED ≤ 30 hari', '${data.batchEd30}'),
            _kpi('Batch layak jual, ED ≤ 60 hari', '${data.batchEd60}'),
            _kpi('Batch layak jual, ED ≤ 90 hari', '${data.batchEd90}'),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Tren 12 bulan',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        _tren(data.tren),
        const SizedBox(height: 10),
        const Text(
          'Margin mengikuti Laba Rugi (akun 4-* dikurangi HPP 5-1000). '
          'Dari penjualan 30 hari setelah dikurangi retur, fast moving minimal '
          '30 satuan dasar dan slow moving 1–4 satuan. Nilai stok memakai '
          'harga beli per satuan dasar batch.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      ],
    );
  }

  Widget _kpi(String label, String nilai) {
    return SizedBox(
      width: 168,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                nilai,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tren(List<TrenKpiBulanan> tren) {
    final maks = tren.fold<int>(
      0,
      (acc, t) => t.penjualan > acc ? t.penjualan : acc,
    );
    return Column(
      children: <Widget>[
        for (final t in tren)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: <Widget>[
                SizedBox(width: 72, child: Text(t.bulan)),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final lebar = maks == 0
                          ? 0.0
                          : constraints.maxWidth * t.penjualan / maks;
                      return Container(
                        height: 14,
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: lebar.clamp(0.0, constraints.maxWidth).toDouble(),
                          height: 14,
                          decoration: BoxDecoration(
                            color: AppTheme.brandBlue.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: Text(
                    '${formatRupiah(t.penjualan)} · margin '
                    '${formatRupiah(t.marginKotor)}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
