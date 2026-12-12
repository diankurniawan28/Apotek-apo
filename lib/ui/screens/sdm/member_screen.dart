import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/member_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/member.dart';
import '../../../domain/models/pengguna.dart';
import '../../widgets/farmasi_badges.dart';

class MemberScreen extends StatefulWidget {
  const MemberScreen({
    super.key,
    required this.memberRepository,
    required this.penggunaRepository,
    this.clock,
    this.onDataMutated,
  });

  final MemberRepository memberRepository;
  final PenggunaRepository penggunaRepository;
  final DateTime Function()? clock;
  final VoidCallback? onDataMutated;

  @override
  State<MemberScreen> createState() => _MemberScreenState();
}

class _MemberScreenState extends State<MemberScreen> {
  bool _loading = true;
  String? _error;
  List<MemberDenganSaldo> _members = const <MemberDenganSaldo>[];
  List<Pengguna> _users = const <Pengguna>[];
  String? _aktorId;
  final TextEditingController _cariCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cariCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = await widget.penggunaRepository.listPengguna();
      final aktif = users.where((u) => u.isAktif).toList(growable: false);
      _aktorId ??= _pilihAktorDefault(aktif);
      final members = await widget.memberRepository.listMember(
        cari: _cariCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _users = aktif;
        _members = members;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat member: $e';
        _loading = false;
      });
    }
  }

  String? _pilihAktorDefault(List<Pengguna> aktif) {
    for (final u in aktif) {
      if (u.peran == PeranPengguna.apj) return u.id;
    }
    return aktif.isEmpty ? null : aktif.first.id;
  }

  Pengguna? get _aktor {
    for (final u in _users) {
      if (u.id == _aktorId) return u;
    }
    return _users.isEmpty ? null : _users.first;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _tambahMember() async {
    final aktor = _aktor;
    if (aktor == null) {
      _snack('Pilih petugas terlebih dahulu.');
      return;
    }
    final namaCtrl = TextEditingController();
    final teleponCtrl = TextEditingController();
    final hasil = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Daftarkan member'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: namaCtrl,
              decoration: const InputDecoration(labelText: 'Nama *'),
            ),
            TextField(
              controller: teleponCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Telepon'),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Hanya nama dan telepon. Jangan simpan data pasien.',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (hasil != true) {
      namaCtrl.dispose();
      teleponCtrl.dispose();
      return;
    }
    try {
      await widget.memberRepository.simpanMember(
        nama: namaCtrl.text,
        telepon: teleponCtrl.text,
        aktorId: aktor.id,
      );
      _snack('Member terdaftar.');
      widget.onDataMutated?.call();
      await _load();
    } on DomainValidationException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('Gagal mendaftarkan member: $e');
    } finally {
      namaCtrl.dispose();
      teleponCtrl.dispose();
    }
  }

  Future<void> _bukaDetail(MemberDenganSaldo m) async {
    final aktor = _aktor;
    if (aktor == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _DetailMemberSheet(
        member: m,
        aktor: aktor,
        repository: widget.memberRepository,
        onChanged: () {
          widget.onDataMutated?.call();
          _load();
        },
        snack: _snack,
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _cariCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Cari nama / telepon',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onSubmitted: (_) => _load(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: _tambahMember,
                tooltip: 'Daftarkan member',
                icon: const Icon(Icons.person_add_alt_1_outlined),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: DropdownButtonFormField<String>(
            initialValue: _aktorId,
            decoration: const InputDecoration(labelText: 'Petugas login'),
            items: _users
                .map(
                  (u) => DropdownMenuItem<String>(
                    value: u.id,
                    child: Text('${u.nama} · ${u.peran.label}'),
                  ),
                )
                .toList(),
            onChanged: (v) => setState(() => _aktorId = v),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: InfoBannerBox(isWarning: true, text: _error!),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: _members.isEmpty
                          ? ListView(
                              padding: const EdgeInsets.all(24),
                              children: const <Widget>[
                                InfoBannerBox(
                                  text: 'Belum ada member. Daftarkan lewat '
                                      'tombol tambah.',
                                ),
                              ],
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(16),
                              itemCount: _members.length,
                              itemBuilder: (_, i) {
                                final m = _members[i];
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 6),
                                  child: ListTile(
                                    title: Text(m.member.nama),
                                    subtitle: Text(m.member.telepon ?? '-'),
                                    trailing: Text(
                                      '${m.saldoPoin} poin',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    onTap: () => _bukaDetail(m),
                                  ),
                                );
                              },
                            ),
                    ),
        ),
      ],
    );
  }
}

class _DetailMemberSheet extends StatefulWidget {
  const _DetailMemberSheet({
    required this.member,
    required this.aktor,
    required this.repository,
    required this.onChanged,
    required this.snack,
  });

