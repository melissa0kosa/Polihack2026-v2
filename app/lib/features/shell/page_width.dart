import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// How wide a page's content may grow on wide windows (#366).
enum PageKind {
  /// Dashboards, grids and calendars: they use the window's width.
  wide(1440),

  /// Forms and settings: room for two columns, not more.
  form(1100),

  /// Running text (notes, quiz questions, chat): a readable line length.
  reading(760);

  const PageKind(this.maxContentWidth);

  /// The widest the content gets, without the side padding.
  final double maxContentWidth;
}

/// The space between the window's edge and a page's content: more on wider
/// windows, so wide pages don't touch the edges.
double pageSidePadding(double windowWidth) {
  if (windowWidth < 600) return 16;
  if (windowWidth < 1200) return 24;
  return 40;
}

/// How many columns of tiles at least [minTileWidth] wide (with [gap]
/// between them) fit in [width]: from 1 to [max].
int gridColumns(
  double width, {
  required double minTileWidth,
  double gap = 16,
  int max = 6,
}) {
  final fit = ((width + gap) / (minTileWidth + gap)).floor();
  return math.max(1, math.min(max, fit));
}

/// A page's content, centred, as wide as its [kind] allows, with side
/// padding that grows with the window. Use it instead of a fixed max width,
/// so every page grows the same way.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.kind, required this.child});

  final PageKind kind;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final side = pageSidePadding(MediaQuery.sizeOf(context).width);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: kind.maxContentWidth + 2 * side),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: side),
          child: child,
        ),
      ),
    );
  }
}

/// A settings-style page's groups: one readable column on normal windows, two
/// side by side when the page has room for both (#366). Put it inside a
/// [PageFrame] of kind [PageKind.form].
class FormColumns extends StatelessWidget {
  const FormColumns({super.key, required this.left, required this.right});

  /// The first column; on narrow windows it comes first.
  final List<Widget> left;

  /// The second column; on narrow windows it follows [left].
  final List<Widget> right;

  /// The content width from which the groups go side by side: a window of
  /// about 1090 px, so smaller windows keep the single column.
  static const twoColumnsFrom = 1040.0;

  /// The space between the two columns.
  static const gap = 24.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      Widget column(List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
      if (c.maxWidth >= twoColumnsFrom) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: column(left)),
            const SizedBox(width: gap),
            Expanded(child: column(right)),
          ],
        );
      }
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: PageKind.reading.maxContentWidth,
          ),
          child: column([...left, ...right]),
        ),
      );
    },
  );
}
