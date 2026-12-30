import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

enum DoorState {
  checking('Checking access', 'Keep Clean Stream open.'),
  ready('Hold to reader', 'Hold your phone near the door reader.'),
  presented('Check the reader', 'Wait for the reader to confirm access.'),
  load('Load your card', r'Load at least $20 today before your first entry.'),
  ended('Access window ended', 'Your five hours of re-entry have ended.'),
  busy('Request in progress', 'Please wait a moment before trying again.'),
  canceled(
    'Request canceled',
    'Return to Start Laundry and tap Open Door to try again.',
  ),
  expired('Request expired', 'Tap Open Door again when you are at the reader.'),
  restricted(
    'Access unavailable',
    'Check your Clean Stream account before trying again.',
  ),
  nfc('NFC required', 'Turn on NFC on a compatible phone and try again.'),
  bluetooth(
    'Bluetooth required',
    'Allow Bluetooth for Clean Stream in Settings and try again.',
  ),
  unavailable('Reader unavailable', 'Check your connection and try again.'),
  failed(
    'Tap unsuccessful',
    'Keep your phone unlocked and try again at the reader.',
  );

  const DoorState(this.title, this.detail);
  final String title;
  final String detail;
}

/// One instance owns one foreground request. Credentials stay in memory.
abstract interface class DoorAttempt {
  Future<void> start(ValueChanged<DoorState> update);
  void cancel();
}

class DoorUnlocker implements DoorAttempt {
  DoorUnlocker({SupabaseClient? client, MethodChannel? reader})
    : _client = client ?? Supabase.instance.client,
      _reader = reader ?? const MethodChannel('cleanstream/door');

  final SupabaseClient _client;
  final MethodChannel _reader;
  final _id = const Uuid().v4();
  StreamSubscription<AuthState>? _subscription;
  String? _owner;
  String? _token;
  bool _closed = false;
  bool _requested = false;
  // An NFC handoff can precede the controller decision. Let the signed event
  // or provider expiration close it without racing the physical exchange.
  bool _presented = false;
  Timer? _timer;
  ValueChanged<DoorState>? _update;

  bool get _current =>
      !_closed &&
      _client.auth.currentSession?.user.id == _owner &&
      _client.auth.currentSession?.accessToken == _token;

  Future<FunctionResponse> _invoke(String action) => _client.functions
      .invoke(
        'kisi-access',
        headers: {'Authorization': 'Bearer $_token'},
        body: {
          'action': action,
          'attempt': _id,
          'platform': defaultTargetPlatform.name,
        },
      )
      .timeout(const Duration(seconds: 15));

  @override
  Future<void> start(ValueChanged<DoorState> update) async {
    if (_closed || _update != null) return;
    _update = update;
    try {
      final session = _client.auth.currentSession;
      if (session == null || session.isExpired) {
        return _finish(DoorState.restricted);
      }
      _owner = session.user.id;
      _token = session.accessToken;
      _subscription = _client.auth.onAuthStateChange.listen((event) {
        if (!_current ||
            event.session?.accessToken != _token ||
            event.event == AuthChangeEvent.signedOut) {
          _finish(DoorState.canceled);
        }
      }, onError: (Object _) => _finish(DoorState.canceled));
      final check = await _reader.invokeMethod<String>('check');
      if (!_current) return _finish(DoorState.canceled);
      if (check != 'ready') {
        return _finish(
          check == 'nfc'
              ? DoorState.nfc
              : check == 'bluetooth'
              ? DoorState.bluetooth
              : DoorState.unavailable,
        );
      }
      final elapsed = Stopwatch()..start();
      _requested = true;
      final result = (await _invoke('request')).data as Map;
      if (!_current) return _finish(DoorState.canceled);
      if (result['status'] != 'ready') {
        _requested = false;
        return _finish(switch (result['status']) {
          'load' => DoorState.load,
          'ended' => DoorState.ended,
          'busy' => DoorState.busy,
          'restricted' => DoorState.restricted,
          _ => DoorState.unavailable,
        });
      }
      // Subtract the entire round trip so a slow reply never buys extra time.
      final ttl = (result['ttl_ms'] as int) - elapsed.elapsedMilliseconds;
      if (ttl < 1 || ttl > 30000) return _finish(DoorState.expired);
      _timer = Timer(
        Duration(milliseconds: ttl),
        () => _finish(DoorState.expired),
      );
      final exchange = _reader.invokeMethod<String>('present', {
        'attempt': _id,
        'ttl': ttl,
        'organization': result['organization'],
        'credential': result['credential'],
      });
      update(DoorState.ready);
      final outcome = await exchange;
      if (!_current) return _finish(DoorState.canceled);
      _presented = outcome == 'presented';
      _finish(switch (outcome) {
        'presented' => DoorState.presented,
        'expired' => DoorState.expired,
        'canceled' => DoorState.canceled,
        'bluetooth' => DoorState.bluetooth,
        'nfc' => DoorState.nfc,
        _ => DoorState.failed,
      });
    } catch (_) {
      _finish(DoorState.unavailable);
    }
  }

  void _finish(DoorState state) {
    if (_closed) return;
    final update = _update;
    cancel();
    update?.call(state);
  }

  @override
  void cancel() {
    if (_closed) return;
    _closed = true;
    _update = null;
    _timer?.cancel();
    unawaited(_subscription?.cancel());
    if (_requested) unawaited(_close());
  }

  Future<void> _close() async {
    try {
      await _reader.invokeMethod<void>('stop', _id);
    } catch (_) {
      // The native deadline and onPause also stop presentation.
    }
    try {
      if (!_presented && _token == _client.auth.currentSession?.accessToken) {
        await _invoke('close');
      }
    } catch (_) {
      // Provider-side validity is bounded even if this device goes offline.
    }
  }
}
