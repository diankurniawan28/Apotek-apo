import '../../../services/privasi_foto.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import '../../../services/ai_settings_store.dart';
import '../../../services/gemini_foto_service.dart';

const draftLabel = 'Draf AI, belum diverifikasi';

/// Jalur pemakaian FotoPage. Hanya produkBaru yang bebas penahan sejak
/// v0.19.2 (keputusan owner, risiko diterima): kemasan obat wajar memuat
/// kata "Wajib Resep", alamat, telepon, dan NIE sehingga penahan
/// PIN/rahasia selalu salah blokir di jalur tambah produk baru.
/// Kasir dan faktur tetap memakai periksaFoto penuh seperti v0.19.1.
enum FotoJalur { produkBaru, kasir, faktur }

class FotoPage extends StatefulWidget {
  const FotoPage(this.kind, {this.jalur = FotoJalur.kasir, super.key});
  final AiDraftKind? kind;
  final FotoJalur jalur;
  @override
  State<FotoPage> createState() => _FotoState();
}

class _FotoState extends State<FotoPage> {
  final store = AiSettingsStore();
  final reader = GeminiFotoService();
  final keyInput = TextEditingController();
  Uint8List? image;
  Uint8List? ditahan;
  bool consent = false;
  bool busy = false;
  String message = '';

  @override
  void dispose() {
    if (widget.kind != null) tutupPratinjau();
    reader.dispose();
    keyInput.dispose();
    final old = image;
    if (old != null) MemoryImage(old).evict();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() { busy = true; message = ''; });
    try {
      await action();
    } on AiUnavailableException catch (e) {
      message = e.reason;
    } catch (_) {
      message = 'Tidak dapat memproses permintaan. Periksa izin, ukuran foto atau penyimpanan aman.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void pick(bool camera) => run(() async {
    consent = false;
    final old = image;
    if (old != null) await MemoryImage(old).evict();
    image = null;
    image = await pilihFoto(camera);
  });

  /// Hanya jalur produkBaru yang lewat tanpa penahan; kasir dan faktur
  /// tetap ditahan oleh periksaFoto penuh.
  bool get bebasPenahan => widget.jalur == FotoJalur.produkBaru;

  Future<void> kirim([Uint8List? paksa]) => run(() async {
    final png = paksa ?? image;
    if (png == null) return;
    if (paksa == null) consent = false;
    final akhir = Uint8List.fromList(png);
    if (!bebasPenahan && paksa == null && !await bolehKirimFoto(akhir)) {
      setState(() => ditahan = akhir);
      return;
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final key = await store.load();
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (key == null) throw const AiUnavailableException('Isi kunci di Pengaturan atau lanjut manual.');
    final draft = await reader.read(widget.kind!, akhir, key);
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, draft);
    }
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.kind == null ? 'Pengaturan AI' : 'Periksa foto')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Gemini 3.1 Flash-Lite • Hanya proyek tanpa penagihan. Kunci proyek berbayar bisa menimbulkan biaya. Google dapat memakai dan meninjau gambar serta hasil untuk pengembangan layanan.'),
      const SizedBox(height: 12),
      if (widget.kind == null) ...[
        TextField(controller: keyInput, obscureText: true, autocorrect: false, enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Kunci API baru (lokal)')),
        CheckboxListTile(value: consent, title: const Text('Saya memastikan billing proyek ini tidak aktif.'),
          onChanged: busy ? null : (v) => setState(() => consent = v == true)),
        FilledButton(onPressed: busy || !consent ? null : () => run(() async {
          final key = keyInput.text.trim();
          if (key.isEmpty) throw const AiUnavailableException('Kunci kosong.');
          await store.save(key);
          keyInput.clear();
          consent = false;
          message = 'Kunci tersimpan di perangkat.';
        }), child: const Text('Simpan kunci')),
        TextButton(onPressed: busy ? null : () => run(() async {
          await store.clear();
          keyInput.clear();
          message = 'Kunci dihapus.';
        }), child: const Text('Hapus kunci lokal')),
      ] else ...[
        const Text('Jangan kirim data pribadi atau rahasia. Tutupi identitas terlebih dahulu. Foto tidak disimpan oleh aplikasi.'),
        if (Platform.isAndroid) OutlinedButton(onPressed: busy ? null : () => pick(true), child: const Text('Ambil foto')),
        OutlinedButton(onPressed: busy ? null : () => pick(false), child: const Text('Pilih gambar')),
        if (image != null) ...[
          SizedBox(height: 320, child: InteractiveViewer(maxScale: 8, child: Image.memory(image!))),
          if (bebasPenahan) ...[
            const Text('Foto kemasan untuk produk baru tidak ditahan. '
                'Periksa kembali nama, NIE, batch, dan ED hasil bacaan AI sebelum menyimpan: '
                'draf AI bisa salah baca tulisan kemasan.'),
          ] else ...[
            const Text('Perbesar foto dan periksa semua sudut. Jika PIN, kata sandi, kunci API, '
                'kode QR atau data pasien terlihat, jangan kirim. Tutupi dulu lalu pilih ulang foto. '
                'Pemeriksaan lokal bisa melewatkan rahasia dan tidak menyamarkan gambar.'),
            CheckboxListTile(value: consent, onChanged: busy ? null : (v) => setState(() => consent = v == true),
              title: const Text('Saya sudah memeriksa gambar ini. Tidak ada pasien, resep, alamat, telepon, identitas atau data rahasia. Saya setuju mengirim ke Google.')),
          ],
          FilledButton(onPressed: busy || (!bebasPenahan && !consent) ? null : () => kirim(), child: const Text('Kirim ke Gemini')),
        ],
        if (ditahan != null) ...[
          const Text('Foto ditahan: ada tanda data rahasia (label PIN atau deretan digit). '
              'Periksa dulu; bila yakin tidak ada data rahasia, lanjutkan dengan risiko Anda.'),
          FilledButton.tonal(
            key: const ValueKey('tetap-pakai-foto'),
            onPressed: busy ? null : () {
              final foto = ditahan;
              setState(() { ditahan = null; });
              if (foto != null) kirim(foto);
            },
            child: const Text('Tetap pakai foto ini'),
          ),
        ],
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Kembali ke input manual')),
      ],
      if (busy) const LinearProgressIndicator(),
      if (message.isNotEmpty) Text(message),
    ]),
  );
}
