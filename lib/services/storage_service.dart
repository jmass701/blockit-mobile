/// StorageService — file-based persistence of config.json / blocklist.json /
/// state.json in the app documents directory (via path_provider), NOT
/// shared_preferences, so the data stays easy to inspect/back up.
///
/// IMPORTANT: the Kotlin AccessibilityService and VpnService read these SAME
/// three files directly (see JsonState.kt), so the on-disk key names here
/// must stay in lock-step with that Kotlin code.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/app_config.dart';
import '../models/blocked_item.dart';
import '../models/unlock_state.dart';

class Blocklist {
  final List<BlockedItem> apps; // blocked_processes
  final List<BlockedItem> sites; // blocked_domains

  Blocklist({List<BlockedItem>? apps, List<BlockedItem>? sites})
      : apps = apps ?? [],
        sites = sites ?? [];

  List<BlockedItem> get all => [...apps, ...sites];
}

class StorageService {
  StorageService._();
  static final StorageService instance = StorageService._();

  Directory? _dir;

  /// Resolves to the same directory the Kotlin side reads from:
  /// context.getDir("app_flutter", MODE_PRIVATE), which is exactly what
  /// path_provider's getApplicationDocumentsDirectory() returns on Android.
  Future<Directory> _documentsDir() async {
    return _dir ??= await getApplicationDocumentsDirectory();
  }

  Future<File> _file(String name) async {
    final dir = await _documentsDir();
    return File('${dir.path}/$name');
  }

  Future<Map<String, dynamic>> _readJson(String name) async {
    final f = await _file(name);
    if (!await f.exists()) return {};
    try {
      final text = await f.readAsString();
      if (text.trim().isEmpty) return {};
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeJson(String name, Map<String, dynamic> data) async {
    final f = await _file(name);
    // Pretty-print with 2-space indent to match save_json(indent=2).
    await f.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }

  // ---- config.json ----------------------------------------------------------

  Future<AppConfig> loadConfig() async =>
      AppConfig.fromJson(await _readJson('config.json'));

  Future<void> saveConfig(AppConfig cfg) async =>
      _writeJson('config.json', cfg.toJson());

  // ---- blocklist.json -------------------------------------------------------

  Future<Blocklist> loadBlocklist() async {
    final json = await _readJson('blocklist.json');
    final procs = (json['blocked_processes'] as List?) ?? const [];
    final domains = (json['blocked_domains'] as List?) ?? const [];
    return Blocklist(
      apps: procs.map((e) => BlockedItem.fromJson(ItemKind.app, e)).toList(),
      sites:
          domains.map((e) => BlockedItem.fromJson(ItemKind.site, e)).toList(),
    );
  }

  Future<void> saveBlocklist(Blocklist bl) async {
    await _writeJson('blocklist.json', {
      'blocked_processes': bl.apps.map((e) => e.toJson()).toList(),
      'blocked_domains': bl.sites.map((e) => e.toJson()).toList(),
    });
  }

  /// Ported from blocker_common.add_blocklist_item(): tightening a restriction,
  /// so it applies immediately with no approval. Returns true if actually added.
  Future<bool> addBlocklistItem(BlockedItem item) async {
    final bl = await loadBlocklist();
    final list = item.kind == ItemKind.app ? bl.apps : bl.sites;
    if (item.target.trim().isEmpty) return false;
    if (list.any((e) => e.key == item.key)) return false;
    list.add(item);
    await saveBlocklist(bl);
    return true;
  }

  // ---- state.json -----------------------------------------------------------

  Future<UnlockState> loadState() async {
    final json = await _readJson('state.json');

    final unlocks = <String, UnlockInfo>{};
    final rawUnlocks = json['unlocks'];
    if (rawUnlocks is Map) {
      rawUnlocks.forEach((k, v) {
        if (v is Map) {
          unlocks[k.toString()] =
              UnlockInfo.fromJson(Map<String, dynamic>.from(v));
        }
      });
    }

    return UnlockState(unlocks: unlocks);
  }

  Future<void> saveState(UnlockState state) async {
    await _writeJson('state.json', {
      'unlocks': state.unlocks.map((k, v) => MapEntry(k, v.toJson())),
    });
  }
}
