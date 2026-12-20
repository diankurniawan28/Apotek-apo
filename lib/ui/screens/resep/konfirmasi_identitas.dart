import 'package:material_ui/material_ui.dart';

import '../../../domain/models/resep.dart';

Future<bool> konfirmasiIdentitas(BuildContext context, Resep resep, int jumlah) async {
  final form = GlobalKey<FormState>();
  final sesuai = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Cocokkan dengan resep asli'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
        'Nomor resep: ${resep.nomorResep}\n'
        'Pasien: ${resep.namaPasien}\n'
        'Dokter: ${resep.namaDokter}\n\n'
        'Jika nomor atau identitas berbeda, batalkan dan pilih ulang resep.',
          ),
          if (jumlah > 1) ...[
            const SizedBox(height: 12),
            Text('$jumlah resep senama. Masukkan nomor dari resep asli.'),
            Form(
              key: form,
              child: TextFormField(
                key: const Key('nomor-sumber'),
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: 'Nomor dari resep asli'),
                validator: (value) {
                  final nomor = value?.trim() ?? '';
                  if (nomor.isEmpty) return 'Masukkan nomor dari resep asli';
                  return nomor == resep.nomorResep ? null : 'Nomor tidak cocok';
                },
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('identitas-batal'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('identitas-sesuai'),
          onPressed: () {
            if (jumlah > 1 && form.currentState?.validate() != true) return;
            Navigator.pop(context, true);
          },
          child: const Text('Nomor dan identitas sesuai'),
        ),
      ],
    ),
  );
  return sesuai == true;
}
