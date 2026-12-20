import 'package:material_ui/material_ui.dart';

import '../../../domain/models/resep.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';

Future<bool> konfirmasiIdentitas(BuildContext context, Resep resep, int jumlah) async {
  final form = GlobalKey<FormState>();
  var cocok = jumlah <= 1;
  final hasil = await Navigator.of(context, rootNavigator: true).push<bool>(
    PageRouteBuilder<bool>(
      opaque: true,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, animation, secondaryAnimation) => Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(
          child: StatefulBuilder(
            builder: (context, ubah) => AlertDialog(
              scrollable: true,
              title: Text(cocok ? 'Cocokkan identitas resep' : '$jumlah resep senama'),
              content: cocok
                  ? Text(
                      'Nomor penerimaan: ${resep.nomorResep}\n'
                      'Tanggal resep: ${formatTanggalId(resep.tanggalResep)}\n'
                      'Pasien: ${resep.namaPasien}\n'
                      'Dokter: ${resep.namaDokter}\n\n'
                      'Jika identitas berbeda, batalkan dan periksa bersama apoteker.',
                    )
                  : Form(
                      key: form,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Ketik RSP dari penanda penerimaan yang menyertai resep asli. '
                            'Jika penanda tidak ada atau tidak terbaca, pilih Batal '
                            'dan hubungi apoteker.',
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            key: const Key('nomor-sumber'),
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: const InputDecoration(labelText: 'RSP dari penanda penerimaan'),
                            validator: (value) {
                              final nomor = value?.trim() ?? '';
                              if (nomor.isEmpty) return 'Masukkan RSP dari penanda penerimaan';
                              return nomor == resep.nomorResep ? null : 'Nomor tidak cocok';
                            },
                          ),
                        ],
                      ),
                    ),
              actions: [
                TextButton(
                  key: const Key('identitas-batal'),
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Batal'),
                ),
                if (cocok)
                  FilledButton(
                    key: const Key('identitas-sesuai'),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Nomor dan identitas sesuai'),
                  )
                else
                  FilledButton(
                    key: const Key('periksa-rsp'),
                    onPressed: () {
                      if (form.currentState?.validate() == true) {
                        FocusScope.of(context).unfocus();
                        ubah(() => cocok = true);
                      }
                    },
                    child: const Text('Periksa RSP'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return hasil == true;
}
