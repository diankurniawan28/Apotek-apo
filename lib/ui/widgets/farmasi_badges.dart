import 'package:material_ui/material_ui.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../theme/app_theme.dart';

Color colorForGolongan(GolonganObat golongan) {
  switch (golongan) {
    case GolonganObat.bebas:
      return const Color(0xFF1B7F3A);
    case GolonganObat.bebasTerbatas:
      return const Color(0xFF155EEF);
    case GolonganObat.keras:
      return const Color(0xFFC62828);
    case GolonganObat.psikotropika:
      return const Color(0xFF6A1B9A);
    case GolonganObat.narkotika:
      return const Color(0xFF8E0000);
    case GolonganObat.jamu:
    case GolonganObat.oht:
    case GolonganObat.fitofarmaka:
      return const Color(0xFF2E7D32);
    case GolonganObat.suplemenKesehatan:
      return const Color(0xFF0E7490);
    case GolonganObat.alkesBmhp:
    case GolonganObat.kosmetikPkrt:
    case GolonganObat.lainnya:
      return const Color(0xFF475569);
  }
}

Color colorForStatusEd(StatusEdBatch status) {
  switch (status) {
    case StatusEdBatch.edBlokirJual:
      return const Color(0xFF4A0404);
    case StatusEdBatch.kritis:
      return const Color(0xFFC62828);
    case StatusEdBatch.waspada:
      return const Color(0xFFB45309);
    case StatusEdBatch.praReturPbf:
      return const Color(0xFF1D4ED8);
    case StatusEdBatch.aman:
      return const Color(0xFF1B7F3A);
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.text,
    required this.color,
    this.filled = false,
  });

  final String text;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: filled ? color : color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: filled ? color : color.withValues(alpha: 0.4),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: filled ? Colors.white : color,
        ),
      ),
    );
  }
}

class GolonganBadge extends StatelessWidget {
  const GolonganBadge({
    super.key,
    required this.golongan,
  });

  final GolonganObat golongan;

  @override
  Widget build(BuildContext context) {
    return StatusPill(
      text: golongan.shortLabel,
      color: colorForGolongan(golongan),
    );
  }
}

class StatusEdBadge extends StatelessWidget {
  const StatusEdBadge({
    super.key,
    required this.status,
    this.sisaHari,
  });

  final StatusEdBatch status;
  final int? sisaHari;

  @override
  Widget build(BuildContext context) {
    final suffix = sisaHari == null
        ? ''
        : (sisaHari! < 0
            ? ' (${sisaHari!.abs()} hr lalu)'
            : (sisaHari == 0 ? ' (Hari ini)' : ' ($sisaHari hr)'));
    return StatusPill(
      text: '${status.label}$suffix',
      color: colorForStatusEd(status),
      filled: status == StatusEdBatch.edBlokirJual,
    );
  }
}

class InfoBannerBox extends StatelessWidget {
  const InfoBannerBox({
    super.key,
    required this.text,
    this.isWarning = false,
    this.icon = Icons.info_outline,
  });

  final String text;
  final bool isWarning;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final bg = isWarning ? AppTheme.warningBg : AppTheme.infoBg;
    final fg = isWarning ? AppTheme.warningText : AppTheme.infoText;
    final border = isWarning ? AppTheme.warningBorder : AppTheme.infoBg;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: fg,
                height: 1.35,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Menunda pemanggilan [onDispose] hingga route dialog selesai animasi keluar
/// dan widget benar-benar di-unmount, mencegah use-after-dispose pada
/// TextEditingController milik dialog.
class DialogLifecycleScope extends StatefulWidget {
  const DialogLifecycleScope({
    super.key,
    required this.onDispose,
    required this.child,
  });

  final VoidCallback onDispose;
  final Widget child;

  @override
  State<DialogLifecycleScope> createState() => _DialogLifecycleScopeState();
}

class _DialogLifecycleScopeState extends State<DialogLifecycleScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
