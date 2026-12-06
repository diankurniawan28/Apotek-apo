import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/stok_opname_repository.dart';
import '../../../domain/enums/opname_enums.dart';
import '../../../domain/models/stok_opname.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';

class StokOpnameDetailScreen extends StatefulWidget {
  const StokOpnameDetailScreen({
    super.key,
    required this.stokOpnameId,
    required this.stokOpnameRepository,
  });

  final String stokOpnameId;
  final StokOpnameRepository stokOpnameRepository;

  @override
  State<StokOpnameDetailScreen> createState() => _StokOpnameDetailScreenState();
}

class _StokOpnameDetailScreenState extends State<StokOpnameDetailScreen> {
  bool _loading = true;
  String? _error;
  StokOpnameDetail? _detail;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.stokOpnameRepository.getStokOpnameDetail(
        widget.stokOpnameId,
      );
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat Berita Acara Stok Opname: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_detail?.opname.nomorBa ?? 'Berita Acara Stok Opname'),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || _detail == null) {
      return Center(child: Text(_error ?? 'Data Stok Opname tidak ditemukan.'));
    }

    final d = _detail!;
    final o = d.opname;
    final statusColor = o.statusOpname == StatusOpname.finalized
        ? const Color(0xFF1B7F3A)
        : (o.statusOpname == StatusOpname.dibatalkan
            ? AppTheme.dangerRed
            : AppTheme.textSecondary);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        if (o.adaSelisihTerkendali) ...<Widget>[
          const InfoBannerBox(
            isWarning: true,
            icon: Icons.gpp_maybe_outlined,
            text:
                'Selisih stok NPP/OOT/Prekursor wajib diinvestigasi dalam Berita Acara (simpan min. 5 tahun). Bila selisih kurang mengindikasikan kehilangan/pencurian, wajib segera lapor ke BPOM/Balai POM, Dinas Kesehatan, dan Kepolisian.',
          ),
          const SizedBox(height: 12),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        o.nomorBa,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    StatusPill(
                      text: o.statusOpname.label,
                      color: statusColor,
                      filled: o.statusOpname == StatusOpname.dibatalkan,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  o.cakupanLabel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Divider(height: 18),
                Text('Tanggal Mulai: ${formatTanggalId(o.tanggalMulai)}'),
                if (o.tanggalFinalisasi != null)
                  Text('Difinalisasi: ${o.tanggalFinalisasi}'),
                Text('Petugas: ${o.petugas}'),
                if ((o.namaApoteker ?? '').isNotEmpty)
                  Text('Apoteker: ${o.namaApoteker} (SIPA: ${o.nomorSipa ?? '-'})'),
                if ((o.catatanBeritaAcara ?? '').isNotEmpty)
                  Text('Catatan BA: ${o.catatanBeritaAcara}'),
                const Divider(height: 18),
                Text('Total Batch Dihitung: ${o.totalItemDihitung}'),
                Text('Total Item Selisih / Rusak: ${o.totalItemSelisih}'),
                Text(
                  'Nilai Selisih Masuk: +${formatRupiah(o.totalNilaiSelisihMasuk)} | Keluar: -${formatRupiah(o.totalNilaiSelisihKeluar)}',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Rincian Hitung Fisik Per Batch',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppTheme.brandBlue,
          ),
        ),
        const SizedBox(height: 8),
        ...d.items.map((item) {
          final sistemQty = item.stokSistemFinal ?? item.stokSistemAwal;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            item.namaObatSnapshot,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (item.isBatchTemuan)
                          const StatusPill(
                            text: 'Temuan',
                            color: AppTheme.brandBlue,
                          ),
                      ],
                    ),
                    Text(
                      'Batch ${item.nomorBatchSnapshot} | ED ${formatTanggalId(item.tanggalEdSnapshot)}${item.lokasiRakSnapshot != null ? ' | Rak ${item.lokasiRakSnapshot}' : ''}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.isCekKarantina
                          ? 'Sistem Karantina: $sistemQty | Fisik Karantina: ${item.qtyFisikRusakEd} | Selisih: ${item.selisihQty >= 0 ? '+${item.selisihQty}' : item.selisihQty}'
                          : 'Sistem: $sistemQty | Layak: ${item.qtyFisikLayak} | Rusak/ED: ${item.qtyFisikRusakEd} | Selisih: ${item.selisihQty >= 0 ? '+${item.selisihQty}' : item.selisihQty} (${item.satuanDasarSnapshot})',
                    ),
                    if (item.selisihQty != 0)
                      Text(
                        'Nilai selisih: ${formatRupiah(item.nilaiSelisih)}',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: item.selisihQty < 0
                              ? AppTheme.dangerRed
                              : const Color(0xFF1B7F3A),
                        ),
                      ),
                    if ((item.alasanSelisih ?? '').isNotEmpty)
                      Text('Alasan: ${item.alasanSelisih}'),
                    if ((item.hasilInvestigasi ?? '').isNotEmpty)
                      Text('Investigasi: ${item.hasilInvestigasi}'),
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }
}
