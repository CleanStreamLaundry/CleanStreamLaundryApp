import 'dart:async';

import 'package:clean_stream_laundry_app/services/kisi/door_unlocker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class Client extends Mock implements SupabaseClient {}

class Auth extends Mock implements GoTrueClient {}

class Functions extends Mock implements FunctionsClient {}

class TestSession extends Mock implements Session {}

class TestUser extends Mock implements User {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const reader = MethodChannel('test/reader');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const allowed = FunctionResponse(
    status: 200,
    data: {
      'status': 'ready',
      'organization': 1,
      'ttl_ms': 10000,
      'credential': {
        'id': 11,
        'secret': 'fixture',
        'phone_key': '00',
        'online_certificate': 'ab',
      },
    },
  );
  late DoorUnlocker attempt;
  late List<DoorState> states;
  late List<MethodCall> calls;
  late StreamController<AuthState> changes;
  late Completer<FunctionResponse> decision;
  late Completer<String> exchange;
  late List<Map> requests;
  late Auth auth;
  late TestSession session;

  setUp(() {
    states = [];
    requests = [];
    calls = [];
    changes = StreamController<AuthState>.broadcast(sync: true);
    decision = Completer();
    exchange = Completer();
    final client = Client();
    auth = Auth();
    final functions = Functions();
    final user = TestUser();
    session = TestSession();
    when(() => client.auth).thenReturn(auth);
    when(() => client.functions).thenReturn(functions);
    when(() => auth.currentSession).thenReturn(session);
    when(() => auth.onAuthStateChange).thenAnswer((_) => changes.stream);
    when(() => session.user).thenReturn(user);
    when(() => session.isExpired).thenReturn(false);
    when(() => session.accessToken).thenReturn('fixture-token');
    when(() => user.id).thenReturn('fixture-customer');
    when(
      () => functions.invoke(
        'kisi-access',
        headers: any(named: 'headers'),
        body: any(named: 'body'),
      ),
    ).thenAnswer((call) async {
      expect(call.namedArguments[#headers], {
        'Authorization': 'Bearer fixture-token',
      });
      final request = call.namedArguments[#body] as Map;
      requests.add(request);
      if (request['action'] == 'request') return decision.future;
      return const FunctionResponse(status: 200);
    });
    messenger.setMockMethodCallHandler(reader, (call) async {
      calls.add(call);
      if (call.method == 'check') return 'ready';
      if (call.method == 'present') return exchange.future;
      return null;
    });
    attempt = DoorUnlocker(client: client, reader: reader);
  });
  tearDown(() async {
    attempt.cancel();
    await changes.close();
    messenger.setMockMethodCallHandler(reader, null);
  });

  test('signed out has no reader or access request', () async {
    when(() => auth.currentSession).thenReturn(null);
    await attempt.start(states.add);
    expect(states, [DoorState.restricted]);
    expect(calls, isEmpty);
    expect(requests, isEmpty);
  });

  test('load denial cannot arm the phone', () async {
    decision.complete(
      const FunctionResponse(status: 200, data: {'status': 'load'}),
    );
    await attempt.start(states.add);
    expect(states, [DoorState.load]);
    expect(calls.where((c) => c.method == 'present'), isEmpty);
  });

  test(
    'only one presentation, with reader confirmation left to the reader',
    () async {
      decision.complete(allowed);
      final task = attempt.start(states.add);
      await Future<void>.delayed(Duration.zero);
      await attempt.start(states.add);
      expect(states, [DoorState.ready]);
      exchange.complete('presented');
      await task;
      await Future<void>.delayed(Duration.zero);
      expect(states, [DoorState.ready, DoorState.presented]);
      expect(calls.map((c) => c.method), ['check', 'present', 'stop']);
      expect(requests.map((r) => r['action']), ['request']);
      expect(calls.last.arguments, requests.first['attempt']);
      expect(
        requests.first.keys,
        unorderedEquals(['action', 'attempt', 'platform']),
      );
    },
  );

  test('A to signed out to A discards a delayed approval', () async {
    final task = attempt.start(states.add);
    await Future<void>.delayed(Duration.zero);
    changes.add(const AuthState(AuthChangeEvent.signedOut, null));
    changes.add(AuthState(AuthChangeEvent.signedIn, session));
    decision.complete(allowed);
    await task;
    expect(states, [DoorState.canceled]);
    expect(calls.where((call) => call.method == 'present'), isEmpty);
  });

  test('canceled before approval ignores the result', () async {
    final task = attempt.start(states.add);
    await Future<void>.delayed(Duration.zero);
    attempt.cancel();
    decision.complete(allowed);
    await task;
    expect(states, isEmpty);
    expect(calls.where((call) => call.method == 'present'), isEmpty);
  });
}
