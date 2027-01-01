import 'package:flutter/material.dart';

/// A square button on top of the map, big enough for gloves.
class MapButton extends StatelessWidget {
  const MapButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  static const size = 52.0;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: MapSurface(
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
                width: size, height: size, child: Icon(icon, size: 24)),
          ),
        ),
      );
}

/// What buttons and messages on the map lie on.
class MapSurface extends StatelessWidget {
  const MapSurface({super.key, this.radius = 16, required this.child});
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: cs.outline),
      ),
      child: child,
    );
  }
}
