import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/resep_repository.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/resep.dart';

Future<bool> konfirmasiPenanda(
  BuildContext context, ResepRepository repo, ResepDetail detail, List<Pengguna> users, {
  String? konflik,
}) async {
  final resep = detail.resep;
  final apotekers = users.where((u) => u.peran.isApoteker).toList();
  String? id = apotekers.firstOrNull?.id;
  var nomor = '';
  var pin = '';
  var alasan = '';
  var busy = false;
  String? error;
  return await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(fullscreenDialog: true, builder: (context) =>
      StatefulBuilder(builder: (context, update) {
        Future<void> simpan() async {
          if (busy || id == null) return;
          if (nomor.trim().isEmpty || pin.isEmpty) {
            update(() => error = 'Isi RSP dan PIN apoteker.');
            return;
          }
          update(() => busy = true);
          try {
            await repo.konfirmasiRsp(
              versiDiperiksa: detail.versiDiperiksa,
              konfirmasiKonflik: konflik, alasanKonflik: alasan,
              resepId: resep.id, nomorPenanda: nomor, apotekerId: id!, pin: pin,
            );
            if (context.mounted) Navigator.pop(context, true);
          } catch (e) {
            if (!context.mounted) return;
            update(() {
              busy = false;
              error = e is DomainValidationException ? e.message : 'Bukti gagal disimpan.';
            });
          }
        }

        return PopScope(
          canPop: !busy,
          child: Scaffold(
            appBar: AppBar(title: const Text('Konfirmasi RSP')),
            body: ListView(padding: const EdgeInsets.all(16), children: [
              Text('${resep.namaPasien} • ${resep.tanggalResep} • ${resep.namaDokter}'),
              for (final baris in detail.items)
                Text('${baris.namaObat} • ${baris.item.qtyInput} ${baris.namaSatuan}'),
              const Text('Cocokkan resep asli dan isinya dengan penanda penerimaan. '
                  'Jika penanda hilang, tidak terbaca atau meragukan, batalkan.'),
              if (konflik != null) ...[
                const Text('Bandingkan kedua perangkat dengan resep asli. Hanya pilih isi lokal '
                    'bila seluruh isinya sesuai. Setelah itu konfirmasi RSP dan skrining ulang.'),
                TextField(key: const Key('alasan-konflik'), enabled: !busy,
                  decoration: const InputDecoration(labelText: 'Alasan memilih isi lokal'),
                  onChanged: (v) => alasan = v),
              ],
              if (apotekers.isEmpty) const Text('Perlu apoteker aktif untuk konfirmasi.'),
              DropdownButtonFormField<String>(
                initialValue: id, isExpanded: true,
                decoration: const InputDecoration(labelText: 'Apoteker'),
                items: [for (final u in apotekers)
                  DropdownMenuItem(value: u.id, child: Text(u.nama))],
                onChanged: busy ? null : (value) => update(() => id = value),
              ),
              TextField(key: const Key('rsp-penanda'), enabled: !busy,
                decoration: const InputDecoration(labelText: 'RSP dari penanda fisik'),
                autocorrect: false, onChanged: (v) => nomor = v),
              TextField(key: const Key('rsp-pin'), enabled: !busy,
                decoration: const InputDecoration(labelText: 'PIN apoteker'),
                obscureText: true, keyboardType: TextInputType.number,
                onChanged: (v) => pin = v),
              if (error != null) Text(error!),
              FilledButton(key: const Key('rsp-konfirmasi'),
                onPressed: busy || id == null ? null : simpan,
                child: Text(konflik == null ? 'Penanda cocok, simpan bukti' : 'Pilih isi lokal dan tutup konflik')),
              TextButton(onPressed: busy ? null : () => Navigator.pop(context, false),
                child: const Text('Batal')),
            ]),
          ),
        );
      })),
  ) ?? false;
}
