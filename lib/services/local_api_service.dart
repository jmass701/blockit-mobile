/// LocalApiService — the app's local "service layer". There is no backend
/// and no partner-approval pipeline: every action here applies immediately.
/// Everyday unlocking is gated by the puzzle gauntlet (PuzzleGameScreen) or
/// the optional in-person PIN; blocklist changes and the content filter
/// toggle apply right away with no approval step of any kind.
library;

import '../models/app_config.dart';
import '../models/blocked_item.dart';
import 'block_engine_service.dart';
import 'native_bridge.dart';
import 'pin_service.dart';
import 'storage_service.dart';

/// Result of an action, mirroring {ok, immediate, added, error}.
class ApiResult {
  final bool ok;
  final bool immediate;
  final bool added;
  final String? error;

  const ApiResult({
    required this.ok,
    this.immediate = false,
    this.added = false,
    this.error,
  });

  factory ApiResult.error(String message) =>
      ApiResult(ok: false, error: message);
}

/// One item's status.
class ItemStatus {
  final BlockedItem item;
  final bool locked;
  final DateTime? unlockedUntil;
  final bool unlockedIndefinitely;

  const ItemStatus({
    required this.item,
    required this.locked,
    this.unlockedUntil,
    this.unlockedIndefinitely = false,
  });
}

class StatusSnapshot {
  final List<ItemStatus> items;
  const StatusSnapshot({required this.items});
}

class LocalApiService {
  LocalApiService._();
  static final LocalApiService instance = LocalApiService._();

  final StorageService _storage = StorageService.instance;
  final BlockEngineService _engine = BlockEngineService.instance;

  Future<StatusSnapshot> status() async {
    final state = await _storage.loadState();
    final bl = await _storage.loadBlocklist();
    ItemStatus toStatus(BlockedItem it) {
      final info = state.unlocks[it.key];
      return ItemStatus(
        item: it,
        locked: !state.isItemUnlocked(it.key),
        unlockedUntil: info?.unlockedUntil,
        unlockedIndefinitely: info?.unlockedIndefinitely ?? false,
      );
    }

    return StatusSnapshot(
      items: [...bl.apps.map(toStatus), ...bl.sites.map(toStatus)],
    );
  }

  /// Locks just [item] if given, otherwise locks everything. Tightening a
  /// restriction, so it's always immediate.
  Future<ApiResult> lockNow({BlockedItem? item}) async {
    final state = await _storage.loadState();
    if (item != null) {
      state.lockItemNow(item.key);
    } else {
      state.lockAllNow();
    }
    await _storage.saveState(state);
    await NativeBridge.instance.notifyStateChanged();
    return const ApiResult(ok: true);
  }

  /// Adds an item to the blocklist. Tightening a restriction, so immediate.
  Future<ApiResult> addToBlocklist(BlockedItem item) async {
    final added = await _storage.addBlocklistItem(item);
    await NativeBridge.instance.notifyStateChanged();
    return ApiResult(ok: true, immediate: true, added: added);
  }

  /// Removes an item from the blocklist, and clears any unlock record for
  /// it. Applies immediately — there's no approval step for anything any
  /// more.
  Future<ApiResult> removeFromBlocklist(BlockedItem item) async {
    final bl = await _storage.loadBlocklist();
    if (item.kind == ItemKind.app) {
      bl.apps.removeWhere((a) => a.key == item.key);
    } else {
      bl.sites.removeWhere((s) => s.key == item.key);
    }
    await _storage.saveBlocklist(bl);

    final state = await _storage.loadState();
    state.unlocks.remove(item.key);
    await _storage.saveState(state);

    await NativeBridge.instance.notifyStateChanged();
    return const ApiResult(ok: true, immediate: true);
  }

  /// GET-equivalent for Settings.
  Future<AppConfig> getSettings() => _storage.loadConfig();

  /// Saves the puzzle-gauntlet settings (how many rounds, how hard) that
  /// gate everyday unlocking — see PuzzleGameScreen.
  Future<ApiResult> savePuzzleSettings({
    required int count,
    required String difficulty,
  }) async {
    if (count < 1 || count > 10) {
      return ApiResult.error('Number of puzzles must be between 1 and 10.');
    }
    const validDifficulties = {'easy', 'medium', 'hard'};
    if (!validDifficulties.contains(difficulty)) {
      return ApiResult.error('Unknown difficulty.');
    }
    final cfg = await _storage.loadConfig();
    await _storage.saveConfig(
        cfg.copyWith(puzzleCount: count, puzzleDifficulty: difficulty));
    return const ApiResult(ok: true, immediate: true);
  }

