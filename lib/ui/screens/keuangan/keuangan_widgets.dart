import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

const keuanganPadding = EdgeInsets.fromLTRB(16, 12, 16, 24);

class PanelKeuangan extends StatelessWidget {
  const PanelKeuangan({super.key, this.judul, required this.children});

  final String? judul;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (judul != null) ...[
                Text(judul!, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
              ],
              ...children,
            ],
          ),
        ),
      );
}

class BarisNilaiKeuangan extends StatelessWidget {
  const BarisNilaiKeuangan({
    super.key,
    required this.label,
    required this.nilai,
    this.utama = false,
    this.onTap,
  });

  final String label;
  final String nilai;
  final bool utama;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: onTap == null ? 0 : 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stacked = constraints.maxWidth < 300 ||
                  MediaQuery.textScalerOf(context).scale(14) > 18;
              final caption = Text(label, style: utama ? theme.titleSmall : null);
              final amount = Text(
                nilai,
                textAlign: stacked ? TextAlign.start : TextAlign.end,
                style: (utama ? theme.titleMedium : theme.bodyMedium)?.copyWith(
                  color: utama ? AppTheme.brandBlueDark : AppTheme.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              );
              final chevron = onTap == null
                  ? null
                  : const Icon(Icons.chevron_right, color: AppTheme.brandBlue);
              final content = stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [caption, amount],
                    )
                  : Row(
                      children: [
                        Expanded(child: caption),
                        const SizedBox(width: 12),
                        Flexible(child: amount),
                      ],
                    );
              return chevron == null
                  ? content
                  : Row(children: [Expanded(child: content), chevron]);
            },
          ),
        ),
      ),
    );
  }
}

class PasanganKolomKeuangan extends StatelessWidget {
  const PasanganKolomKeuangan({super.key, required this.kiri, required this.kanan});

  final Widget kiri;
  final Widget kanan;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 440 ||
              MediaQuery.textScalerOf(context).scale(14) > 18) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [kiri, const SizedBox(height: 8), kanan],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: kiri),
              const SizedBox(width: 8),
              Expanded(child: kanan),
            ],
          );
        },
      );
}

class StatusKeuangan extends StatelessWidget {
  const StatusKeuangan({
    super.key,
    required this.pesan,
    this.galat = false,
    this.onRetry,
  });

  final String pesan;
  final bool galat;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => PanelKeuangan(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Icon(
              galat ? Icons.error_outline : Icons.info_outline,
              color: galat ? AppTheme.dangerRed : AppTheme.brandBlueDark,
            ),
          ),
          const SizedBox(height: 8),
          Text(pesan),
          if (onRetry != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: onRetry,
                child: const Text('Coba lagi'),
              ),
            ),
          ],
        ],
      );
}
