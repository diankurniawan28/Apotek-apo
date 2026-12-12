import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/akuntansi_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/enums/akuntansi_enums.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/akuntansi.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/utils/rupiah.dart';

/// Layar Saldo Awal (Fase 5): isi nominal per akun dengan tanggal dan nomor
/// bukti, lihat pratinjau debit/kredit berjalan, lalu final dan bekukan.
/// Hanya APJ yang dapat mengisi dan membekukan (RBAC brief Bagian 10).
class SaldoAwalScreen extends StatefulWidget {
  const SaldoAwalScreen({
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
  State<SaldoAwalScreen> createState() => _SaldoAwalScreenState();
}

class _SaldoAwalScreenState extends State<SaldoAwalScreen> {
  bool _loading = true;
  String? _error;
  List<Akun> _akunList = const <Akun>[];
  Map<String, SaldoAwalAkun> _saldoAwalByAkun = const <String, SaldoAwalAkun>{};
  PratinjauSaldoAwal? _pratinjau;
  List<Pengguna> _apjList = const <Pengguna>[];
  String? _aktorId;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final akunList = await widget.akuntansiRepository.listAkun();
      final baris = await widget.akuntansiRepository.listSaldoAwal();
      final pratinjau = await widget.akuntansiRepository.pratinjauSaldoAwal();
      final penggunaRepo = widget.penggunaRepository;
      final apj = penggunaRepo == null
          ? const <Pengguna>[]
          : (await penggunaRepo.listPengguna(hanyaAktif: true))
              .where((u) => u.peran == PeranPengguna.apj)
              .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _akunList = akunList
            .where((a) => a.kode != '3-2000')
            .toList(growable: false);
        _saldoAwalByAkun = <String, SaldoAwalAkun>{
          for (final b in baris) b.akunId: b,
        };
        _pratinjau = pratinjau;
        _apjList = apj;
        _aktorId ??= apj.isEmpty ? null : apj.first.id;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat saldo awal: $e';
        _loading = false;
      });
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

