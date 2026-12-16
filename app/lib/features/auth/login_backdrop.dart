import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Lets the sign-in screen talk to the background: send pulses (on typing,
/// errors, sign-in) and read the pointer for tilt/parallax effects.
class BackdropController {
  final pointer = ValueNotifier<Offset?>(null); // pixels, in backdrop space
  final size = ValueNotifier<Size>(Size.zero);
  void Function(Offset at, Color color, double strength)? _pulse;

  /// Emits a ripple at [at] (global position) that pushes the nodes outward.
  void pulse(Offset at, {Color color = const Color(0xFF38BDF8), double strength = 1}) => _pulse?.call(at, color, strength);

  /// Pointer position relative to the centre, in -1..1 on both axes.
  Offset get tilt {
    final p = pointer.value;
    final s = size.value;
    if (p == null || s.isEmpty) return Offset.zero;
    return Offset((p.dx / s.width - 0.5) * 2, (p.dy / s.height - 0.5) * 2);
  }

  void dispose() {
    pointer.dispose();
    size.dispose();
  }
}

/// Animated "network" background for the sign-in screen: drifting nodes,
/// links with data packets travelling along them, nodes that reach toward the
/// pointer, and ripples on tap/click that push the nodes away.
/// Static when the device asks for reduced motion.
class NetworkBackdrop extends StatefulWidget {
  const NetworkBackdrop({super.key, required this.controller, this.child});
  final BackdropController controller;
  final Widget? child;

  @override
  State<NetworkBackdrop> createState() => _NetworkBackdropState();
}

class _Node {
  _Node(this.p, this.v, this.r) : base = v.distance;
  Offset p; // 0..1 normalized
  Offset v; // normalized units / second
  final double base; // resting speed
  final double r;
}

class _Ripple {
  _Ripple(this.at, this.start, this.color, this.strength);
  final Offset at;
  final double start;
  final Color color;
  final double strength;
}

class _NetworkBackdropState extends State<NetworkBackdrop> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _nodes = <_Node>[];
  final _ripples = <_Ripple>[];
  final _time = ValueNotifier<double>(0);
  Duration _last = Duration.zero;
  Size _size = Size.zero;

  BackdropController get _ctl => widget.controller;

  @override
  void initState() {
    super.initState();
    final rnd = math.Random(7);
    for (var i = 0; i < 52; i++) {
      final a = rnd.nextDouble() * math.pi * 2;
      final speed = 0.006 + rnd.nextDouble() * 0.014;
      _nodes.add(
        _Node(Offset(rnd.nextDouble(), rnd.nextDouble()), Offset(math.cos(a), math.sin(a)) * speed, 1.4 + rnd.nextDouble() * 2.2),
      );
    }
    _ctl._pulse = _addRipple;
  }

  @override
  void didUpdateWidget(covariant NetworkBackdrop old) {
    super.didUpdateWidget(old);
    _ctl._pulse = _addRipple;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (animate && !_ticker.isActive) _ticker.start();
    if (!animate && _ticker.isActive) _ticker.stop();
  }

  void _addRipple(Offset global, Color color, double strength) {
    final box = context.findRenderObject() as RenderBox?;
    final at = box == null ? global : box.globalToLocal(global);
    _ripples.add(_Ripple(at, _time.value, color, strength));
    if (_size.isEmpty) return;
    // Push nearby nodes away from the ripple centre.
    final reach = _size.shortestSide * 0.45 * strength;
    for (final n in _nodes) {
      final p = Offset(n.p.dx * _size.width, n.p.dy * _size.height);
      final d = p - at;
      final dist = d.distance;
      if (dist < reach && dist > 0.1) {
        final push = (1 - dist / reach) * 0.12 * strength;
        n.v += Offset(d.dx / dist * push, d.dy / dist * push);
      }
    }
  }

  void _tick(Duration now) {
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    final ptr = _ctl.pointer.value;
    for (final n in _nodes) {
      var v = n.v;
      // Gentle pull toward the pointer.
      if (ptr != null && !_size.isEmpty) {
        final d = Offset(ptr.dx / _size.width, ptr.dy / _size.height) - n.p;
        final dist = d.distance;
        if (dist < 0.25 && dist > 0.01) v += d / dist * (0.02 * dt * (1 - dist / 0.25));
      }
      // Ease back to the resting speed after a push.
      final sp = v.distance;
      if (sp > 0) v = v / sp * (sp + (n.base - sp) * math.min(1, dt * 1.6));
      final p = n.p + v * dt;
      if (p.dx < 0 || p.dx > 1) v = Offset(-v.dx, v.dy);
      if (p.dy < 0 || p.dy > 1) v = Offset(v.dx, -v.dy);
      n.v = v;
      n.p = Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0));
    }
    final t = now.inMicroseconds / 1e6;
    _ripples.removeWhere((r) => t - r.start > 1.6);
    _time.value = t;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    if (_ctl._pulse == _addRipple) _ctl._pulse = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      _size = c.biggest;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ctl.size.value = _size;
      });
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerHover: (e) => _ctl.pointer.value = e.localPosition,
        onPointerMove: (e) => _ctl.pointer.value = e.localPosition,
        onPointerDown: (e) {
          _ctl.pointer.value = e.localPosition;
          _addRipple(e.position, const Color(0xFF38BDF8), 0.8);
        },
        child: MouseRegion(
          onExit: (_) => _ctl.pointer.value = null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [Color(0xFF0B2239), Color(0xFF0F2942), Color(0xFF082F49)],
                  ),
                ),
              ),
              RepaintBoundary(child: CustomPaint(painter: _NetworkPainter(_nodes, _ripples, _time, () => _ctl.pointer.value))),
              if (widget.child != null) widget.child!,
            ],
          ),
        ),
      );
    },
  );
}

