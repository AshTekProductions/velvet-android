import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/velvet_colors.dart';

/// Velvet's line icons (assets/icons). Decorative by default; give
/// [semanticLabel] when the icon carries meaning on its own.
enum VelvetIcons {
  home,
  archive,
  sliders,
  gear,
  bluetooth,
  thumbUp,
  thumbDown,
  shuffle,
  play,
  trash,
  info,
  shield,
  hourglass,
  pulse,
  back,
  chevron,
  heart,
  more,
  battery,
  lock,
  star,
  check,
  plus,
  minus,
  close,
  profile,
  eye,
  eyeOff,
  moon,
  rose,
  flame,
  key,
  crown,
  raven,
  candle,
  device,
  warning,
  download,
  upload,
  copy,
  edit,
  globe,
  refresh,
  pause,
  next,
  previous,
  repeat,
  repeatOne,
  queue,
  volume,
  silent,
  search,
  folder,
  music,
  playlist,
  album,
  sort,
  equaliser,
  wave,
  voice;

  String get asset {
    final String snake = name.replaceAllMapped(
      RegExp('[A-Z]'),
      (Match m) => '_${m[0]!.toLowerCase()}',
    );
    return 'assets/icons/$snake.svg';
  }
}

class VelvetIcon extends StatelessWidget {
  const VelvetIcon(
    this.icon, {
    super.key,
    this.size = 22,
    this.color = VelvetColors.silver,
    this.semanticLabel,
  });

  final VelvetIcons icon;
  final double size;
  final Color color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    icon.asset,
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    semanticsLabel: semanticLabel,
    excludeFromSemantics: semanticLabel == null,
  );
}
