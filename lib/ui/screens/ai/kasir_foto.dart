import 'package:material_ui/material_ui.dart';

import '../../../domain/utils/kasir_foto.dart';
import '../../../domain/utils/rupiah.dart';

class PilihKemasanPage extends StatefulWidget {
  const PilihKemasanPage(this.pilihan, {super.key});
  final List<PilihanFoto> pilihan;

  @override
  State<PilihKemasanPage> createState() => _PilihKemasanState();
}

class _PilihKemasanState extends State<PilihKemasanPage> {
  PilihanFoto? dipilih;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cocokkan kemasan')),
    body: ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: widget.pilihan.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Periksa kemasan asli. Pilih satu produk dan satuan dari katalog apotek.'),
          );
        }
        final pilihan = widget.pilihan[index - 1];
        final o = pilihan.produk.obat;
        final s = pilihan.satuan;
        final aktif = pilihan == dipilih;
        final identitas = [
          o.kekuatan, o.bentukSediaan, o.zatAktif, o.pabrikPrinsipal,
          if (o.nieBpom != null) 'NIE ${o.nieBpom}', o.kodeSku,
          o.golonganObat.label, if (o.wajibResep) 'RESEP',
        ].whereType<String>().join(' · ');
        return Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: ValueKey('kemasan-${s.id}'),
            selected: aktif,
            selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
            trailing: Icon(aktif ? Icons.check_circle : Icons.radio_button_unchecked),
            title: Text(o.namaObat),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(identitas),
                Text('Layak jual ${pilihan.produk.totalStokLayakJual} ${o.satuanDasar}'),
                Text('1 ${s.namaSatuan} (isi ${s.faktorKeDasar} ${o.satuanDasar}) · ${formatRupiah(s.hargaJual)}',
                    style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            onTap: () => setState(() => dipilih = pilihan),
          ),
        );
      },
    ),
    bottomNavigationBar: SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Row(children: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        const SizedBox(width: 12),
        Expanded(child: FilledButton(
          onPressed: dipilih == null ? null : () {
            if (ModalRoute.of(context)?.isCurrent == true) {
              Navigator.pop(context, dipilih);
            }
          },
          child: const Text('Tambah'),
        )),
      ]),
    ),
  );
}
