import 'dart:math' as math;
import 'package:clean_stream_laundry_app/services/kisi/door_unlocker.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class DoorReaderPreview extends StatelessWidget {
  const DoorReaderPreview({super.key, required this.state});
  final DoorState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blue = Color.lerp(theme.colorScheme.primary, Colors.black, .36)!;
    final yellow = theme.colorScheme.secondary;
    return Scaffold(
      backgroundColor: blue,
      appBar: AppBar(
        title: const Text('After Hours'),
        centerTitle: true,
        backgroundColor: blue,
        foregroundColor: Colors.white,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: ColoredBox(
            color: yellow,
            child: const SizedBox(height: 3, width: double.infinity),
          ),
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 28,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (state == DoorState.ready)
                        const _ReaderMotion()
                      else if (state == DoorState.checking)
                        const CircularProgressIndicator(color: Colors.white)
                      else
                        Icon(
                          state == DoorState.presented
                              ? Icons.sensors
                              : Icons.info_outline,
                          color: yellow,
                          size: 80,
                        ),
                      const SizedBox(height: 20),
                      Semantics(
                        header: true,
                        liveRegion: true,
                        child: Text(
                          state.title,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        state.detail,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 32),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          state == DoorState.ready ||
                                  state == DoorState.checking
                              ? 'Cancel'
                              : 'Back to Start Laundry',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ReaderMotion extends StatefulWidget {
  const _ReaderMotion();

  @override
  State<_ReaderMotion> createState() => _ReaderMotionState();
}

class _ReaderMotionState extends State<_ReaderMotion>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
      _motion.value = .5;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 310,
          height: 205,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _SignalWaves(_motion, colors.secondary),
                ),
              ),
              Positioned(
                right: 29,
                top: 49,
                width: 66,
                height: 105,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xff103c58),
                    border: Border.all(color: Colors.white70, width: 2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(width: 20, height: 3, color: colors.secondary),
                      const SizedBox(height: 13),
                      const Icon(
                        Icons.contactless_outlined,
                        color: Colors.white,
                        size: 34,
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 30,
                top: 28,
                width: 82,
                height: 148,
                child: AnimatedBuilder(
                  animation: _motion,
                  builder: (_, child) {
                    final reach =
                        (1 - math.cos(_motion.value * 2 * math.pi)) / 2;
                    return Transform.translate(
                      offset: Offset(24 * reach, -3 * reach),
                      child: Transform.rotate(
                        angle: -.10 + .06 * reach,
                        child: child,
                      ),
                    );
                  },
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(
                        color: const Color(0xff092f48),
                        width: 4,
                      ),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 7),
                          width: 22,
                          height: 4,
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Image.asset('assets/Icon.png', width: 48, height: 48),
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          width: 22,
                          height: 3,
                          color: colors.primary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SignalWaves extends CustomPainter {
  _SignalWaves(this.motion, this.yellow) : super(repaint: motion);
  final Animation<double> motion;
  final Color yellow;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final phase = (motion.value + i / 3) % 1;
      final radius = 25 + 71 * phase;
      pen
        ..strokeWidth = 2.5 + 1.5 * (1 - phase)
        ..color = Color.lerp(
          yellow,
          Colors.white,
          phase,
        )!.withValues(alpha: math.sin(math.pi * phase).clamp(0.0, 1.0));
      canvas.drawArc(
        Rect.fromCircle(center: Offset(118, size.height / 2), radius: radius),
        -.7,
        1.4,
        false,
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_SignalWaves old) =>
      motion != old.motion || yellow != old.yellow;
}
