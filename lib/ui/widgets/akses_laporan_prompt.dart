import 'package:material_ui/material_ui.dart';

import '../../data/repositories/pengguna_repository.dart';
import '../../domain/models/pengguna.dart';

class AksesLaporanPrompt extends StatelessWidget {
  const AksesLaporanPrompt({
    super.key,
    required this.namaLaporan,
    required this.repository,
    required this.onVerified,
    this.error,
  });

  final String namaLaporan;
  final PenggunaRepository? repository;
  final ValueChanged<AksesLaporan> onVerified;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final repo = repository;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              error ?? 'Verifikasi PIN petugas untuk membuka $namaLaporan.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: repo == null
                  ? null
                  : () async {
                      final akses = await showDialog<AksesLaporan>(
                        context: context,
                        builder: (_) => _DialogPinLaporan(
                          repository: repo,
                          namaLaporan: namaLaporan,
                        ),
                      );
                      if (context.mounted && akses != null) onVerified(akses);
                    },
              child: Text('Buka $namaLaporan'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogPinLaporan extends StatefulWidget {
  const _DialogPinLaporan({
    required this.repository,
    required this.namaLaporan,
  });

  final PenggunaRepository repository;
  final String namaLaporan;

  @override
  State<_DialogPinLaporan> createState() => _DialogPinLaporanState();
}

class _DialogPinLaporanState extends State<_DialogPinLaporan> {
  late final Future<List<Pengguna>> _pengguna =
      widget.repository.listPengguna(hanyaAktif: true);
  final _pin = TextEditingController();
  String? _penggunaId;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _verifikasi() async {
    final id = _penggunaId;
    if (id == null || _busy) return;
    if (!RegExp(r'^\d{6}$').hasMatch(_pin.text)) {
      setState(() => _error = 'Masukkan PIN 6 digit.');
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final akses = await widget.repository.verifikasiAksesLaporan(
        penggunaId: id,
        pin: _pin.text,
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(akses);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      scrollable: true,
      title: Text('PIN untuk ${widget.namaLaporan}'),
      content: FutureBuilder<List<Pengguna>>(
        future: _pengguna,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Text('Daftar petugas gagal dimuat.');
          }
          final users = snapshot.data;
          if (users == null) return const LinearProgressIndicator();
          if (users.isEmpty) return const Text('Belum ada petugas aktif.');
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                hint: const Text('Pilih petugas'),
                value: _penggunaId,
                isExpanded: true,
                items: [
                  for (final user in users)
                    DropdownMenuItem(
                      value: user.id,
                      child: Text(user.nama, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (id) => setState(() => _penggunaId = id),
              ),
              TextField(
                controller: _pin,
                obscureText: true,
                keyboardType: TextInputType.number,
                enabled: !_busy,
                decoration: InputDecoration(labelText: 'PIN', errorText: _error),
                onSubmitted: (_) => _verifikasi(),
              ),
            ],
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _penggunaId == null || _busy ? null : _verifikasi,
          child: const Text('Verifikasi'),
        ),
      ],
    );
  }
}
