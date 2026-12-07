import '../enums/farmasi_enums.dart';
import '../models/batch_obat.dart';
import '../models/domain_exceptions.dart';
import 'tanggal_ed_parser.dart';

class FefoAllocationItem {
  const FefoAllocationItem({
    required this.batchSummary,
    required this.qtyDasarDiambil,
    required this.saldoSesudah,
  });

  final BatchStokSummary batchSummary;
  final int qtyDasarDiambil;
  final int saldoSesudah;
}

class FefoAllocationPreview {
  const FefoAllocationPreview({
    required this.qtyDimintaDasar,
    required this.totalTersediaLayakJual,
    required this.items,
    required this.blockedExpiredBatches,
    this.blockedConflictBatches = const <BatchStokSummary>[],
    required this.kekurangan,
  });

  final int qtyDimintaDasar;
  final int totalTersediaLayakJual;
  final List<FefoAllocationItem> items;
  final List<BatchStokSummary> blockedExpiredBatches;
  final List<BatchStokSummary> blockedConflictBatches;
  final int kekurangan;

  bool get cukup => kekurangan == 0 && items.isNotEmpty;
}

int compareBatchFefo(BatchObat a, BatchObat b) {
  final edCmp = a.tanggalEd.compareTo(b.tanggalEd);
  if (edCmp != 0) return edCmp;
  final masukCmp = a.tanggalMasuk.compareTo(b.tanggalMasuk);
  if (masukCmp != 0) return masukCmp;
  final batchCmp = a.nomorBatch.compareTo(b.nomorBatch);
  if (batchCmp != 0) return batchCmp;
  return a.id.compareTo(b.id);
}

FefoAllocationPreview previewFefoAllocation({
  required List<BatchStokSummary> batches,
  required int qtyDasarDiminta,
  required DateTime hariIni,
}) {
  if (qtyDasarDiminta <= 0) {
    throw const DomainValidationException('Jumlah keluar harus lebih dari 0.');
  }

  final eligible = <BatchStokSummary>[];
  final blockedExpired = <BatchStokSummary>[];
  final blockedConflict = <BatchStokSummary>[];
  var totalLayak = 0;

  for (final item in batches) {
    if (item.ditahanRekonsiliasi) {
      if (item.batch.statusBatch == StatusBatch.aktif && item.saldoAktif > 0) {
        blockedConflict.add(item);
      }
      continue;
    }
    if (item.batch.statusBatch != StatusBatch.aktif || item.saldoAktif <= 0) {
      continue;
    }
    final sisaHari = hitungSisaHariEd(item.batch.tanggalEd, hariIni);
    if (sisaHari <= 0) {
      blockedExpired.add(item);
      continue;
    }
    eligible.add(item);
    totalLayak += item.saldoAktif;
  }

  eligible.sort((a, b) => compareBatchFefo(a.batch, b.batch));
  blockedExpired.sort((a, b) => compareBatchFefo(a.batch, b.batch));
  blockedConflict.sort((a, b) => compareBatchFefo(a.batch, b.batch));

  var remaining = qtyDasarDiminta;
  final allocations = <FefoAllocationItem>[];

  for (final item in eligible) {
    if (remaining == 0) break;
    final take = item.saldoAktif >= remaining ? remaining : item.saldoAktif;
    allocations.add(
      FefoAllocationItem(
        batchSummary: item,
        qtyDasarDiambil: take,
        saldoSesudah: item.saldoAktif - take,
      ),
    );
    remaining -= take;
  }

  return FefoAllocationPreview(
    qtyDimintaDasar: qtyDasarDiminta,
    totalTersediaLayakJual: totalLayak,
    items: allocations,
    blockedExpiredBatches: blockedExpired,
    blockedConflictBatches: blockedConflict,
    kekurangan: remaining,
  );
}
