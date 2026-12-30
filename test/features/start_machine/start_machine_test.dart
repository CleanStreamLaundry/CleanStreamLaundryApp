import 'package:clean_stream_laundry_app/services/kisi/door_unlocker.dart';
import 'dart:ui' show SemanticsAction;

import 'package:clean_stream_laundry_app/features/start_machine/door_reader_preview.dart';
import 'package:clean_stream_laundry_app/features/start_machine/start_machine.dart';
import 'package:clean_stream_laundry_app/logic/services/auth_service.dart';
import 'package:clean_stream_laundry_app/logic/services/profile_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'mocks.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );
  late MockProfileService mockProfileService;
  late MockAuthService mockAuthService;

  setUp(() async {
    mockProfileService = MockProfileService();
    mockAuthService = MockAuthService();

    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<ProfileService>(mockProfileService);
    GetIt.instance.registerSingleton<AuthService>(mockAuthService);

    when(() => mockAuthService.getCurrentUserId).thenReturn('user123');
    when(
      () => mockProfileService.getUserBalanceById('user123'),
    ).thenAnswer((_) async => {'balance': 50.0});
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  Widget createWidget() {
    return MaterialApp.router(
      routerConfig: GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) =>
                StartPage(createAttempt: ReadyAttempt.new),
          ),
          GoRoute(
            path: '/scanner',
            builder: (context, state) =>
                const Scaffold(body: Text('Scanner Page')),
          ),
          GoRoute(
            path: '/startPage',
            builder: (context, state) =>
                StartPage(createAttempt: ReadyAttempt.new),
          ),
        ],
      ),
    );
  }

  Future<void> scrollToUnlockButton(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Open Door'));
    await tester.pumpAndSettle();
  }

  group('Static UI', () {
    testWidgets(
      'customer Start shows tap instructions without checking balance or unlocking',
      (tester) async {
        await tester.pumpWidget(createWidget());
        await tester.pumpAndSettle();

        expect(find.text('Tap to Pay'), findsOneWidget);
        expect(find.text('Scan QR code'), findsOneWidget);
        expect(find.text('How it works'), findsOneWidget);
        expect(find.text('After Hours'), findsOneWidget);
        expect(find.text(r'Load $20 on your card today'), findsOneWidget);
        expect(find.text('Tap Unlock button'), findsNothing);
        final instructions = find.text('Tap your phone on the door reader');
        expect(instructions, findsOneWidget);
        expect(
          find.text('Wait for the reader to confirm access'),
          findsOneWidget,
        );
        await tester.tap(instructions);
        await tester.pumpAndSettle();
        expect(find.text('Open Door'), findsOneWidget);
        verifyNever(() => mockProfileService.getUserBalanceById(any()));

        await tester.tap(find.text('Scan QR code'));
        await tester.pumpAndSettle();
        expect(find.text('Scanner Page'), findsOneWidget);
      },
    );

    testWidgets('action tiles expose labeled button semantics', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(createWidget());
        await tester.pumpAndSettle();

        final nodeIds = <int>{};
        for (final title in ['Tap to Pay', 'Scan QR code', 'Open Door']) {
          final finder = find.bySemanticsLabel(RegExp('^$title'));
          expect(finder, findsOneWidget);
          final node = tester.getSemantics(finder);
          final data = node.getSemanticsData();
          expect(data.label, startsWith(title));
          expect(data.flagsCollection.isButton, isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          nodeIds.add(node.id);
        }
        expect(nodeIds, hasLength(3));
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('displays Start Laundry header', (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      expect(find.text('Start Laundry'), findsOneWidget);
      expect(find.text('NFC or QR'), findsOneWidget);
      expect(
        find.text('Choose a method and start your machine.'),
        findsOneWidget,
      );
    });

    testWidgets('displays Tap To Pay card', (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      expect(find.text('Tap to Pay'), findsOneWidget);
      expect(find.byIcon(Icons.tap_and_play), findsOneWidget);
      expect(
        find.text('Use your mobile wallet at the reader.'),
        findsOneWidget,
      );
    });

    testWidgets('displays Scan QR code button', (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      expect(find.text('Scan QR code'), findsOneWidget);
      expect(find.text('Fast  •  Secure  •  No extra fees'), findsOneWidget);
    });

    testWidgets('displays How it works section', (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      expect(find.text('How it works'), findsOneWidget);
      expect(find.text('Scan'), findsOneWidget);
      expect(find.text('Confirm'), findsOneWidget);
      expect(find.text('Start'), findsAtLeastNWidgets(1));
    });

    testWidgets('displays After Hours section and Open Door button', (
      tester,
    ) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      await scrollToUnlockButton(tester);

      expect(find.text('After Hours'), findsOneWidget);
      expect(find.text('Open Door'), findsOneWidget);
      expect(find.byTooltip('After Hours access rules'), findsOneWidget);
      expect(find.text('Tap your phone on the door reader'), findsOneWidget);
    });
  });

  group('Navigation', () {
    testWidgets('tapping Scan QR code navigates to /scanner', (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Scan QR code'));
      await tester.pumpAndSettle();

      expect(find.text('Scanner Page'), findsOneWidget);
    });

    testWidgets('tapping Tap To Pay opens instructions sheet', (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tap to Pay'));
      await tester.pumpAndSettle();

      expect(find.text('Tap to pay at the machine'), findsOneWidget);
      expect(find.text('Open your wallet'), findsOneWidget);
      expect(find.text('Hold near the reader'), findsOneWidget);
      expect(find.text('Got it'), findsOneWidget);
    });

    testWidgets('fits full layout above bottom navigation on narrow screens', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      final bottomNavTop = tester
          .getTopLeft(find.byType(BottomNavigationBar))
          .dy;

      expect(find.text('Tap to Pay'), findsOneWidget);
      expect(find.text('Open Door'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('unlock-door-card'))).dy,
        lessThan(bottomNavTop),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('places Tap to Pay before Scan QR code', (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      final tapTop = tester.getTopLeft(find.text('Tap to Pay')).dy;
      final scanTop = tester.getTopLeft(find.text('Scan QR code')).dy;

      expect(tapTop, lessThan(scanTop));
    });

    testWidgets('places Open Door below the reader instructions', (
      tester,
    ) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      expect(
        tester.getTopLeft(find.text('Open Door')).dy,
        greaterThan(
          tester
              .getBottomLeft(find.text('Wait for the reader to confirm access'))
              .dy,
        ),
      );
    });

    testWidgets('does not use a scroll container for the main layout', (
      tester,
    ) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();

      expect(find.byType(SingleChildScrollView), findsNothing);
    });
  });

  testWidgets(
    'info shows the full policy and closes without opening the reader',
    (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();
      final rules = find.textContaining(
        'first approved tap, even past midnight',
      );
      expect(rules, findsNothing);
      await tester.tap(find.byTooltip('After Hours access rules'));
      await tester.pumpAndSettle();
      expect(rules, findsOneWidget);
      expect(
        find.textContaining(r'Load at least $20 on your loyalty card today'),
        findsOneWidget,
      );
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(rules, findsNothing);
      expect(find.byType(DoorReaderPreview), findsNothing);
    },
  );

  testWidgets(
    'Open Door checks access before presentation and back returns to Start',
    (tester) async {
      await tester.pumpWidget(createWidget());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Door'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Hold to reader'), findsOneWidget);
      expect(
        find.text('Hold your phone near the door reader.'),
        findsOneWidget,
      );
      final logo = find.descendant(
        of: find.byType(DoorReaderPreview),
        matching: find.byType(Image),
      );
      final first = tester.getCenter(logo);
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.getCenter(logo), isNot(first));
      expect(find.text('Door Unlocked!'), findsNothing);
      verifyNever(() => mockProfileService.getUserBalanceById(any()));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Start Laundry'), findsOneWidget);
    },
  );

  testWidgets('reader preview stays still with reduced motion', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: DoorReaderPreview(state: DoorState.ready),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final first = tester.getCenter(find.byType(Image));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getCenter(find.byType(Image)), first);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
