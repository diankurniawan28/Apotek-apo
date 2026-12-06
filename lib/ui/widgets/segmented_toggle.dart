import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

class SegmentedToggle extends StatelessWidget {
  const SegmentedToggle({
    super.key,
    required this.label,
    required this.leftLabel,
    required this.rightLabel,
    required this.isLeftSelected,
    required this.onChanged,
    this.locked = false,
    this.helperText,
  });

  final String label;
  final String leftLabel;
  final String rightLabel;
  final bool isLeftSelected;
  final ValueChanged<bool> onChanged;
  final bool locked;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            if (locked)
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.lock, size: 15, color: AppTheme.textSecondary),
                  SizedBox(width: 4),
                  Text(
                    'Terkunci aturan NPP',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: locked ? AppTheme.borderSubtle : AppTheme.brandBlue,
              width: 1.4,
            ),
            color: Colors.white,
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _SegmentButton(
                  label: leftLabel,
                  selected: isLeftSelected,
                  locked: locked,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(8),
                    bottomLeft: Radius.circular(8),
                  ),
                  onTap: locked ? null : () => onChanged(true),
                ),
              ),
              Expanded(
                child: _SegmentButton(
                  label: rightLabel,
                  selected: !isLeftSelected,
                  locked: locked,
                  borderRadius: const BorderRadius.only(
                    topRight: Radius.circular(8),
                    bottomRight: Radius.circular(8),
                  ),
                  onTap: locked ? null : () => onChanged(false),
                ),
              ),
            ],
          ),
        ),
        if (helperText != null) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            helperText!,
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.locked,
    required this.borderRadius,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool locked;
  final BorderRadius borderRadius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bgColor = selected
        ? (locked ? AppTheme.textSecondary : AppTheme.brandBlue)
        : Colors.white;
    final fgColor = selected ? Colors.white : AppTheme.brandBlue;

    return Material(
      color: bgColor,
      borderRadius: borderRadius,
      child: InkWell(
        onTap: onTap,
        borderRadius: borderRadius,
        child: Container(
          height: 46,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: locked && !selected ? AppTheme.textSecondary : fgColor,
            ),
          ),
        ),
      ),
    );
  }
}
