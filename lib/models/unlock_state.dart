/// UnlockState — Dart equivalent of state.json's "unlocks" map: which items
/// are currently unlocked, and until when. Each app/site has its OWN
/// independent lock, keyed by item_key() ("kind:target") — unlocking one
/// item never touches another.
library;

/// Per-item unlock record: either unlocked until a wall-clock time, or unlocked
/// indefinitely (until manually re-locked). Absent key == locked (the default).
class UnlockInfo {
  final DateTime? unlockedUntil;
  final bool unlockedIndefinitely;

  const UnlockInfo({this.unlockedUntil, this.unlockedIndefinitely = false});

  factory UnlockInfo.fromJson(Map<String, dynamic> json) => UnlockInfo(
        unlockedUntil: json['unlocked_until'] != null
            ? DateTime.tryParse(json['unlocked_until'].toString())
            : null,
        unlockedIndefinitely: json['unlocked_indefinitely'] == true,
      );

  Map<String, dynamic> toJson() => {
        'unlocked_until': unlockedUntil?.toIso8601String(),
        'unlocked_indefinitely': unlockedIndefinitely,
      };
}

class UnlockState {
  /// item_key -> UnlockInfo
  final Map<String, UnlockInfo> unlocks;

  UnlockState({Map<String, UnlockInfo>? unlocks}) : unlocks = unlocks ?? {};

  bool isItemUnlocked(String key) {
    final info = unlocks[key];
    if (info == null) return false;
    if (info.unlockedIndefinitely) return true;
    final until = info.unlockedUntil;
    if (until == null) return false;
    return DateTime.now().isBefore(until);
  }

  /// Tightening a restriction, so it applies instantly — no gate of any kind.
  void lockItemNow(String key) => unlocks.remove(key);

  void lockAllNow() => unlocks.clear();
}