  /// Turns the strict adult-content filter on or off. Both directions apply
  /// immediately — the native VPN service picks up the change on its next
  /// ~3s refresh (see BlockVpnService.kt).
  Future<ApiResult> setContentFilter(bool enabled) async {
    final cfg = await _storage.loadConfig();
    if (cfg.adultContentFilterEnabled == enabled) {
      return ApiResult(ok: true, immediate: true, added: false);
    }
    cfg.adultContentFilterEnabled = enabled;
    await _storage.saveConfig(cfg);
    await NativeBridge.instance.notifyStateChanged();
    return ApiResult(ok: true, immediate: true, added: true);
  }

  // ---- In-person PIN ------------------------------------------------------

  static final RegExp _pinFormat = RegExp(r'^\d{4,8}$');

  /// Sets (or changes) the in-person PIN. Only the salted hash is persisted
  /// (see PinService/AppConfig.inPersonPinHash) — the PIN itself never
  /// touches disk.
  ///
  /// First-time setup (no PIN configured yet) applies immediately. But
  /// CHANGING an already-configured PIN requires supplying [currentPin]
  /// matching the one on file — otherwise anyone who picks up the phone
  /// could just reset it in Settings and bypass locks going forward.
  Future<ApiResult> setInPersonPin(String pin, {String? currentPin}) async {
    final digits = pin.trim();
    if (!_pinFormat.hasMatch(digits)) {
      return ApiResult.error('PIN must be 4-8 digits.');
    }
    final cfg = await _storage.loadConfig();
    if (cfg.hasInPersonPin) {
      final supplied = (currentPin ?? '').trim();
      if (supplied.isEmpty) {
        return ApiResult.error('Enter your current PIN to change it.');
      }
      final hash = PinService.hashPin(supplied, cfg.inPersonPinSalt);
      if (hash != cfg.inPersonPinHash) {
        return ApiResult.error('Current PIN is incorrect.');
      }
    }
    final salt = PinService.generateSalt();
    cfg.inPersonPinHash = PinService.hashPin(digits, salt);
    cfg.inPersonPinSalt = salt;
    await _storage.saveConfig(cfg);
    return const ApiResult(ok: true, immediate: true);
  }

  /// Removes the in-person PIN — after this, unlockWithPin() always fails.
  /// Requires the current PIN, same reasoning as setInPersonPin above.
  Future<ApiResult> removeInPersonPin(String currentPin) async {
    final cfg = await _storage.loadConfig();
    if (!cfg.hasInPersonPin) {
      return const ApiResult(ok: true, immediate: true);
    }
    final hash = PinService.hashPin(currentPin.trim(), cfg.inPersonPinSalt);
    if (hash != cfg.inPersonPinHash) {
      return ApiResult.error('Current PIN is incorrect.');
    }
    cfg.inPersonPinHash = '';
    cfg.inPersonPinSalt = '';
    await _storage.saveConfig(cfg);
    return const ApiResult(ok: true, immediate: true);
  }

  /// Unlocks [item] right away if [pin] matches the configured in-person
  /// PIN — a shortcut past the puzzle gauntlet for when you don't feel like
  /// playing it (e.g. you're the one unlocking your own phone).
  Future<ApiResult> unlockWithPin(
    BlockedItem item,
    String pin, {
    String duration = '30',
  }) async {
    final cfg = await _storage.loadConfig();
    if (!cfg.hasInPersonPin) {
      return ApiResult.error('No in-person PIN is set up yet — add one in '
          'Settings first.');
    }
    final hash = PinService.hashPin(pin.trim(), cfg.inPersonPinSalt);
    if (hash != cfg.inPersonPinHash) {
      return ApiResult.error('Incorrect PIN.');
    }
    await _engine.applyDirectUnlock(item, duration);
    return const ApiResult(ok: true, immediate: true);
  }

  // ---- Puzzle unlock --------------------------------------------------------

  /// Unlocks [item] immediately once the puzzle gauntlet (see
  /// PuzzleGameScreen) has been solved in full — the normal, everyday way to
  /// unlock something.
  Future<ApiResult> unlockWithPuzzle(BlockedItem item, String duration) async {
    await _engine.applyDirectUnlock(item, duration);
    return const ApiResult(ok: true, immediate: true);
  }
}
