/// BlockEngineService — the small bit of Dart-side bookkeeping behind
/// unlocking. There is no email/approval pipeline any more: enforcement
/// itself lives natively (BlockAccessibilityService / BlockVpnService read
/// blocklist.json / state.json directly — see JsonState.kt), and the only
/// thing this service does from Dart is write a fresh unlock into state.json
/// and notify native side to re-read it, immediately after either the puzzle
/// gauntlet or the in-person PIN succeeds.
///
/// start()/stop() just toggle the native foreground service that keeps the
/// process alive in the background (EngineForegroundService.kt) — there's no
/// periodic polling loop to run any more.
library;

import 'dart:async';

import '../models/blocked_item.dart';
import '../models/unlock_state.dart';
import 'native_bridge.dart';
import 'storage_service.dart';

class BlockEngineService {
  BlockEngineService._();
  static final BlockEngineService instance = BlockEngineService._();

  final StorageService _storage = StorageService.instance;

  bool _running = false;

  /// Broadcast so UIs can refresh whenever an unlock mutates state.
  final StreamController<void> _changes = StreamController<void>.broadcast();
  Stream<void> get onChanged => _changes.stream;

  bool get isRunning => _running;

  /// Spins up the native foreground service so the process survives
  /// backgrounding (app/site blocking enforcement itself is native and
  /// doesn't depend on this Dart engine being alive either way).
  Future<void> start() async {
    if (_running) return;
    await NativeBridge.instance.startEngine();
    _running = true;
  }

  Future<void> stop() async {
    if (!_running) return;
    await NativeBridge.instance.stopEngine();
    _running = false;
  }

  /// Applies an unlock immediately. Used by both the in-person PIN flow
  /// (LocalApiService.unlockWithPin) and the everyday puzzle-gauntlet flow
  /// (LocalApiService.unlockWithPuzzle) — both just write the same
  /// state.json shape, so enforcement (JsonState.kt) picks it up identically
  /// either way.
  Future<void> applyDirectUnlock(BlockedItem item, String duration) async {
    final state = await _storage.loadState();
    if (duration == 'indefinite') {
      state.unlocks[item.key] =
          const UnlockInfo(unlockedUntil: null, unlockedIndefinitely: true);
    } else {
      final until =
          DateTime.now().add(Duration(minutes: int.parse(duration)));
      state.unlocks[item.key] =
          UnlockInfo(unlockedUntil: until, unlockedIndefinitely: false);
    }
    await _storage.saveState(state);
    _changes.add(null);
    await NativeBridge.instance.notifyStateChanged();
  }
}
