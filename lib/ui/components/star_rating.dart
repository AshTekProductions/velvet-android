import 'package:material_ui/material_ui.dart';

import '../theme/velvet_colors.dart';
import 'velvet_icon.dart';

/// 1–5 star rating. Interactive when [onChanged] is given. Each star is a
/// 48dp target with an explicit label.
class StarRating extends StatelessWidget {
  const StarRating({
    super.key,
    required this.value,
    this.onChanged,
    this.size = 22,
  });

  final int? value;
  final ValueChanged<int>? onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    final int v = value ?? 0;
    if (onChanged == null) {
      return Semantics(
        label: value == null ? 'Not rated' : 'Rated $v of 5',
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[for (int i = 1; i <= 5; i++) _star(i <= v)],
        ),
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        for (int i = 1; i <= 5; i++)
          Semantics(
            button: true,
            selected: i == v,
            label: '$i star${i == 1 ? '' : 's'}',
            excludeSemantics: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onChanged!(i),
              child: SizedBox(
                width: size + 22,
                height: size + 22,
                child: Center(child: _star(i <= v)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _star(bool filled) => Stack(
    alignment: Alignment.center,
    children: <Widget>[
      if (filled)
        Container(
          width: size * 0.6,
          height: size * 0.6,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: <BoxShadow>[
              BoxShadow(color: Color(0xAAD01E45), blurRadius: 10),
            ],
          ),
        ),
      VelvetIcon(
        VelvetIcons.star,
        size: size,
        color: filled ? VelvetColors.crimsonBright : VelvetColors.border,
      ),
      if (filled)
        ClipPath(
          clipper: _StarClipper(),
          child: Container(
            width: size * 0.72,
            height: size * 0.72,
            color: VelvetColors.crimsonBright,
          ),
        ),
    ],
  );
}

class _StarClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size s) {
    final Path p = Path();
    const List<Offset> pts = <Offset>[
      Offset(0.5, 0.0),
      Offset(0.62, 0.36),
      Offset(1.0, 0.38),
      Offset(0.7, 0.6),
      Offset(0.8, 0.98),
      Offset(0.5, 0.76),
      Offset(0.2, 0.98),
      Offset(0.3, 0.6),
      Offset(0.0, 0.38),
      Offset(0.38, 0.36),
    ];
    p.moveTo(pts.first.dx * s.width, pts.first.dy * s.height);
    for (final Offset o in pts.skip(1)) {
      p.lineTo(o.dx * s.width, o.dy * s.height);
    }
    return p..close();
  }

  @override
  bool shouldReclip(_StarClipper old) => false;
}
