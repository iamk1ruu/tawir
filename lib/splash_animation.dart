import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Opening splash: spark -> radial shockwave reveal -> node glow -> settle.
/// Plays once (3.4 s) and calls [onFinished] when done.
class SplashAnimation extends StatefulWidget {
  const SplashAnimation({
    super.key,
    this.onFinished,
    this.backgroundColor = const Color(0xFF0A1B15),
    this.logoWidthFactor = 0.7,
    this.maxLogoWidth = 720,
    this.width,
    this.height,
  });

  final VoidCallback? onFinished;
  final Color backgroundColor;

  /// Logo width as a fraction of the available width.
  final double logoWidthFactor;
  final double maxLogoWidth;
  final double? width;
  final double? height;

  @override
  State<SplashAnimation> createState() => _SplashAnimationState();
}

class _SplashAnimationState extends State<SplashAnimation>
    with SingleTickerProviderStateMixin {
  static const String _logoAsset = 'assets/splash/logo.png';
  static const String _haloAsset = 'assets/splash/halo.png';
  static const double _seconds = 3.4;
  static const double _aspect = 256 / 190;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _precacheAndPlay();
  }

  Future<void> _precacheAndPlay() async {
    // Load both images first so the animation never starts with missing frames.
    await Future.wait([
      precacheImage(const AssetImage(_logoAsset), context),
      precacheImage(const AssetImage(_haloAsset), context),
    ]);
    if (!mounted) return;
    await _controller.forward();
    if (mounted) widget.onFinished?.call();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static double _seg(double t, double a, double b) =>
      ((t - a) / (b - a)).clamp(0.0, 1.0).toDouble();
  static double _easeOut(double x) => 1 - math.pow(1 - x, 3).toDouble();
  static double _easeInOut(double x) => x * x * (3 - 2 * x);

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: widget.backgroundColor,
      child: LayoutBuilder(
        builder: (context, c) {
          final double w;
          final double h;
          if (widget.width != null) {
            w = widget.width!;
            h = widget.height ?? (w / _aspect);
          } else {
            var calculatedW =
                math.min(c.maxWidth * widget.logoWidthFactor, widget.maxLogoWidth);
            if (c.maxHeight.isFinite) {
              calculatedW = math.min(calculatedW, c.maxHeight * 0.7 * _aspect);
            }
            w = calculatedW;
            h = w / _aspect;
          }
          return Center(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) =>
                  _frame(w, h, _controller.value * _seconds),
            ),
          );
        },
      ),
    );
  }

  Widget _frame(double w, double h, double t) {
    final k = w / 256; // design pixels -> logical pixels

    Widget img(String asset) => Image.asset(
          asset,
          width: w,
          height: h,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.high,
        );
    final logo = img(_logoAsset);

    ui.ImageFilter blur(double sigma) {
      final s = math.max(sigma, 0.5);
      return ui.ImageFilter.blur(sigmaX: s, sigmaY: s);
    }

    // --- shockwave radius, in units of the logo height ---
    final u = _seg(t, 0.25, 1.75);
    final r = 0.98 * _easeOut(u);
    const soft = 0.11;
    const gr = 1.2; // gradient radius (fraction of the shortest side)
    double s(double v) => (v / gr).clamp(0.0, 1.0).toDouble();

    final reveal = RadialGradient(
      radius: gr,
      colors: const [Colors.white, Colors.white, Color(0x00FFFFFF)],
      stops: [0.0, s(r - soft), s(r)],
    );
    final ring = RadialGradient(
      radius: gr,
      colors: const [Color(0x00FFFFFF), Colors.white, Color(0x00FFFFFF)],
      stops: [s(r - 0.10), s(r), s(r + 0.06)],
    );
    final ringStrength = (1 - math.pow(u, 4)).toDouble();

    // --- spark at the connection point ---
    final sparkOpacity = _seg(t, 0, 0.15) * (1 - _seg(t, 0.5, 0.9));
    final sparkSize = (8 + 40 * _seg(t, 0, 0.5)) * k * 4;

    // --- node glow ---
    final pulse = math.sin(math.pi * _seg(t, 1.5, 2.6));
    final haloOpacity =
        (0.4 * _easeInOut(_seg(t, 1.5, 2.0)) + 0.6 * pulse).clamp(0.0, 1.0);

    final scale = 0.90 + 0.10 * _easeOut(_seg(t, 0, 2.2));

    return Transform.scale(
      scale: scale,
      child: SizedBox(
        width: w,
        height: h,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (sparkOpacity > 0)
              Opacity(
                opacity: sparkOpacity,
                child: Container(
                  width: sparkSize,
                  height: sparkSize,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        Color(0xFFC8FFE1),
                        Color(0x66C8FFE1),
                        Color(0x00C8FFE1),
                      ],
                      stops: [0.0, 0.35, 1.0],
                    ),
                  ),
                ),
              ),
            if (u > 0) ...[
              // the logo, revealed from the center outward
              ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => reveal.createShader(rect),
                child: logo,
              ),
              // white-hot strokes right at the wave front
              Opacity(
                opacity: 0.9 * ringStrength,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => ring.createShader(rect),
                  child: ColorFiltered(
                    colorFilter:
                        const ColorFilter.mode(Colors.white, BlendMode.srcATop),
                    child: logo,
                  ),
                ),
              ),
              // soft glow at the wave front
              Opacity(
                opacity: ringStrength,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => ring.createShader(rect),
                  child: ImageFiltered(imageFilter: blur(3.3 * k), child: logo),
                ),
              ),
            ],
            // bloom pulse over the finished logo
            if (pulse > 0.01) ...[
              Opacity(
                opacity: 0.8 * pulse,
                child: ImageFiltered(imageFilter: blur(3.3 * k), child: logo),
              ),
              Opacity(
                opacity: 0.5 * pulse,
                child: ImageFiltered(imageFilter: blur(8.7 * k), child: logo),
              ),
            ],
            // green node glow, stays softly lit at the end
            if (t > 1.5)
              Opacity(opacity: haloOpacity, child: img(_haloAsset)),
          ],
        ),
      ),
    );
  }
}
