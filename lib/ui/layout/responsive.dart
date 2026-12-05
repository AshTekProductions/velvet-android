import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Layout decisions shared by every screen. Based on the available size only
/// (MediaQuery.sizeOf), so widgets rebuild on rotation and nothing else.
///
/// - Portrait keeps the approved design exactly.
/// - Landscape is any view wider than it is tall: dedicated two-column
///   layouts, a side navigation rail and scaled ornaments.
/// - Large screens (tablets) cap reading width so text never runs edge to edge.
bool isLandscape(BuildContext context) {
  final Size s = MediaQuery.sizeOf(context);
  return s.width > s.height;
}

/// Widest a column of text or controls gets on large screens.
const double maxReadableWidth = 680;

/// Ornament scale relative to the phone-portrait design (about 390 dp
/// shortest side). Never enlarges beyond the original artwork size.
double ornamentScale(BuildContext context) {
  final Size s = MediaQuery.sizeOf(context);
  final double scale = math.min(s.shortestSide / 390, s.height / 700);
  return scale.clamp(0.62, 1.0);
}

/// Crest width used by [GothicFrame] and the matching title offset in pages.
double crestWidth(BuildContext context) => 200 * ornamentScale(context);

/// Space reserved above a page title so it clears the crest (crest art is 260 x 110).
double titleTopForCrest(BuildContext context) =>
    crestWidth(context) * 110 / 260 - 5;

/// Two blocks of content: stacked in portrait (the approved design), side by
/// side in landscape so the width is used instead of a long scroll.
class ResponsiveColumns extends StatelessWidget {
  const ResponsiveColumns({
    super.key,
    required this.first,
    required this.second,
    this.gap = 20,
  });

  final Widget first;
  final Widget second;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (!isLandscape(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[first, second],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(child: first),
        SizedBox(width: gap),
        Expanded(child: second),
      ],
    );
  }
}
