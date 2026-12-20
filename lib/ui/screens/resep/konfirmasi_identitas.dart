import 'package:material_ui/material_ui.dart';

import '../../../domain/models/resep.dart';

Future<bool> konfirmasiIdentitas(BuildContext context, Resep resep) async {
  final sesuai = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Cocokkan dengan resep asli'),
      content: Text(
        'Nomor resep: ${resep.nomorResep}\n'
        'Pasien: ${resep.namaPasien}\n'
        'Dokter: ${resep.namaDokter}\n\n'
        'Jika nomor atau identitas berbeda, batalkan dan pilih ulang resep.',
      ),
      actions: [
        TextButton(
          key: const Key('identitas-batal'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('identitas-sesuai'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Nomor dan identitas sesuai'),
        ),
      ],
    ),
  );
  return sesuai == true;
}
