import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Animated "network" background for the sign-in screen: drifting nodes,
/// links between nearby nodes, and nodes that reach toward the pointer
/// (mouse on desktop, finger on mobile). Static when animations are disabled.
class NetworkBackdrop extends StatefulWidget {
  const NetworkBackdrop({super.key, this.child});
  final Widget? child;

  @override
  State<NetworkBackdrop> createState() => _NetworkBackdropState();
}

class _Node {
  _Node(this.p, this.v, this.r);
  Offset p; // 0..1 normalized
  Offset v; // normalized units / second
  final double r;
}

class _NetworkBackdropState extends State<NetworkBackdrop> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _nodes = <_Node>[];
  final _time = ValueNotifier<double>(0);
  Offset? _pointer; // pixels
  Duration _last = Duration.zero;
  bool _animate = true;

  @override
  void initState() {
    super.initState();
    final rnd = math.Random(7);
    for (var i = 0; i < 46; i++) {
      final a = rnd.nextDouble() * math.pi * 2;
      final speed = 0.006 + rnd.nextDouble() * 0.014;
      _nodes.add(_Node(Offset(rnd.nextDouble(), rnd.nextDouble()), Offset(math.cos(a), math.sin(a)) * speed,
          1.4 + rnd.nextDouble() * 2.2));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (_animate && !_ticker.isActive) _ticker.start();
    if (!_animate && _ticker.isActive) _ticker.stop();
  }

  void _tick(Duration now) {
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    for (final n in _nodes) {
      var p = n.p + n.v * dt;
      var v = n.v;
      if (p.dx < 0 || p.dx > 1) v = Offset(-v.dx, v.dy);
      if (p.dy < 0 || p.dy > 1) v = Offset(v.dx, -v.dy);
      n.v = v;
      n.p = Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0));
    }
    _time.value = now.inMicroseconds / 1e6;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerHover: (e) => _pointer = e.localPosition,
        onPointerMove: (e) => _pointer = e.localPosition,
        onPointerDown: (e) => _pointer = e.localPosition,
        child: MouseRegion(
          onExit: (_) => _pointer = null,
          child: Stack(fit: StackFit.expand, children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                  colors: [Color(0xFF0B2239), Color(0xFF0F2942), Color(0xFF082F49)],
                ),
              ),
            ),
            RepaintBoundary(
              child: CustomPaint(painter: _NetworkPainter(_nodes, _time, () => _pointer)),
            ),
            if (widget.child != null) widget.child!,
          ]),
        ),
      );
}

class _NetworkPainter extends CustomPainter {
  _NetworkPainter(this.nodes, this.time, this.pointer) : super(repaint: time);
  final List<_Node> nodes;
  final ValueNotifier<double> time;
  final Offset? Function() pointer;

  static const _sky = Color(0xFF38BDF8);

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    // Soft moving glows.
    for (final (cx, cy, r, c) in [
      (0.15 + 0.05 * math.sin(t * 0.3), 0.2, 0.45, const Color(0x3338BDF8)),
      (0.85, 0.8 + 0.05 * math.cos(t * 0.25), 0.5, const Color(0x2610B981)),
    ]) {
      final center = Offset(cx * size.width, cy * size.height);
      final radius = r * size.longestSide;
      canvas.drawCircle(center, radius,
          Paint()..shader = RadialGradient(colors: [c, c.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: center, radius: radius)));
    }

    final pts = [for (final n in nodes) Offset(n.p.dx * size.width, n.p.dy * size.height)];
    final link = size.shortestSide * 0.22;
    final line = Paint()..strokeWidth = 1;
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final d = (pts[i] - pts[j]).distance;
        if (d < link) {
          line.color = _sky.withValues(alpha: 0.22 * (1 - d / link));
          canvas.drawLine(pts[i], pts[j], line);
        }
      }
    }
    final ptr = pointer();
    final reach = size.shortestSide * 0.3;
    for (var i = 0; i < pts.length; i++) {
      var glow = 0.0;
      if (ptr != null) {
        final d = (pts[i] - ptr).distance;
        if (d < reach) {
          glow = 1 - d / reach;
          canvas.drawLine(pts[i], ptr, Paint()..color = _sky.withValues(alpha: 0.5 * glow)..strokeWidth = 1.2);
        }
      }
      final pulse = 0.5 + 0.5 * math.sin(t * 1.6 + i);
      canvas.drawCircle(pts[i], nodes[i].r + glow * 2.5,
          Paint()..color = Color.lerp(_sky.withValues(alpha: 0.55 + 0.25 * pulse), Colors.white, glow)!);
    }
    if (ptr != null) canvas.drawCircle(ptr, 3, Paint()..color = Colors.white70);
  }

  @override
  bool shouldRepaint(covariant _NetworkPainter old) => false;
}

