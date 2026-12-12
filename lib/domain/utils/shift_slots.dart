/// Slot shift kerja baku. Dipakai absensi dan jadwal agar laporan
/// "jadwal vs absensi" dapat dicocokkan pada kunci yang sama.
class ShiftSlot {
  const ShiftSlot(this.id, this.label, this.jamMulai, this.jamSelesai);

  final String id;
  final String label;
  final int jamMulai;
  final int jamSelesai;
}

const List<ShiftSlot> kShiftSlots = <ShiftSlot>[
  ShiftSlot('pagi', 'Pagi (08.00-14.00)', 8, 14),
  ShiftSlot('siang', 'Siang (14.00-20.00)', 14, 20),
  ShiftSlot('malam', 'Malam (20.00-08.00)', 20, 8),
];

ShiftSlot? shiftSlotById(String? id) {
  for (final s in kShiftSlots) {
    if (s.id == id) return s;
  }
  return null;
}

String shiftSlotLabel(String? id) => shiftSlotById(id)?.label ?? (id ?? '-');

/// Slot yang paling mungkin untuk waktu sekarang.
String shiftSlotSaatIni(DateTime now) {
  final jam = now.hour;
  if (jam >= 8 && jam < 14) return 'pagi';
  if (jam >= 14 && jam < 20) return 'siang';
  return 'malam';
}