class _NetworkPainter extends CustomPainter {
  _NetworkPainter(this.nodes, this.ripples, this.time, this.pointer) : super(repaint: time);
  final List<_Node> nodes;
  final List<_Ripple> ripples;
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
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(colors: [c, c.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    // Ripples.
    for (final r in ripples) {
      final age = (t - r.start) / 1.6;
      if (age < 0) continue;
      for (final lag in [0.0, 0.18]) {
        final a = age - lag;
        if (a <= 0) continue;
        final radius = Curves.easeOutCubic.transform(a.clamp(0.0, 1.0)) * size.shortestSide * 0.45 * r.strength;
        canvas.drawCircle(
          r.at,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2 * (1 - a)
            ..color = r.color.withValues(alpha: 0.6 * (1 - a).clamp(0.0, 1.0)),
        );
      }
    }

    final pts = [for (final n in nodes) Offset(n.p.dx * size.width, n.p.dy * size.height)];
    final link = size.shortestSide * 0.22;
    final line = Paint()..strokeWidth = 1;
    final packet = Paint();
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final d = (pts[i] - pts[j]).distance;
        if (d < link) {
          final strength = 1 - d / link;
          line.color = _sky.withValues(alpha: 0.22 * strength);
          canvas.drawLine(pts[i], pts[j], line);
          // Data packets travel along some of the links.
          if ((i * 7 + j * 3) % 4 == 0) {
            final f = (t * 0.35 + (i * 13 + j * 7) % 10 / 10) % 1.0;
            final at = Offset.lerp(pts[i], pts[j], (i + j).isEven ? f : 1 - f)!;
            packet.color = const Color(0xFFBAE6FD).withValues(alpha: 0.9 * strength);
            canvas.drawCircle(at, 1.6, packet);
          }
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
          canvas.drawLine(
            pts[i],
            ptr,
            Paint()
              ..color = _sky.withValues(alpha: 0.5 * glow)
              ..strokeWidth = 1.2,
          );
        }
      }
      final pulse = 0.5 + 0.5 * math.sin(t * 1.6 + i);
      if (glow > 0.3) {
        canvas.drawCircle(pts[i], nodes[i].r + 8 * glow, Paint()..color = _sky.withValues(alpha: 0.15 * glow));
      }
      canvas.drawCircle(
        pts[i],
        nodes[i].r + glow * 2.5,
        Paint()..color = Color.lerp(_sky.withValues(alpha: 0.55 + 0.25 * pulse), Colors.white, glow)!,
      );
    }
    if (ptr != null) {
      canvas.drawCircle(ptr, 14, Paint()..color = _sky.withValues(alpha: 0.12));
      canvas.drawCircle(ptr, 3, Paint()..color = Colors.white70);
    }
  }

  @override
  bool shouldRepaint(covariant _NetworkPainter old) => false;
}

