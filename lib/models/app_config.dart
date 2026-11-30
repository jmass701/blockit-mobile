/// AppConfig — Dart equivalent of config.json. Now fully self-contained on
/// the device: there is no Gmail account, no approval partners, and no
/// email dependency of any kind. Everyday unlocking is gated by the puzzle
/// gauntlet (see PuzzleGameScreen) or the optional in-person PIN, both
/// configured here; blocklist/content-filter changes apply immediately.
library;

class AppConfig {
  /// "Strict" adult-content filter — when true, the on-device DNS filter
  /// (BlockVpnService.kt) forwards allowed queries to a content-filtering
  /// resolver (CleanBrowsing Family Filter) instead of a plain resolver,
  /// automatically blocking porn/adult sites without maintaining a manual
  /// domain list. Turning it on or off both apply immediately.
  bool adultContentFilterEnabled;

  /// Salted SHA-256 hash of the "in-person PIN" (see PinService) — a quick
  /// numeric PIN that unlocks an item immediately on-device, skipping the
  /// puzzle gauntlet. Empty means no PIN has been set up. The raw PIN is
  /// never stored — only this hash and its salt.
  String inPersonPinHash;

  /// Random salt paired with [inPersonPinHash]; regenerated every time the
  /// PIN is (re)set.
  String inPersonPinSalt;

  /// True once a PIN has actually been configured.
  bool get hasInPersonPin => inPersonPinHash.isNotEmpty;

  /// How many puzzle rounds must be solved in a row to unlock a blocked app
  /// or site — the normal, everyday way to unlock something (see
  /// LocalApiService.unlockWithPuzzle). 1-10.
  int puzzleCount;

  /// Puzzle difficulty: 'easy' | 'medium' | 'hard' — controls sequence
  /// length and flash speed (see PuzzleGameScreen.kPuzzleSpecs).
  String puzzleDifficulty;

  AppConfig({
    this.adultContentFilterEnabled = false,
    this.inPersonPinHash = '',
    this.inPersonPinSalt = '',
    this.puzzleCount = 3,
    this.puzzleDifficulty = 'medium',
  });

  factory AppConfig.fromJson(Map<String, dynamic> json) => AppConfig(
        adultContentFilterEnabled:
            (json['adult_content_filter_enabled'] as bool?) ?? false,
        inPersonPinHash: (json['in_person_pin_hash'] ?? '').toString(),
        inPersonPinSalt: (json['in_person_pin_salt'] ?? '').toString(),
        puzzleCount: (json['puzzle_count'] as num?)?.toInt() ?? 3,
        puzzleDifficulty: (json['puzzle_difficulty'] ?? 'medium').toString(),
      );

  Map<String, dynamic> toJson() => {
        'adult_content_filter_enabled': adultContentFilterEnabled,
        'in_person_pin_hash': inPersonPinHash,
        'in_person_pin_salt': inPersonPinSalt,
        'puzzle_count': puzzleCount,
        'puzzle_difficulty': puzzleDifficulty,
      };

  AppConfig copyWith({
    bool? adultContentFilterEnabled,
    String? inPersonPinHash,
    String? inPersonPinSalt,
    int? puzzleCount,
    String? puzzleDifficulty,
  }) =>
      AppConfig(
        adultContentFilterEnabled:
            adultContentFilterEnabled ?? this.adultContentFilterEnabled,
        inPersonPinHash: inPersonPinHash ?? this.inPersonPinHash,
        inPersonPinSalt: inPersonPinSalt ?? this.inPersonPinSalt,
        puzzleCount: puzzleCount ?? this.puzzleCount,
        puzzleDifficulty: puzzleDifficulty ?? this.puzzleDifficulty,
      );
}
