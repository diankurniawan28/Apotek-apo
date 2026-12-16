import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

class KasirActionBar extends StatelessWidget {
  const KasirActionBar({
    super.key,
    required this.caption,
    required this.amount,
    required this.action,
    required this.actionKey,
    required this.onPressed,
    this.detail,
    this.isSaving = false,
  });

  final String caption;
  final String? amount;
  final String action;
  final Key actionKey;
  final VoidCallback? onPressed;
  final String? detail;
  final bool isSaving;

  @override
  Widget build(BuildContext context) {
    final teks = Theme.of(context).textTheme;
    return Material(
      color: AppTheme.surfaceWhite,
      child: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        caption,
                        style: teks.labelMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (amount != null)
                        Text(
                          amount!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: teks.titleLarge?.copyWith(
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      if (detail != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            detail!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: teks.labelLarge?.copyWith(
                              color: AppTheme.submitTeal,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  key: actionKey,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(88, 52),
                    backgroundColor: AppTheme.submitTeal,
                  ),
                  onPressed: isSaving ? null : onPressed,
                  child: isSaving
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(action),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
