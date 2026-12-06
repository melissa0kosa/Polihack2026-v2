import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// A small read-only label ("New", a topic, a score). Soft fill and no
/// border, so it never looks like a button or a selectable chip.
class InfoTag extends StatelessWidget {
  const InfoTag(
    this.text, {
    super.key,
    this.icon,
    this.iconColor,
    this.background,
  });

  final String text;
  final IconData? icon;
  final Color? iconColor;

  /// A soft tint such as [AppPalette.sparkSoft]; defaults to a neutral gray.
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background ?? Color.lerp(p.surface, p.border, 0.55),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: iconColor ?? p.subtle),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              text,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: p.subtle),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
