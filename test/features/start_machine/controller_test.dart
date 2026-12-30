import 'package:clean_stream_laundry_app/features/start_machine/controller.dart';
import 'package:clean_stream_laundry_app/services/kisi/door_unlocker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class Pending implements DoorAttempt {
  late ValueChanged<DoorState> emit;
  bool canceled = false;
  @override
  Future<void> start(ValueChanged<DoorState> update) async {
    emit = update;
  }

  @override
  void cancel() {
    canceled = true;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );
  late Pending attempt;
  Future<void> open(WidgetTester tester) async {
    attempt = Pending();
    await tester.pumpWidget(
      MaterialApp(home: DoorReaderPage(createAttempt: () => attempt)),
    );
    await tester.pump();
    expect(find.text('Checking access'), findsOneWidget);
    expect(find.text('Hold to reader'), findsNothing);
  }

  testWidgets('denial never asks for a physical tap', (tester) async {
    await open(tester);
    attempt.emit(DoorState.load);
    await tester.pump();
    expect(find.text('Load your card'), findsOneWidget);
    expect(find.text('Hold to reader'), findsNothing);
  });

  testWidgets('background cancels and ignores late approval on resume', (
    tester,
  ) async {
    await open(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    attempt.emit(DoorState.ready);
    await tester.pump();
    expect(attempt.canceled, isTrue);
    expect(find.text('Request canceled'), findsOneWidget);
    expect(find.text('Hold to reader'), findsNothing);
  });

  testWidgets('covering the reader page stops it permanently', (tester) async {
    await open(tester);
    attempt.emit(DoorState.ready);
    await tester.pump();
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pump();
    expect(attempt.canceled, isTrue);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Request canceled'), findsOneWidget);
  });
}
