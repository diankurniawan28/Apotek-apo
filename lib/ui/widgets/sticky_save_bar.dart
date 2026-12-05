import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

class StickySaveBar extends StatelessWidget {
  const StickySaveBar({
    super.key,
    required this.label,
    required this.onPressed,
    this.isSaving = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isSaving;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final active = enabled && !isSaving && onPressed != null;
    return Material(
      color: active ? AppTheme.submitTeal : AppTheme.submitTealDisabled,
      child: SafeArea(
        top: false,
        child: InkWell(
          onTap: active ? onPressed : null,
          child: SizedBox(
            height: 56,
            width: double.infinity,
            child: Center(
              child: isSaving
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