  final MemberDenganSaldo member;
  final Pengguna aktor;
  final MemberRepository repository;
  final VoidCallback onChanged;
  final void Function(String) snack;

  @override
  State<_DetailMemberSheet> createState() => _DetailMemberSheetState();
}

class _DetailMemberSheetState extends State<_DetailMemberSheet> {
  late Future<List<MemberPoinMutasi>> _futureMutasi;

  @override
  void initState() {
    super.initState();
    _futureMutasi = widget.repository.listMutasi(widget.member.member.id);
  }

  Future<void> _aksi(String tipe) async {
    final poinCtrl = TextEditingController();
    final alasanCtrl = TextEditingController();
    final rujukanCtrl = TextEditingController();
    final hasil = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tipe == 'earn'
              ? 'Tambah poin (earn)'
              : tipe == 'redeem'
                  ? 'Tukar poin'
                  : 'Koreksi poin',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: poinCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Poin *'),
            ),
            if (tipe == 'earn')
              TextField(
                controller: rujukanCtrl,
                decoration: const InputDecoration(
                  labelText: 'ID / nomor transaksi *',
                ),
              ),
            if (tipe != 'earn')
              TextField(
                controller: alasanCtrl,
                decoration: const InputDecoration(labelText: 'Alasan *'),
              ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (hasil != true) {
      poinCtrl.dispose();
      alasanCtrl.dispose();
      rujukanCtrl.dispose();
      return;
    }
    final poin = int.tryParse(poinCtrl.text.trim());
    if (poin == null || poin <= 0) {
      widget.snack('Poin harus angka lebih dari 0.');
      poinCtrl.dispose();
      alasanCtrl.dispose();
      rujukanCtrl.dispose();
      return;
    }
    try {
      if (tipe == 'earn') {
        await widget.repository.catatEarn(
          memberId: widget.member.member.id,
          poin: poin,
          rujukanTransaksiId: rujukanCtrl.text,
          aktorId: widget.aktor.id,
        );
      } else if (tipe == 'redeem') {
        await widget.repository.redeem(
          memberId: widget.member.member.id,
          poin: poin,
          alasan: alasanCtrl.text,
          aktorId: widget.aktor.id,
        );
      } else {
        await widget.repository.koreksi(
          memberId: widget.member.member.id,
          poin: poin,
          alasan: alasanCtrl.text,
          aktorId: widget.aktor.id,
        );
      }
      widget.snack('Mutasi poin tersimpan.');
      widget.onChanged();
      if (mounted) {
        setState(() {
          _futureMutasi =
              widget.repository.listMutasi(widget.member.member.id);
        });
      }
    } on DomainValidationException catch (e) {
      widget.snack(e.message);
    } catch (e) {
      widget.snack('Gagal menyimpan poin: $e');
    } finally {
      poinCtrl.dispose();
      alasanCtrl.dispose();
      rujukanCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member.member;
    final bisaKoreksi = widget.aktor.peran == PeranPengguna.apj;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Text(
            m.nama,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          Text('${m.telepon ?? '-'} · daftar ${m.tanggalDaftar}'),
          const SizedBox(height: 8),
          InfoBannerBox(
            text: 'Saldo ${widget.member.saldoPoin} poin. Saldo selalu jumlah '
                'mutasi, bukan angka tersimpan.',
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton(
                onPressed: () => _aksi('earn'),
                child: const Text('Earn'),
              ),
              OutlinedButton(
                onPressed: () => _aksi('redeem'),
                child: const Text('Redeem'),
              ),
              if (bisaKoreksi)
                TextButton(
                  onPressed: () => _aksi('koreksi'),
                  child: const Text('Koreksi'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Riwayat mutasi',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          FutureBuilder<List<MemberPoinMutasi>>(
            future: _futureMutasi,
            builder: (ctx, snap) {
              if (!snap.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final list = snap.data!;
              if (list.isEmpty) {
                return const InfoBannerBox(text: 'Belum ada mutasi poin.');
              }
              return Column(
                children: list
                    .map(
                      (x) => ListTile(
                        dense: true,
                        leading: Text(
                          x.tipe == TipePoinMutasi.redeem ? '-' : '+',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: x.tipe == TipePoinMutasi.redeem
                                ? Colors.red
                                : Colors.green,
                          ),
                        ),
                        title: Text(
                          '${x.poin} poin · ${x.tipe.label}',
                        ),
                        subtitle: Text(
                          '${x.waktu.substring(0, 16).replaceFirst('T', ' ')}'
                          '${x.alasan == null ? '' : ' · ${x.alasan}'}',
                        ),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}