/// Tilts its child in 3D toward the pointer, and shifts it for parallax.
class PointerTilt extends StatelessWidget {
  const PointerTilt({super.key, required this.controller, required this.child, this.maxTilt = 0.08, this.shift = 0});
  final BackdropController controller;
  final Widget child;
  final double maxTilt; // radians
  final double shift; // parallax pixels (negative = moves against the pointer)

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    return ValueListenableBuilder<Offset?>(
      valueListenable: controller.pointer,
      child: child,
      builder: (_, _, child) {
        final t = controller.tilt;
        return TweenAnimationBuilder<Offset>(
          tween: Tween(end: t),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
          child: child,
          builder: (_, v, child) => Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0012)
              ..translateByDouble(v.dx * shift, v.dy * shift, 0, 1)
              ..rotateX(-v.dy * maxTilt)
              ..rotateY(v.dx * maxTilt),
            child: child,
          ),
        );
      },
    );
  }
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

  bool _hover = false;
  int _spins = 0;

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.elasticOut,
      builder: (_, v, child) => Transform.scale(
        scale: 0.4 + 0.6 * v,
        child: Opacity(opacity: v.clamp(0, 1), child: child),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: () => setState(() => _spins++),
          child: SizedBox(
            width: s * 1.6,
            height: s * 1.6,
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, child) => CustomPaint(
                painter: _OrbitPainter(_c.value, _hover),
                child: Center(child: child),
              ),
              child: AnimatedScale(
                scale: _hover ? 1.1 : 1,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutBack,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: _spins.toDouble()),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeInOutBack,
                  builder: (_, v, child) => Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.002)
                      ..rotateY(v * 2 * math.pi),
                    child: child,
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(s * 0.28),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF38BDF8).withValues(alpha: _hover ? 0.55 : 0.2),
                          blurRadius: _hover ? 30 : 16,
                        ),
                      ],
                    ),
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.v, this.hover);
  final double v;
  final bool hover;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 4;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x4038BDF8),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      v * 2 * math.pi,
      math.pi / 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: math.pi / 2,
          colors: const [Color(0x0038BDF8), Color(0xFF38BDF8)],
          transform: GradientRotation(v * 2 * math.pi),
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    for (var i = 0; i < 3; i++) {
      final a = (v + i / 3) * 2 * math.pi * (i.isEven ? 1 : -1);
      final rr = r * (0.82 + 0.1 * i);
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * rr, hover ? 4 : 3, Paint()..color = const Color(0xFF7DD3FC));
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter old) => old.v != v || old.hover != hover;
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
      TextSpan(
        children: [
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
        ],
      ),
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
    builder: (_, v, c) => Opacity(
      opacity: v,
      child: Transform.translate(offset: Offset(0, dy * (1 - v)), child: c),
    ),
    child: child,
  );
}

