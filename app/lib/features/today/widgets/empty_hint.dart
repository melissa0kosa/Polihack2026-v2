import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../app/theme_soft.dart';

/// What Today shows instead of a bare "0 min" or "–": a soft amber glow
/// behind an icon, one sentence, and one thing to do about it.
class EmptyHint extends StatelessWidget {
  const EmptyHint({
    super.key,
    required this.icon,
    required this.message,
    required this.action,
    required this.onPressed,
  });

  final IconData icon;
  final String message;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final glow = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: p.sparkSoft,
        boxShadow: [
          BoxShadow(color: p.sparkSoft, blurRadius: 16, spreadRadius: 4),
        ],
      ),
      child: Icon(icon, size: 20, color: p.spark),
    );
    final button = OutlinedButton(onPressed: onPressed, child: Text(action));
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Soft.hairline(p.border)),
        boxShadow: Soft.shadows(context),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final text = Text(message, style: theme.textTheme.bodyMedium);
          // Narrow: the button goes under the sentence instead of squeezing it.
          if (c.maxWidth < 420) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    glow,
                    const SizedBox(width: 14),
                    Expanded(child: text),
                  ],
                ),
                const SizedBox(height: 10),
                button,
              ],
            );
          }
          return Row(
            children: [
              glow,
              const SizedBox(width: 14),
              Expanded(child: text),
              const SizedBox(width: 12),
              button,
            ],
          );
        },
      ),
    );
  }
}
