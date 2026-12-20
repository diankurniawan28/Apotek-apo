import 'package:material_ui/material_ui.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/pembelian_repository.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../services/gemini_foto_service.dart';
import 'foto.dart';

Future<AksesLaporan?> verifyDraft(BuildContext context, PenggunaRepository users, Fields values) async {
  final pharmacists = (await users.listPengguna(hanyaAktif: true))
      .where((u) => u.peran.isApoteker && u.hasValidSipaOn(DateTime.now())).toList();
  if (pharmacists.isEmpty) throw const DomainValidationException('Perlu apoteker aktif dengan SIPA dan PIN.');
  if (!context.mounted) return null;
  final confirmed = <String>{};
  String? user;
  String pin = '';
  final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
    builder: (ctx, update) => AlertDialog(
      title: const Text(draftLabel),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Cocokkan tiap nilai dengan dokumen asli. Kembali untuk mengoreksi.'),
        for (final entry in values.entries) CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: confirmed.contains(entry.key),
          title: Text('${entry.key}: ${entry.value.isEmpty ? "kosong" : entry.value}'),
          onChanged: (v) => update(() { if (v == true) { confirmed.add(entry.key); } else { confirmed.remove(entry.key); } }),
        ),
        DropdownButtonFormField<String>(isExpanded: true, hint: const Text('Apoteker'),
          items: [for (final u in pharmacists) DropdownMenuItem(value: u.id, child: Text(u.nama))],
          onChanged: (v) => update(() => user = v)),
        TextField(obscureText: true, keyboardType: TextInputType.number, maxLength: 6,
          decoration: const InputDecoration(labelText: 'PIN apoteker'), onChanged: (v) => update(() => pin = v)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Koreksi')),
        FilledButton(onPressed: user != null && pin.length == 6 && confirmed.length == values.length
          ? () => Navigator.pop(ctx, true) : null, child: const Text('Verifikasi PIN'))],
    ),
  ));
  if (ok != true) return null;
  return users.verifikasiAksesLaporan(penggunaId: user!, pin: pin);
}

Future<bool> postInvoice(BuildContext context, PembelianRepository purchases,
    PenggunaRepository users, String id, {AksesLaporan? access}) async {
  if (access == null) {
    final values = await purchases.photoConfirmation(id);
    if (!context.mounted) return false;
    if (values != null) {
      access = await verifyDraft(context, users, values);
      if (access == null || !context.mounted) return false;
    }
  }
  await purchases.postingPembelian(id, photoAccess: access);
  return true;
}
