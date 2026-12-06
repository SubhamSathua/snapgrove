import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Material 3 Expressive spring physics tokens and [Curve] adapters.
abstract final class AppSprings {
  static const SpringDescription spatialFast = SpringDescription(
    mass: 1.0,
    stiffness: 800.0,
    damping: 28.0,
  );

  static const SpringDescription spatialDefault = SpringDescription(
    mass: 1.0,
    stiffness: 380.0,
    damping: 24.0,
  );

  static const SpringDescription spatialSlow = SpringDescription(
    mass: 1.0,
    stiffness: 200.0,
    damping: 20.0,
  );

  static const SpringDescription effectsDefault = SpringDescription(
    mass: 1.0,
    stiffness: 1600.0,
    damping: 80.0,
  );

  static final Curve spatialFastCurve = SpringCurve(spatialFast);
  static final Curve spatialDefaultCurve = SpringCurve(spatialDefault);
  static final Curve spatialSlowCurve = SpringCurve(spatialSlow);
  static final Curve effectsCurve = SpringCurve(effectsDefault);

  /// Standard M3-Expressive spring scale + fade dialog transition.
  static Widget dialogTransitionBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final scaleVal = spatialDefaultCurve.transform(animation.value);
    final opacityVal = effectsCurve.transform(animation.value).clamp(0.0, 1.0);
    return Transform.scale(
      scale: 0.90 + (0.10 * scaleVal),
      child: Opacity(
        opacity: opacityVal,
        child: child,
      ),
    );
  }
}

/// Adapts a Flutter [SpringDescription] into a [Curve] for use in implicit
/// animations, `CurvedAnimation`, and `TweenAnimationBuilder`.
class SpringCurve extends Curve {
  final SpringDescription spring;
  late final SpringSimulation _sim;

  SpringCurve(this.spring) {
    _sim = SpringSimulation(spring, 0.0, 1.0, 0.0);
  }

  @override
  double transformInternal(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    // Map normalized [0, 1] progress across a 0.55s spring settling window.
    return _sim.x(t * 0.55);
  }
}