/// Logo with an orbiting ring and an entrance animation.
class OrbitingLogo extends StatefulWidget {
  const OrbitingLogo({super.key, required this.child, this.size = 96});
  final Widget child;
  final double size;
  @override
  State<OrbitingLogo> createState() => _OrbitingLogoState();
}

class _OrbitingLogoState extends State<OrbitingLogo> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 6));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!still && !_c.isAnimating) _c.repeat();
    if (still) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.elasticOut,
      builder: (_, v, child) => Transform.scale(scale: 0.4 + 0.6 * v, child: Opacity(opacity: v.clamp(0, 1), child: child)),
      child: SizedBox(
        width: s * 1.6,
        height: s * 1.6,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, child) => CustomPaint(painter: _OrbitPainter(_c.value), child: Center(child: child)),
          child: widget.child,
        ),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.v);
  final double v;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 4;
    canvas.drawCircle(c, r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x4038BDF8));
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), v * 2 * math.pi, math.pi / 2, false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..shader = SweepGradient(
            startAngle: 0,
            endAngle: math.pi / 2,
            colors: const [Color(0x0038BDF8), Color(0xFF38BDF8)],
            transform: GradientRotation(v * 2 * math.pi),
          ).createShader(Rect.fromCircle(center: c, radius: r)));
    for (var i = 0; i < 3; i++) {
      final a = (v + i / 3) * 2 * math.pi * (i.isEven ? 1 : -1);
      final rr = r * (0.82 + 0.1 * i);
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * rr, 3, Paint()..color = const Color(0xFF7DD3FC));
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter old) => old.v != v;
}

/// Types phrases letter by letter, then rotates to the next one.
class TypewriterText extends StatefulWidget {
  const TypewriterText(this.phrases, {super.key, this.style});
  final List<String> phrases;
  final TextStyle? style;
  @override
  State<TypewriterText> createState() => _TypewriterTextState();
}

class _TypewriterTextState extends State<TypewriterText> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((e) {
    final text = _textAt(e);
    if (text != _shown) setState(() => _shown = text);
  });
  String _shown = '';

  String _textAt(Duration e) {
    const perChar = 55, hold = 1800;
    var ms = e.inMilliseconds;
    final cycle = [for (final p in widget.phrases) p.length * perChar * 2 + hold];
    final total = cycle.reduce((a, b) => a + b);
    ms %= total;
    for (var i = 0; i < widget.phrases.length; i++) {
      if (ms < cycle[i]) {
        final p = widget.phrases[i];
        final typing = p.length * perChar;
        if (ms < typing) return p.substring(0, ms ~/ perChar);
        if (ms < typing + hold) return p;
        return p.substring(0, (p.length - (ms - typing - hold) ~/ perChar).clamp(0, p.length));
      }
      ms -= cycle[i];
    }
    return '';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _ticker.stop();
      _shown = widget.phrases.first;
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = (widget.style?.fontSize ?? 14) * 1.2;
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: _shown),
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(
            width: 2.5,
            height: size,
            margin: const EdgeInsetsDirectional.only(start: 3),
            color: const Color(0xFF38BDF8),
          ),
        ),
      ]),
      style: widget.style,
      maxLines: 1,
      overflow: TextOverflow.clip,
    );
  }
}

/// Shakes its child horizontally each time [trigger] changes.
class Shake extends StatelessWidget {
  const Shake({super.key, required this.trigger, required this.child});
  final int trigger;
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        key: ValueKey(trigger),
        tween: Tween(begin: trigger == 0 ? 1 : 0, end: 1),
        duration: const Duration(milliseconds: 480),
        builder: (_, v, c) => Transform.translate(offset: Offset(math.sin(v * math.pi * 6) * 12 * (1 - v), 0), child: c),
        child: child,
      );
}

/// Fades and slides a child in after [delay].
class EnterFrom extends StatelessWidget {
  const EnterFrom({super.key, required this.child, this.delay = 0, this.dy = 24});
  final Widget child;
  final int delay; // ms
  final double dy;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 650 + delay),
        curve: Interval(delay / (650 + delay), 1, curve: Curves.easeOutCubic),
        builder: (_, v, c) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, dy * (1 - v)), child: c)),
        child: child,
      );
}
