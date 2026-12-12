import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/usul_belanja_repository.dart';
import '../../../domain/models/analitik.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/usul_belanja_calculator.dart';
import '../../theme/app_theme.dart';
import '../../widgets/akses_laporan_prompt.dart';

/// Usul belanja berbasis pemakaian. Rumus dan dasar hitungan ditampilkan per
/// obat supaya apoteker bisa menilai, bukan angka misterius.
class UsulBelanjaScreen extends StatefulWidget {
  const UsulBelanjaScreen({
    super.key,
    required this.repository,
    this.penggunaRepository,
    this.clock,
  });

  final UsulBelanjaRepository repository;
  final PenggunaRepository? penggunaRepository;
  final DateTime Function()? clock;

  @override
  State<UsulBelanjaScreen> createState() => _UsulBelanjaScreenState();
}

class _UsulBelanjaScreenState extends State<UsulBelanjaScreen> {
  bool _loading = false;
  String? _error;
  AksesLaporan? _akses;
  int _periodeHari = 30;
  RekapUsulBelanja? _data;

  Future<void> _muat() async {
    final akses = _akses;
    if (akses == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.repository.susun(
        hariIni: (widget.clock ?? DateTime.now)(),
        periodeHari: _periodeHari,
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
        _error = 'Gagal memuat usul belanja: $e';
        _loading = false;
      });
    }
  }

  String _pemakaianHarian(int permil) {
    final utuh = permil ~/ 1000;
    final sisa = permil % 1000;
    if (sisa == 0) return '$utuh';
    final desimal = sisa.toString().padLeft(3, '0').replaceAll(RegExp(r'0+$'), '');
    return '$utuh,$desimal';
  }

  @override
  Widget build(BuildContext context) {
    if (_akses == null) {
      return AksesLaporanPrompt(
        namaLaporan: 'Usul Belanja',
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
        title: const Text('Usul Belanja'),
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
            child: Row(
              children: <Widget>[
                const Text('Periode acuan:'),
                const SizedBox(width: 12),
                for (final hari in kPeriodeAcuanHari)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('$hari hari'),
                      selected: _periodeHari == hari,
                      onSelected: (_) {
                        setState(() => _periodeHari = hari);
                        _muat();
                      },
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
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    final data = _data;
    if (data == null) return const SizedBox.shrink();
    if (data.items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Tidak ada obat yang perlu dipesan. Stok layak jual dan on order '
            'masih cukup untuk periode acuan ini.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        Text(
          '${data.totalItem} obat perlu dipesan · total ${data.totalUsul} '
          'satuan dasar · acuan ${data.periodeHari} hari s/d ${data.hariIni}',
          style: const TextStyle(color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 8),
        for (final item in data.items)
          Card(
            margin: const EdgeInsets.symmetric(vertical: 5),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.obat.namaObat,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        'Usul ${item.usul} ${item.satuanDasar.namaSatuan}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandBlue,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Pemakaian ${item.pemakaianPeriode} satuan dalam '
                    '${data.periodeHari} hari (${_pemakaianHarian(item.pemakaianHarianPermil)}/hari) · '
                    'lead time ${item.leadTimeHari} hari · safety stock '
                    '${item.safetyStock}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Stok layak jual ${item.stokLayakJual} + on order '
                    '${item.onOrder} = tersedia ${item.tersedia} · stok '
                    'minimal ${item.stokMinimal} · harga referensi '
                    '${formatRupiah(item.obat.hargaBeliReferensi)}/satuan',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