  Future<void> _editBaris(Akun akun) async {
    final aktor = _aktor;
    if (aktor == null) {
      _showSnack('Pilih pengguna APJ terlebih dahulu.');
      return;
    }
    final lama = _saldoAwalByAkun[akun.id];
    final nominalC = TextEditingController(
      text: lama == null ? '' : lama.nominal.toString(),
    );
    final tanggalC = TextEditingController(
      text: lama?.tanggalBukti ?? _formatTanggal(_now()),
    );
    final noBuktiC = TextEditingController(text: lama?.noBukti ?? '');
    final keteranganC = TextEditingController(text: lama?.keterangan ?? '');
    final formKey = GlobalKey<FormState>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${akun.kode} - ${akun.nama}'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextFormField(
                  controller: nominalC,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'Nominal (Rupiah)'),
                  validator: (v) =>
                      (int.tryParse(v ?? '') == null || (int.parse(v!) < 0))
                          ? 'Nominal berupa angka >= 0'
                          : null,
                ),
                TextFormField(
                  controller: tanggalC,
                  decoration: const InputDecoration(
                      labelText: 'Tanggal bukti (YYYY-MM-DD)'),
                  validator: (v) => ((v ?? '').trim().length != 10)
                      ? 'Format YYYY-MM-DD'
                      : null,
                ),
                TextFormField(
                  controller: noBuktiC,
                  decoration: const InputDecoration(
                      labelText: 'Nomor bukti (wajib)'),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Nomor bukti wajib diisi'
                      : null,
                ),
                TextFormField(
                  controller: keteranganC,
                  decoration:
                      const InputDecoration(labelText: 'Keterangan (opsional)'),
                ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.of(ctx).pop(true);
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    try {
      await widget.akuntansiRepository.simpanSaldoAwalDraft(
        akunId: akun.id,
        tanggalBukti: tanggalC.text.trim(),
        nominal: int.parse(nominalC.text.trim()),
        noBukti: noBuktiC.text.trim(),
        keterangan: keteranganC.text.trim(),
        aktorId: aktor.id,
        aktorPeran: aktor.peran,
      );
      widget.onDataMutated?.call();
      await _muat();
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (e) {
      _showSnack('Gagal menyimpan saldo awal: $e');
    }
  }

  Future<void> _finalisasi() async {
    final aktor = _aktor;
    if (aktor == null) {
      _showSnack('Pilih pengguna APJ terlebih dahulu.');
      return;
    }
    final pratinjau = _pratinjau;
    if (pratinjau == null || !pratinjau.seimbang) {
      _showSnack('Saldo awal belum seimbang; final terkunci.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Bekukan saldo awal?'),
        content: const Text(
          'Setelah dibekukan, baris saldo awal tidak dapat diubah atau '
          'dihapus. Koreksi hanya lewat jurnal koreksi di periode terbuka.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Final & Bekukan'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final jumlah = await widget.akuntansiRepository.finalisasiSaldoAwal(
        aktorId: aktor.id,
        aktorPeran: aktor.peran,
        namaApoteker: aktor.nama,
        nomorSipa: aktor.nomorSipa,
      );
      widget.onDataMutated?.call();
      await _muat();
      _showSnack('Saldo awal $jumlah akun dibekukan dan dijurnal.');
    } on DomainValidationException catch (e) {
      _showSnack(e.message);
    } catch (e) {
      _showSnack('Gagal membekukan saldo awal: $e');
    }
  }

  String _formatTanggal(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: _muat, child: const Text('Coba lagi')),
          ],
        ),
      );
    }
    final pratinjau = _pratinjau;
    final semuanyaFinal = _saldoAwalByAkun.values.isNotEmpty &&
        _saldoAwalByAkun.values
            .every((b) => b.status == StatusSaldoAwal.final_);
    final bisaEdit = _aktor != null && !semuanyaFinal;

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(
            children: <Widget>[
              const Text('Bertindak sebagai APJ:'),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButton<String>(
                  value: _aktorId,
                  isExpanded: true,
                  hint: const Text('Pilih APJ'),
                  items: <DropdownMenuItem<String>>[
                    for (final p in _apjList)
                      DropdownMenuItem<String>(
                        value: p.id,
                        child: Text(p.nama),
                      ),
                  ],
                  onChanged: bisaEdit
                      ? (v) => setState(() => _aktorId = v)
                      : null,
                ),
              ),
            ],
          ),
        ),
        if (_apjList.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Tidak ada pengguna APJ aktif. Saldo awal hanya bisa dilihat; '
              'isi dan final memerlukan APJ.',
            ),
          ),
        Expanded(
          child: _akunList.isEmpty
              ? const Center(child: Text('Bagan akun belum tersedia.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _akunList.length,
                  itemBuilder: (ctx, i) {
                    final akun = _akunList[i];
                    final baris = _saldoAwalByAkun[akun.id];
                    final pBaris = pratinjau?.baris
                        .where((b) => b.akunId == akun.id)
                        .toList(growable: false);
                    final debit = (pBaris != null && pBaris.isNotEmpty)
                        ? pBaris.first.debit
                        : 0;
                    final kredit = (pBaris != null && pBaris.isNotEmpty)
                        ? pBaris.first.kredit
                        : 0;
                    return Card(
                      child: ListTile(
                        title: Text('${akun.kode} - ${akun.nama}'),
                        subtitle: Text(
                          baris == null
                              ? 'Belum diisi'
                              : '${baris.tanggalBukti} | Bukti: ${baris.noBukti}'
                              '${baris.keterangan == null ? '' : '\n${baris.keterangan}'}'
                              '${baris.status == StatusSaldoAwal.final_ && (baris.namaApoteker ?? '').isNotEmpty ? '\nFinal: ${baris.namaApoteker} (SIPA ${baris.nomorSipa ?? '-'}) · ${baris.dibekukanPada ?? '-'}' : ''}',
                        ),
                        trailing: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              formatRupiah(baris?.nominal ?? 0),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              debit > 0 ? 'Debit' : (kredit > 0 ? 'Kredit' : '-'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (baris != null)
                              _StatusChip(status: baris.status),
                          ],
                        ),
                        onTap: bisaEdit ? () => _editBaris(akun) : null,
                      ),
                    );
                  },
                ),
        ),
        if (pratinjau != null)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            child: Column(
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text('Total debit: ${formatRupiah(pratinjau.totalDebit)}'),
                    Text('Total kredit: ${formatRupiah(pratinjau.totalKredit)}'),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: <Widget>[
                    Icon(
                      pratinjau.seimbang ? Icons.check_circle : Icons.warning,
                      size: 18,
                      color: pratinjau.seimbang
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      pratinjau.seimbang
                          ? 'Seimbang'
                          : 'Belum seimbang: '
                              '${formatRupiah((pratinjau.totalDebit - pratinjau.totalKredit).abs())}',
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed:
                          (bisaEdit && pratinjau.seimbang && _pratinjau!.baris.isNotEmpty)
                              ? _finalisasi
                              : null,
                      child: const Text('Final & Bekukan'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final StatusSaldoAwal status;

  @override
  Widget build(BuildContext context) {
    final final_ = status == StatusSaldoAwal.final_;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: final_
            ? Theme.of(context).colorScheme.primaryContainer
            : Theme.of(context).colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        final_ ? 'Final (beku)' : 'Draft',
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }
}
