import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/defecta_repository.dart';
import '../../../data/repositories/pembelian_repository.dart';
import '../../../data/repositories/supplier_repository.dart';
import '../../../domain/enums/farmasi_enums.dart';
import '../../../domain/models/defecta.dart';
import '../../../domain/models/supplier.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';

/// Defecta: daftar belanja otomatis dari selisih stok layak jual terhadap
/// stok minimal. Deterministik untuk data dan hari yang sama. Tombol
/// "Jadikan SP" membuat Surat Pesanan draft; menekan dua kali tidak
/// menduplikasi (kunci idempoten tanggal + supplier + isi item).
class DefectaScreen extends StatefulWidget {
  const DefectaScreen({
    super.key,
    required this.defectaRepository,
    required this.supplierRepository,
    required this.pembelianRepository,
    this.clock,
  });

  final DefectaRepository defectaRepository;
  final SupplierRepository supplierRepository;
  final PembelianRepository pembelianRepository;
  final DateTime Function()? clock;

  @override
  State<DefectaScreen> createState() => _DefectaScreenState();
}

class _DefectaScreenState extends State<DefectaScreen> {
  bool _loading = true;
  String? _error;
  List<DefectaItem> _items = const <DefectaItem>[];
  JenisSp? _filterJenis;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.defectaRepository.listDefecta(
        hariIni: _now(),
      );
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat defecta: $e';
        _loading = false;
      });
    }
  }

  List<DefectaItem> get _filtered {
    if (_filterJenis == null) return _items;
    return _items.where((e) => e.obat.jenisSp == _filterJenis).toList();
  }

  Future<void> _jadikanSp() async {
    final items = _filtered;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak ada item defecta.')),
      );
      return;
    }
    final jenisPerItem = <JenisSp>{};
    for (final e in items) {
      jenisPerItem.add(e.obat.jenisSp);
    }
    final jenisList = JenisSp.values
        .where((j) => jenisPerItem.contains(j))
        .toList(growable: false);
    final suppliers =
        await widget.supplierRepository.listSuppliers(includeArchived: false);
    if (!mounted) return;
    if (suppliers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Belum ada supplier aktif.')),
      );
      return;
    }
    Supplier? supplier;
    var submitting = false;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Jadikan Surat Pesanan'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${items.length} item · ${jenisList.length} SP draft '
                '(${jenisList.map((j) => j.label).join(', ')}). '
                'SP dibuat berstatus Draft; tekan ulang tidak menduplikasi.',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<Supplier>(
                initialValue: supplier,
                decoration:
                    const InputDecoration(labelText: 'Supplier tujuan'),
                items: suppliers
                    .map(
                      (s) => DropdownMenuItem<Supplier>(
                        value: s,
                        child: Text(s.namaSupplier),
                      ),
                    )
                    .toList(growable: false),
                onChanged: submitting
                    ? null
                    : (v) => setDlg(() => supplier = v),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: submitting || supplier == null
                  ? null
                  : () async {
                      setDlg(() => submitting = true);
                      try {
                        final dibuat = await widget.defectaRepository
                            .jadikanSpPerGolongan(
                          items: items,
                          supplierId: supplier!.id,
                          tanggal: _now(),
                        );
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(
                                '${dibuat.length} SP draft dibuat: '
                                '${dibuat.map((e) => e.suratPesanan.nomorSp).join(', ')}',
                              ),
                            ),
                          );
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx)
                              .showSnackBar(SnackBar(content: Text('$e')));
                          setDlg(() => submitting = false);
                        }
                      }
                    },
              child: const Text('Buat SP'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SP draft selesai dibuat. Cek daftar SP.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    final totalQty =
        filtered.fold<int>(0, (sum, e) => sum + e.qtyUsul);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_jadikan_sp',
        onPressed: filtered.isEmpty ? null : _jadikanSp,
        icon: const Icon(Icons.shopping_cart_checkout_outlined),
        label: const Text('Jadikan SP'),
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    children: <Widget>[
                      ChoiceChip(
                        label: const Text('Semua'),
                        selected: _filterJenis == null,
                        onSelected: (_) => setState(() => _filterJenis = null),
                      ),
                      for (final j in JenisSp.values)
                        ChoiceChip(
                          label: Text(j.label),
                          selected: _filterJenis == j,
                          onSelected: (_) => setState(() => _filterJenis = j),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${filtered.length} item · kebutuhan $totalQty unit',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          ),
          const Divider(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            ElevatedButton(
                              onPressed: _load,
                              child: const Text('Coba Lagi'),
                            ),
                          ],
                        ),
                      )
                    : filtered.isEmpty
                        ? const Center(
                            child: Text('Defecta kosong: stok semua obat cukup.'),
                          )
                        : ListView.separated(
                            padding:
                                const EdgeInsets.fromLTRB(16, 8, 16, 90),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 6),
                            itemBuilder: (context, i) {
                              final e = filtered[i];
                              return Card(
                                child: ListTile(
                                  title: Text(e.obat.namaObat),
                                  subtitle: Text(
                                    'Stok ${e.stokLayakJual} / minimal '
                                    '${e.stokMinimal} ${e.satuanDasar}'
                                    ' · ${e.obat.jenisSp.label}'
                                    '${e.rakTerkunci ? '' : '\n⚠ Perlu dirapikan: ${e.namaRak == null ? 'rak belum ditentukan' : 'rak ${e.namaRak} bukan lemari terkunci'}'}',
                                  ),
                                  trailing: StatusPill(
                                    text: '+${e.qtyUsul} ${e.satuanDasar}',
                                    color: AppTheme.brandBlue,
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
