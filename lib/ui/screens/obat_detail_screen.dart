import 'package:material_ui/material_ui.dart';

import '../../data/repositories/obat_repository.dart';
import '../../data/repositories/rak_repository.dart';
import '../../data/repositories/stok_repository.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/barcode_scanner_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/segmented_toggle.dart';
import 'obat_form_screen.dart';
import 'stok_keluar_fefo_screen.dart';
import 'stok_masuk_screen.dart';

class ObatDetailScreen extends StatefulWidget {
  const ObatDetailScreen({
    super.key,
    required this.obatId,
    required this.obatRepository,
    required this.stokRepository,
    this.rakRepository,
    this.clock,
    this.barcodeScanner,
  });

  final String obatId;
  final ObatRepository obatRepository;
  final StokRepository stokRepository;
  final RakRepository? rakRepository;
  final DateTime Function()? clock;
  final BarcodeScanLauncher? barcodeScanner;

  @override
  State<ObatDetailScreen> createState() => _ObatDetailScreenState();
}

class _ObatDetailScreenState extends State<ObatDetailScreen> {
  bool _isLoading = true;
  bool _archiving = false;
  String? _errorMessage;
  ObatWithSatuan? _obatWithSatuan;
  ObatSummary? _summary;
  List<BatchStokSummary> _batches = const <BatchStokSummary>[];
  List<MutasiStok> _mutasiList = const <MutasiStok>[];
  String? _selectedBatchFilterId;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final today = _now();
      final detail = await widget.obatRepository.getObatWithSatuan(widget.obatId);
      if (detail == null) {
        if (!mounted) return;
        setState(() {
          _errorMessage = 'Data obat tidak ditemukan.';
          _isLoading = false;
        });
        return;
      }
      final summary = await widget.obatRepository.getObatSummary(
        widget.obatId,
        hariIni: today,
      );
      final batches = await widget.stokRepository.listBatchSummaries(
        widget.obatId,
        hariIni: today,
      );
      final mutasi = await widget.stokRepository.listMutasiStok(
        widget.obatId,
        batchId: _selectedBatchFilterId,
      );
      if (!mounted) return;
      setState(() {
        _obatWithSatuan = detail;
        _summary = summary;
        _batches = batches;
        _mutasiList = mutasi;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal memuat detail obat: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _openEdit() async {
    final detail = _obatWithSatuan;
    if (detail == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ObatFormScreen(
          obatRepository: widget.obatRepository,
          rakRepository: widget.rakRepository,
          existing: detail,
          clock: widget.clock,
          barcodeScanner: widget.barcodeScanner,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _loadAll();
    }
  }

  Future<void> _openStokMasuk() async {
    final detail = _obatWithSatuan;
    if (detail == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => StokMasukScreen(
          obatWithSatuan: detail,
          stokRepository: widget.stokRepository,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _loadAll();
    }
  }

  Future<void> _openKeluarFefo() async {
    final detail = _obatWithSatuan;
    if (detail == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => StokKeluarFefoScreen(
          obatWithSatuan: detail,
          stokRepository: widget.stokRepository,
          rakRepository: widget.rakRepository,
          clock: widget.clock,
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _loadAll();
    }
  }

  Future<void> _toggleArsip() async {
    final obat = _obatWithSatuan?.obat;
    if (_archiving || obat == null) return;
    if (obat.isAktif) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Arsipkan Obat?'),
          content: Text(
            'Obat "${obat.namaObat}" akan diarsipkan (soft-archive). Riwayat batch dan kartu stok tetap tersimpan.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Arsipkan'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }

    setState(() => _archiving = true);
    try {
      if (obat.isAktif) {
        await widget.obatRepository.arsipkanObat(obat.id);
      } else {
        await widget.obatRepository.aktifkanKembaliObat(obat.id);
      }
      if (!mounted) return;
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memperbarui status obat: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _archiving = false);
      }
    }
  }

  Future<void> _openAksiBatch(
    BatchStokSummary batchSummary,
    JenisMutasi initialJenis,
  ) async {
    final detail = _obatWithSatuan;
    if (detail == null) return;
    final satuanDasar = detail.satuanList.firstWhere((s) => s.isSatuanDasar);

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _BatchActionDialog(
        obat: detail.obat,
        satuanDasar: satuanDasar,
        batchSummary: batchSummary,
        initialJenis: initialJenis,
        stokRepository: widget.stokRepository,
      ),
    );
    if (!mounted) return;
    if (result == true) {
      await _loadAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final obat = _obatWithSatuan?.obat;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(obat?.namaObat ?? 'Detail Obat'),
          bottom: const TabBar(
            tabs: <Widget>[
              Tab(text: 'Ringkasan'),
              Tab(text: 'Batch & ED'),
              Tab(text: 'Kartu Stok'),
            ],
          ),
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorMessage != null || _obatWithSatuan == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.error_outline,
                size: 44,
                color: AppTheme.dangerRed,
              ),
              const SizedBox(height: 12),
              Text(
                _errorMessage ?? 'Data obat tidak tersedia',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _loadAll,
                icon: const Icon(Icons.refresh),
                label: const Text('Muat Ulang'),
              ),
            ],
          ),
        ),
      );
    }

    return TabBarView(
      children: <Widget>[
        _buildTabRingkasan(),
        _buildTabBatch(),
        _buildTabKartuStok(),
      ],
    );
  }

  Widget _buildTabRingkasan() {
    final detail = _obatWithSatuan!;
    final obat = detail.obat;
    final summary = _summary;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  obat.namaObat,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'SKU: ${obat.kodeSku}${obat.zatAktif != null ? ' | Zat aktif: ${obat.zatAktif}' : ''}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    GolonganBadge(golongan: obat.golonganObat),
                    StatusPill(
                      text: 'SP ${obat.jenisSp.label}',
                      color: const Color(0xFF1E40AF),
                    ),
                    StatusPill(
                      text: obat.wajibResep ? 'Wajib Resep' : 'Tanpa Resep',
                      color: obat.wajibResep
                          ? AppTheme.dangerRed
                          : const Color(0xFF0F766E),
                    ),
                    if (obat.isOwa)
                      StatusPill(
                        text: obat.batasMaksOwa != null
                            ? 'OWA (maks ${obat.batasMaksOwa})'
                            : 'OWA',
                        color: const Color(0xFF0F766E),
                      ),
                    if (obat.isLasa)
                      const StatusPill(text: 'LASA', color: Color(0xFFB45309)),
                    if (obat.lemariKhususNpp)
                      const StatusPill(
                        text: 'Lemari NPP',
                        color: Color(0xFF6A1B9A),
                      ),
                    StatusPill(
                      text: obat.kondisiSuhu.label,
                      color: const Color(0xFF0369A1),
                    ),
                    if (!obat.statusDijual)
                      const StatusPill(
                        text: 'Tidak Dijual',
                        color: Color(0xFF9A3412),
                      ),
                    if (!obat.isAktif)
                      const StatusPill(
                        text: 'Diarsipkan',
                        color: Color(0xFF475569),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 300 ||
                        MediaQuery.textScalerOf(context).scale(1) > 1.25;
                    final layakTile = _MetricTile(
                      label: 'Stok Layak Jual',
                      value:
                          '${summary?.totalStokLayakJual ?? 0} ${obat.satuanDasar}',
                    );
                    final karantinaTile = _MetricTile(
                      label: 'Karantina / ED Aktif',
                      value:
                          '${summary?.totalStokKarantina ?? 0} / ${summary?.totalStokEdAktif ?? 0}',
                    );
                    if (narrow) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          layakTile,
                          const SizedBox(height: 8),
                          karantinaTile,
                        ],
                      );
                    }
                    return Row(
                      children: <Widget>[
                        Expanded(child: layakTile),
                        const SizedBox(width: 10),
                        Expanded(child: karantinaTile),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        if (!obat.isAktif) ...<Widget>[
          const SizedBox(height: 12),
          const InfoBannerBox(
            isWarning: true,
            icon: Icons.archive_outlined,
            text:
                'Obat ini sedang diarsipkan. Aktifkan kembali untuk mencatat stok masuk atau keluar FEFO.',
          ),
        ],
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 320 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.25;
            final masukBtn = ElevatedButton.icon(
              onPressed: obat.isAktif ? _openStokMasuk : null,
              icon: const Icon(Icons.add),
              label: const Text('Stok Masuk'),
            );
            final keluarBtn = ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.submitTeal,
              ),
              onPressed: obat.isAktif ? _openKeluarFefo : null,
              icon: const Icon(Icons.remove),
              label: const Text('Keluar FEFO'),
            );
            final editBtn = OutlinedButton.icon(
              onPressed: _openEdit,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit Obat'),
            );
            final arsipBtn = OutlinedButton.icon(
              onPressed: _archiving ? null : _toggleArsip,
              icon: Icon(
                obat.isAktif ? Icons.archive_outlined : Icons.unarchive_outlined,
              ),
              label: Text(obat.isAktif ? 'Arsipkan' : 'Aktifkan'),
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  masukBtn,
                  const SizedBox(height: 8),
                  keluarBtn,
                  const SizedBox(height: 8),
                  editBtn,
                  const SizedBox(height: 8),
                  arsipBtn,
                ],
              );
            }
            return Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(child: masukBtn),
                    const SizedBox(width: 10),
                    Expanded(child: keluarBtn),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(child: editBtn),
                    const SizedBox(width: 10),
                    Expanded(child: arsipBtn),
                  ],
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Satuan & Harga Jual',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.brandBlue,
                  ),
                ),
                const SizedBox(height: 8),
                ...detail.satuanList.map((s) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${s.namaSatuan} (1 = ${s.faktorKeDasar} ${obat.satuanDasar})${s.barcode != null ? '\nBarcode: ${s.barcode}' : ''}',
                            style: const TextStyle(fontSize: 13.5),
                          ),
                        ),
                        Text(
                          formatRupiah(s.hargaJual),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
                const Divider(height: 18),
                _DetailRow(
                  label: 'Harga Beli Referensi',
                  value: '${formatRupiah(obat.hargaBeliReferensi)} / ${obat.satuanDasar}',
                ),
                _DetailRow(
                  label: 'Stok Minimal',
                  value: '${obat.stokMinimal} ${obat.satuanDasar}',
                ),
                _DetailRow(
                  label: 'Bentuk & Kekuatan',
                  value:
                      '${obat.bentukSediaan ?? '-'} | ${obat.kekuatan ?? '-'}',
                ),
                _DetailRow(
                  label: 'Ketentuan Retur PBF',
                  value: obat.statusReturPbf == StatusReturPbf.batasHari
                      ? 'Maks ${obat.batasReturEdHari} hari sebelum ED'
                      : obat.statusReturPbf.label,
                ),
                _DetailRow(
                  label: 'Lokasi Rak',
                  value: obat.lokasiRak ?? '-',
                ),
                _DetailRow(
                  label: 'NIE BPOM',
                  value: obat.nieBpom ?? '-',
                ),
                _DetailRow(
                  label: 'Pabrik / Prinsipal',
                  value: obat.pabrikPrinsipal ?? '-',
                ),
                _DetailRow(
                  label: 'Status Penjualan',
                  value: obat.statusDijual ? 'Dijual' : 'Tidak Dijual',
                ),
                _DetailRow(
                  label: 'Kategori Terapi',
                  value: (obat.kategoriTerapi ?? '').trim().isEmpty
                      ? '-'
                      : obat.kategoriTerapi!,
                ),
                _DetailRow(
                  label: 'Indikasi',
                  value: (obat.indikasi ?? '').trim().isEmpty
                      ? '-'
                      : obat.indikasi!,
                ),
                _DetailRow(
                  label: 'Catatan Lainnya',
                  value: (obat.catatan ?? '').trim().isEmpty
                      ? '-'
                      : obat.catatan!,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTabBatch() {
    final obat = _obatWithSatuan!.obat;
    if (_batches.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text('Belum ada batch tercatat untuk obat ini.'),
              if (!obat.isAktif) ...<Widget>[
                const SizedBox(height: 10),
                const InfoBannerBox(
                  isWarning: true,
                  icon: Icons.archive_outlined,
                  text:
                      'Obat sedang diarsipkan. Aktifkan kembali di tab Ringkasan untuk mencatat stok masuk.',
                ),
              ],
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: obat.isAktif ? _openStokMasuk : null,
                icon: const Icon(Icons.add),
                label: const Text('Catat Stok Masuk Pertama'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _batches.length,
      itemBuilder: (context, index) {
        final item = _batches[index];
        final batch = item.batch;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Batch ${batch.nomorBatch}'
                          '${batch.supplierKonsinyasiId == null ? '' : ' · Titipan'}',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      StatusEdBadge(
                        status: item.statusEd,
                        sisaHari: item.sisaHari,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'ED: ${formatTanggalId(batch.tanggalEd)} (${batch.tanggalEd}) | Status: ${batch.statusBatch.label}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Saldo Aktif: ${item.saldoAktif} ${obat.satuanDasar} | Karantina: ${item.saldoKarantina} ${obat.satuanDasar}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      if (item.saldoAktif > 0)
                        OutlinedButton(
                          onPressed: () =>
                              _openAksiBatch(item, JenisMutasi.karantinaMasuk),
                          child: const Text('Karantina'),
                        ),
                      if (batch.statusBatch != StatusBatch.dimusnahkanLot &&
                          (item.saldoAktif > 0 || item.saldoKarantina > 0))
                        OutlinedButton(
                          onPressed: () =>
                              _openAksiBatch(item, JenisMutasi.returPbf),
                          child: const Text('Retur PBF'),
                        ),
                      if (batch.statusBatch != StatusBatch.dimusnahkanLot &&
                          (item.saldoAktif > 0 || item.saldoKarantina > 0))
                        OutlinedButton(
                          onPressed: () =>
                              _openAksiBatch(item, JenisMutasi.penarikanRecall),
                          child: const Text('Recall'),
                        ),
                      if (item.saldoKarantina > 0)
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.dangerRed,
                          ),
                          onPressed: () =>
                              _openAksiBatch(item, JenisMutasi.pemusnahan),
                          child: const Text('Pemusnahan (BAP)'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTabKartuStok() {
    final obat = _obatWithSatuan!.obat;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        DropdownButtonFormField<String?>(
          key: ValueKey<String?>(_selectedBatchFilterId),
          initialValue: _selectedBatchFilterId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Filter Batch'),
          items: <DropdownMenuItem<String?>>[
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('Semua Batch'),
            ),
            ..._batches.map(
              (b) => DropdownMenuItem<String?>(
                value: b.batch.id,
                child: Text('${b.batch.nomorBatch} (ED ${b.batch.tanggalEd})'),
              ),
            ),
          ],
          onChanged: (val) async {
            setState(() => _selectedBatchFilterId = val);
            await _loadAll();
          },
        ),
        const SizedBox(height: 12),
        if (_mutasiList.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text('Belum ada mutasi pada kartu stok obat ini.'),
            ),
          )
        else
          ..._mutasiList.map((m) {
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
                              m.jenisMutasi.label,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              m.waktuMutasi,
                              textAlign: TextAlign.end,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Batch ${m.nomorBatchSnapshot} (ED ${m.tanggalEdSnapshot})',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: <Widget>[
                          Text(
                            'Masuk: ${m.qtyMasuk} | Keluar: ${m.qtyKeluar} | Karantina: ${m.efekStokKarantina >= 0 ? '+${m.efekStokKarantina}' : '${m.efekStokKarantina}'}',
                            style: const TextStyle(fontSize: 13),
                          ),
                          Text(
                            'Saldo: ${m.saldoAkhirBatch} / ${m.saldoAkhirObat} ${obat.satuanDasar}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if ((m.noDokumenRef ?? '').isNotEmpty ||
                          (m.catatan ?? '').isNotEmpty) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          <String>[
                            if ((m.noDokumenRef ?? '').isNotEmpty)
                              'Ref: ${m.noDokumenRef}',
                            if ((m.catatan ?? '').isNotEmpty) m.catatan!,
                          ].join(' | '),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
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

class _BatchActionDialog extends StatefulWidget {
  const _BatchActionDialog({
    required this.obat,
    required this.satuanDasar,
    required this.batchSummary,
    required this.initialJenis,
    required this.stokRepository,
  });

  final Obat obat;
  final SatuanObat satuanDasar;
  final BatchStokSummary batchSummary;
  final JenisMutasi initialJenis;
  final StokRepository stokRepository;

  @override
  State<_BatchActionDialog> createState() => _BatchActionDialogState();
}

class _BatchActionDialogState extends State<_BatchActionDialog> {
  final _qtyController = TextEditingController(text: '1');
  final _refController = TextEditingController();
  final _tujuanController = TextEditingController();
  final _catatanController = TextEditingController();
  bool _submitting = false;
  late bool _dariKarantina;
  PerlakuanRecall? _perlakuanRecall;
  String? _error;

  bool get _supportsKarantinaSource =>
      widget.initialJenis == JenisMutasi.returPbf ||
      widget.initialJenis == JenisMutasi.penarikanRecall;

  @override
  void initState() {
    super.initState();
    _dariKarantina = _supportsKarantinaSource &&
        widget.batchSummary.saldoAktif == 0 &&
        widget.batchSummary.saldoKarantina > 0;
  }

  @override
  void dispose() {
    _qtyController.dispose();
    _refController.dispose();
    _tujuanController.dispose();
    _catatanController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _error = null);
    final qty = int.tryParse(_qtyController.text.trim()) ?? 0;
    if (qty <= 0) {
      setState(() => _error = 'Jumlah harus lebih dari 0.');
      return;
    }

    final isRecall = widget.initialJenis == JenisMutasi.penarikanRecall;
    if (isRecall && _perlakuanRecall == null) {
      setState(
        () => _error = 'Pilih perlakuan recall: Diganti PBF, Diganti Tunai, atau Tanpa Ganti.',
      );
      return;
    }

    setState(() => _submitting = true);
    var succeeded = false;
    try {
      await widget.stokRepository.catatMutasiBatchSpesifik(
        obatId: widget.obat.id,
        batchId: widget.batchSummary.batch.id,
        jenisMutasi: widget.initialJenis,
        satuan: widget.satuanDasar,
        qtyInput: qty,
        dariKarantina: _supportsKarantinaSource && _dariKarantina,
        noDokumenRef: _refController.text,
        sumberAtauTujuan: _tujuanController.text,
        catatan: _catatanController.text,
        perlakuanRecall: isRecall ? _perlakuanRecall : null,
      );
      succeeded = true;
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } on InsufficientStockException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } on BatchStatusException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Gagal memproses mutasi batch: $e');
      }
    } finally {
      if (!succeeded && mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPemusnahan = widget.initialJenis == JenisMutasi.pemusnahan;
    final isRecall = widget.initialJenis == JenisMutasi.penarikanRecall;
    final hasBothSources = _supportsKarantinaSource &&
        widget.batchSummary.saldoAktif > 0 &&
        widget.batchSummary.saldoKarantina > 0;
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
      title: Text(widget.initialJenis.label),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Batch ${widget.batchSummary.batch.nomorBatch} (ED ${widget.batchSummary.batch.tanggalEd})',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            if (hasBothSources) ...<Widget>[
              SegmentedToggle(
                label: 'Sumber Stok Potong',
                leftLabel: 'Aktif (${widget.batchSummary.saldoAktif})',
                rightLabel: 'Karantina (${widget.batchSummary.saldoKarantina})',
                isLeftSelected: !_dariKarantina,
                onChanged: (leftSelected) =>
                    setState(() => _dariKarantina = !leftSelected),
              ),
              const SizedBox(height: 10),
            ] else if (_supportsKarantinaSource && _dariKarantina) ...<Widget>[
              InfoBannerBox(
                text:
                    'Dipotong dari Saldo Karantina (${widget.batchSummary.saldoKarantina} ${widget.obat.satuanDasar}).',
              ),
              const SizedBox(height: 10),
            ],
            if (_error != null) ...<Widget>[
              InfoBannerBox(
                text: _error!,
                isWarning: true,
                icon: Icons.error_outline,
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _qtyController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Jumlah (${widget.obat.satuanDasar}) *',
              ),
            ),
            const SizedBox(height: 10),
            if (isRecall) ...<Widget>[
              DropdownButtonFormField<PerlakuanRecall>(
                key: const Key('recall_perlakuan_dropdown'),
                initialValue: _perlakuanRecall,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Perlakuan Recall *',
                ),
                items: <DropdownMenuItem<PerlakuanRecall>>[
                  for (final p in PerlakuanRecall.values)
                    DropdownMenuItem<PerlakuanRecall>(
                      value: p,
                      child: Text(p.label),
                    ),
                ],
                onChanged: _submitting
                    ? null
                    : (v) => setState(() => _perlakuanRecall = v),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: _refController,
              decoration: InputDecoration(
                labelText: isPemusnahan
                    ? 'Nomor BAP Pemusnahan *'
                    : 'No. Dokumen Referensi',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tujuanController,
              decoration: const InputDecoration(
                labelText: 'Sumber / Tujuan',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _catatanController,
              maxLines: 2,
              decoration: InputDecoration(
                labelText:
                    isPemusnahan ? 'Catatan Pemusnahan *' : 'Catatan',
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: _submitting ? null : _submit,
          child: const Text('Simpan'),
        ),
      ],
    ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.fieldFill,
        borderRadius: BorderRadius.circular(8),
      ),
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
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final valueText = Text(
      value,
      style: const TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: AppTheme.textPrimary,
      ),
    );
    final labelText = Text(
      label,
      style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.2;
        if (narrow) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                labelText,
                const SizedBox(height: 2),
                valueText,
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(width: 140, child: labelText),
              Expanded(child: valueText),
            ],
          ),
        );
      },
    );
  }
}
