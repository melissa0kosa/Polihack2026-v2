import 'package:material_ui/material_ui.dart';

/// The app's name, slogan and logo. Placeholders until we choose real ones:
/// change them here and every screen follows.
abstract final class Brand {
  static const name = 'Study App';
  static const slogan = 'Your lectures, turned into a plan.';
}

/// A plain placeholder logo: an open book on the accent colour.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(size * 0.22),
      ),
      child: Icon(
        Icons.menu_book_rounded,
        size: size * 0.56,
        color: scheme.onPrimary,
        semanticLabel: '${Brand.name} logo',
      ),
    );
  }
}

/// Logo, name and slogan, stacked and centred.
class BrandBlock extends StatelessWidget {
  const BrandBlock({super.key, this.logoSize = 72});

  final double logoSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandLogo(size: logoSize),
        const SizedBox(height: 20),
        Text(
          Brand.name,
          style: theme.textTheme.displaySmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          Brand.slogan,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
