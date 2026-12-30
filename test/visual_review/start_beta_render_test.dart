@TestOn('vm')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:clean_stream_laundry_app/core/theme/theme.dart';
import 'package:clean_stream_laundry_app/features/start_machine/start_machine.dart';
import 'package:clean_stream_laundry_app/logic/services/auth_service.dart';
import 'package:clean_stream_laundry_app/logic/services/profile_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import '../features/start_machine/mocks.dart';
import 'real_font_fallback.dart';
import 'secondary_ui_render_test.dart' show loadFonts;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );
  setUpAll(loadFonts);
  for (final size in [const Size(360, 780), const Size(430, 932)]) {
    for (final theme in [lightMode, darkMode]) {
      testWidgets('beta Start ${size.width.toInt()} ${theme.brightness.name}', (
        tester,
      ) async {
        await GetIt.I.reset();
        GetIt.I.registerSingleton<AuthService>(MockAuthService());
        GetIt.I.registerSingleton<ProfileService>(MockProfileService());
        addTearDown(GetIt.I.reset);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 28, bottom: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 28, bottom: 24);
        addTearDown(tester.view.reset);
        final boundary = GlobalKey();
        final router = GoRouter(
          initialLocation: '/startPage',
          routes: [
            GoRoute(
              path: '/startPage',
              builder: (_, _) => StartPage(createAttempt: ReadyAttempt.new),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'Roboto'),
              ),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final element in find.byType(Image).evaluate()) {
          final image = element.widget as Image;
          await tester.runAsync(() => precacheImage(image.image, element));
        }
        await tester.pumpAndSettle();
        await applyRealFontFallback(tester);
        expect(find.text('After Hours'), findsOneWidget);
        double lastX = -1;
        for (final label in [
          r'Load $20 on your card today',
          'Tap your phone on the door reader',
          'Wait for the reader to confirm access',
        ]) {
          final step = find.text(label);
          expect(step, findsOneWidget);
          expect(tester.getCenter(step).dx, greaterThan(lastX));
          lastX = tester.getCenter(step).dx;
          expect(
            tester.getBottomLeft(step).dy,
            lessThan(tester.getTopLeft(find.byType(BottomNavigationBar)).dy),
          );
        }
        final rules = find.text(
          r'Load at least $20 on your loyalty card today before your first entry. '
          'Tap Open Door before each visit. You can re-enter for 5 hours after your first approved tap, even past midnight.',
        );
        expect(rules, findsNothing);
        expect(find.byTooltip('After Hours access rules'), findsOneWidget);
        expect(
          tester.getBottomLeft(find.text('Open Door')).dy,
          lessThan(tester.getTopLeft(find.byType(BottomNavigationBar)).dy),
        );
        expect(find.text('Tap to Pay'), findsOneWidget);
        expect(find.text('Scan QR code'), findsOneWidget);
        expect(tester.takeException(), isNull);
        const output = String.fromEnvironment('RENDER_DIR');
        Future<void> capture(String screen) async {
          if (output.isEmpty) return;
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 3);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(output).create(recursive: true);
            await File(
              '$output/$screen-${size.width.toInt()}-${theme.brightness.name}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        await capture('start');
        await tester.tap(find.text('Open Door'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        await applyRealFontFallback(tester);
        expect(find.text('Hold to reader'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture('reader');
        if (output.isNotEmpty &&
            const bool.fromEnvironment('CAPTURE_READER_MOTION') &&
            size.width == 360 &&
            theme.brightness == Brightness.light) {
          for (var frame = 0; frame < 26; frame++) {
            await tester.pump(const Duration(milliseconds: 100));
            await capture('frame-${frame.toString().padLeft(2, '0')}');
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