/// A computer that "boots" when pressed and then opens the sign-in box.
/// Idle: breathing glow rings, blinking prompt on its screen. Hover: lifts and
/// lights up. Press: the screen powers on, then [onOpen] is called.
class ComputerButton extends StatefulWidget {
  const ComputerButton({super.key, required this.onOpen, this.size = 150, this.onPress});
  final VoidCallback onOpen;
  final VoidCallback? onPress; // fires immediately on press (e.g. to send a ripple)
  final double size;
  @override
  State<ComputerButton> createState() => _ComputerButtonState();
}

class _ComputerButtonState extends State<ComputerButton> with TickerProviderStateMixin {
  late final AnimationController _idle = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final AnimationController _boot = AnimationController(vsync: this, duration: const Duration(milliseconds: 750));
  bool _hover = false;
  bool _down = false;
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!_still && !_idle.isAnimating) _idle.repeat();
    if (_still) _idle.stop();
  }

  @override
  void dispose() {
    _idle.dispose();
    _boot.dispose();
    super.dispose();
  }

  Future<void> _press() async {
    if (_boot.isAnimating) return;
    widget.onPress?.call();
    HapticFeedback.lightImpact();
    if (!_still) await _boot.forward(from: 0);
    if (mounted) widget.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Semantics(
      button: true,
      label: 'فتح تسجيل الدخول',
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _press())},
        child: GestureDetector(
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: _press,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedScale(
                scale: _down ? 0.93 : (_hover ? 1.06 : 1),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutBack,
                child: AnimatedSlide(
                  offset: Offset(0, _hover ? -0.03 : 0),
                  duration: const Duration(milliseconds: 220),
                  child: SizedBox(
                    width: s * 1.7,
                    height: s * 1.45,
                    child: AnimatedBuilder(
                      animation: Listenable.merge([_idle, _boot]),
                      builder: (_, _) => CustomPaint(painter: _ComputerPainter(_idle.value, _boot.value, _hover)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              AnimatedBuilder(
                animation: _idle,
                builder: (_, child) =>
                    Opacity(opacity: 0.55 + 0.45 * (0.5 + 0.5 * math.sin(_idle.value * 2 * math.pi)), child: child),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.touch_app_rounded, color: Color(0xFF7DD3FC), size: 20),
                    const SizedBox(width: 6),
                    Text(
                      'اضغط على الجهاز لتسجيل الدخول',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: s * 0.11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComputerPainter extends CustomPainter {
  _ComputerPainter(this.idle, this.boot, this.hover);
  final double idle, boot;
  final bool hover;

  static const _sky = Color(0xFF38BDF8);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final monitor = Rect.fromCenter(center: Offset(w / 2, h * 0.42), width: w * 0.72, height: h * 0.58);
    final center = monitor.center;

    // Breathing rings behind the monitor (bigger burst while booting).
    for (var i = 0; i < 3; i++) {
      final ph = (idle + i / 3) % 1.0;
      final r = monitor.width * (0.45 + 0.35 * ph) + boot * monitor.width * 0.6;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = _sky.withValues(alpha: (0.35 * (1 - ph)) * (1 - boot * 0.6)),
      );
    }
    // Glow.
    final glow = (hover ? 0.5 : 0.28) + 0.5 * boot;
    canvas.drawRRect(
      RRect.fromRectAndRadius(monitor.inflate(6), const Radius.circular(18)),
      Paint()
        ..color = _sky.withValues(alpha: glow)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22),
    );

    // Stand.
    final stand = Paint()..color = const Color(0xFF1E3A5F);
    final neck = Path()
      ..moveTo(center.dx - w * 0.05, monitor.bottom)
      ..lineTo(center.dx + w * 0.05, monitor.bottom)
      ..lineTo(center.dx + w * 0.08, h * 0.86)
      ..lineTo(center.dx - w * 0.08, h * 0.86)
      ..close();
    canvas.drawPath(neck, stand);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(center.dx, h * 0.88), width: w * 0.34, height: h * 0.05),
        const Radius.circular(8),
      ),
      stand,
    );

    // Bezel.
    final bezel = RRect.fromRectAndRadius(monitor, const Radius.circular(14));
    canvas.drawRRect(
      bezel,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2B4C70), Color(0xFF152F4D)],
        ).createShader(monitor),
    );
    canvas.drawRRect(
      bezel,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = _sky.withValues(alpha: hover ? 0.9 : 0.5),
    );

    // Screen.
    final screen = monitor.deflate(monitor.width * 0.05);
    final sr = RRect.fromRectAndRadius(screen, const Radius.circular(8));
    final on = Curves.easeOut.transform(boot);
    canvas.drawRRect(
      sr,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(const Color(0xFF06182B), const Color(0xFF0EA5E9), on)!,
            Color.lerp(const Color(0xFF0B2A47), const Color(0xFFE0F2FE), on)!,
          ],
        ).createShader(screen),
    );
    canvas.save();
    canvas.clipRRect(sr);
    // Scan line sweeping down the screen.
    final scanY = screen.top + screen.height * ((idle * 1.5) % 1.0);
    canvas.drawRect(Rect.fromLTWH(screen.left, scanY, screen.width, 2), Paint()..color = _sky.withValues(alpha: 0.25 * (1 - on)));
    // Mini network on the screen.
    final pts = [
      for (final (x, y) in const [(0.2, 0.3), (0.45, 0.22), (0.75, 0.35), (0.3, 0.7), (0.6, 0.62), (0.82, 0.75)])
        Offset(screen.left + x * screen.width, screen.top + y * screen.height),
    ];
    final ln = Paint()
      ..color = _sky.withValues(alpha: 0.5 * (1 - on))
      ..strokeWidth = 1.2;
    for (final (a, b) in const [(0, 1), (1, 2), (0, 3), (3, 4), (4, 2), (4, 5), (1, 4)]) {
      canvas.drawLine(pts[a], pts[b], ln);
    }
    for (var i = 0; i < pts.length; i++) {
      final p = 0.5 + 0.5 * math.sin((idle * 2 + i / 6) * 2 * math.pi);
      canvas.drawCircle(pts[i], 2.4 + 1.2 * p, Paint()..color = _sky.withValues(alpha: (0.6 + 0.4 * p) * (1 - on)));
    }
    // Prompt "ITMS >_" with blinking cursor.
    final tp = TextPainter(
      text: TextSpan(
        text: 'ITMS',
        style: TextStyle(
          fontFamily: 'Cairo',
          fontWeight: FontWeight.w800,
          fontSize: screen.height * 0.26,
          letterSpacing: 2,
          color: Color.lerp(Colors.white, const Color(0xFF0F2942), on),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final tpos = Offset(screen.center.dx - tp.width / 2 - 6, screen.center.dy - tp.height / 2);
    tp.paint(canvas, tpos);
    if ((idle * 4).floor().isEven || boot > 0) {
      canvas.drawRect(
        Rect.fromLTWH(tpos.dx + tp.width + 4, tpos.dy + tp.height * 0.2, 4, tp.height * 0.62),
        Paint()..color = Color.lerp(_sky, const Color(0xFF0F2942), on)!,
      );
    }
    // Power-on flash.
    if (boot > 0) {
      final f = math.sin(boot * math.pi);
      canvas.drawRect(screen, Paint()..color = Colors.white.withValues(alpha: 0.55 * f));
    }
    canvas.restore();

    // Power LED.
    final led = Offset(monitor.right - monitor.width * 0.06, monitor.bottom - monitor.width * 0.025);
    final ledOn = boot > 0 ? 1.0 : 0.5 + 0.5 * math.sin(idle * 2 * math.pi);
    canvas.drawCircle(led, 2.6, Paint()..color = Color.lerp(const Color(0xFF065F46), const Color(0xFF34D399), ledOn)!);
  }

  @override
  bool shouldRepaint(covariant _ComputerPainter old) => old.idle != idle || old.boot != boot || old.hover != hover;
}
