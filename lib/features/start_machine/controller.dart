import 'package:clean_stream_laundry_app/services/kisi/door_unlocker.dart';
import 'package:flutter/material.dart';

import 'door_reader_preview.dart';

class DoorReaderPage extends StatefulWidget {
  const DoorReaderPage({super.key, this.createAttempt});
  final DoorAttempt Function()? createAttempt;

  @override
  State<DoorReaderPage> createState() => _DoorReaderPageState();
}

class _DoorReaderPageState extends State<DoorReaderPage>
    with WidgetsBindingObserver {
  DoorAttempt? _attempt;
  DoorState _state = DoorState.checking;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  Future<void> _begin() async {
    if (!mounted || _closed) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) {
      _cancel();
      return;
    }
    try {
      final attempt = _attempt = widget.createAttempt?.call() ?? DoorUnlocker();
      await attempt.start(_show);
    } catch (_) {
      _attempt?.cancel();
      _show(DoorState.unavailable);
    }
  }

  void _show(DoorState state) {
    if (mounted && !_closed) setState(() => _state = state);
  }

  void _cancel() {
    if (_closed) return;
    if (_state == DoorState.ready || _state == DoorState.checking) {
      _show(DoorState.canceled);
    }
    _closed = true;
    _attempt?.cancel();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  @override
  void dispose() {
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    _attempt?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) _cancel();
    },
    child: DoorReaderPreview(state: _state),
  );
}
