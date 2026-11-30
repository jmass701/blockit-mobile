/// LocalApiService — the app's local "service layer", structured to mirror the
/// Windows app's dashboard_server.py REST surface (there's no actual HTTP
/// server; these are just the equivalent methods with matching semantics).
///
/// Route -> method mapping:
///   GET  /api/status          -> status()
///   POST /api/request-unlock  -> requestUnlock()
///   POST /api/lock-now        -> lockNow()
///   POST /api/cancel-request  -> cancelRequest()
///   POST /api/clear-resolved  -> clearResolved()
///   POST /api/request-change  -> requestChange()
///   POST /api/partners/add    -> partnersAdd()   (two-stage flow)
///   POST /api/partners/remove -> partnersRemove()
///   GET/POST /api/settings    -> getSettings()/saveSettings()
///
/// The same "adding tightens (immediate), removing/unlocking loosens (needs
/// approval)" rule from the Windows app is preserved throughout.
library;

import '../models/app_config.dart';
import '../models/blocked_item.dart';
import '../models/pending_request.dart';
import '../models/unlock_state.dart';
import 'block_engine_service.dart';
import 'email_service.dart';
import 'native_bridge.dart';
import 'pin_service.dart';
import 'storage_service.dart';

/// Result of a request-submitting action, mirroring the JSON the dashboard
/// endpoints return ({ok, immediate, added, request_id, error}).
class ApiResult {
  final bool ok;
  final bool immediate;
  final bool added;
  final int? requestId;
  final String? error;

  const ApiResult({
    required this.ok,
    this.immediate = false,
    this.added = false,
    this.requestId,
    this.error,
  });

  factory ApiResult.error(String message) =>
      ApiResult(ok: false, error: message);
}

/// One item's status, mirroring dashboard_server.status()'s item_status().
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
  final List<PendingRequest> pendingRequests;
  final List<String> approverEmails;
  const StatusSnapshot({
    required this.items,
    required this.pendingRequests,
    required this.approverEmails,
  });
}

class LocalApiService {
  LocalApiService._();
  static final LocalApiService instance = LocalApiService._();

  final StorageService _storage = StorageService.instance;
  final EmailService _email = EmailService();
  final BlockEngineService _engine = BlockEngineService.instance;

  /// GET /api/status — also prunes resolved requests, like the Windows route.
  Future<StatusSnapshot> status() async {
    final cfg = await _storage.loadConfig();
    final state = await _storage.loadState();
    var requests = await _storage.loadPendingRequests();

    requests = _storage.pruneResolvedRequests(requests);
    await _storage.saveState(state, requests);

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
      pendingRequests: requests,
      approverEmails: cfg.approverEmails,
    );
  }

  static const Set<String> _validDurations = {'5', '30', '60', 'indefinite'};

  /// POST /api/request-unlock.
  Future<ApiResult> requestUnlock(BlockedItem item, String duration) async {
    if (!_validDurations.contains(duration)) {
      return ApiResult.error('invalid duration');
    }
    final cfg = await _storage.loadConfig();
    if (!cfg.isValid) {
      return ApiResult.error(
          'Finish setting up the Gmail account in Settings first.');
    }
    try {
      final req = await _engine.requestUnlock(cfg, item, duration: duration);
      return ApiResult(ok: true, requestId: req.id);
    } catch (e) {
      return ApiResult.error("Couldn't send the request email: $e");
    }
  }

  /// POST /api/lock-now — with an item, locks just it; without, locks all.
  /// Tightening a restriction, so no approval. Ported from api_lock_now().
  Future<ApiResult> lockNow({BlockedItem? item}) async {
    final state = await _storage.loadState();
    final requests = await _storage.loadPendingRequests();
    if (item != null) {
      state.lockItemNow(item.key);
    } else {
      state.lockAllNow();
    }
    await _storage.saveState(state, requests);
    await NativeBridge.instance.notifyStateChanged();
    return const ApiResult(ok: true);
  }

  /// POST /api/cancel-request — drops one request by id (Cancel or Dismiss).
  Future<ApiResult> cancelRequest(int id) async {
    final state = await _storage.loadState();
    final requests = await _storage.loadPendingRequests();
    final before = requests.length;
    requests.removeWhere((r) => r.id == id);
    await _storage.saveState(state, requests);
    return ApiResult(ok: requests.length < before);
  }

  /// POST /api/clear-resolved — bulk-dismiss resolved; never touches pending.
  Future<int> clearResolved() async {
    final state = await _storage.loadState();
    final requests = await _storage.loadPendingRequests();
    final before = requests.length;
    final kept =
        requests.where((r) => r.status == RequestStatus.pending).toList();
    await _storage.saveState(state, kept);
    return before - kept.length;
  }

  /// POST /api/request-change — add (immediate) or remove (approval) an item.
  /// Ported from request_change().
  Future<ApiResult> requestChange({
    required bool isAdd,
    required BlockedItem item,
  }) async {
    if (isAdd) {
      final added = await _storage.addBlocklistItem(item);
      await NativeBridge.instance.notifyStateChanged();
      return ApiResult(ok: true, immediate: true, added: added);
    }
    final cfg = await _storage.loadConfig();
    if (!cfg.isValid) {
      return ApiResult.error(
          'Finish setting up the Gmail account in Settings first.');
    }
    try {
      final req = await _engine.requestRemove(cfg, item);
      return ApiResult(ok: true, immediate: false, requestId: req.id);
    } catch (e) {
      return ApiResult.error("Couldn't send the request email: $e");
    }
  }

  /// POST /api/partners/add — first-ever partner applies immediately; otherwise
  /// only approver_emails[0] can approve a partner_add. Ported from
  /// add_partner_route().
  Future<ApiResult> partnersAdd(String email) async {
    email = email.trim();
    if (email.isEmpty || !email.contains('@')) {
      return ApiResult.error('Enter a valid email address.');
    }
    final cfg = await _storage.loadConfig();

    if (cfg.approverEmails.contains(email)) {
      return const ApiResult(ok: true, immediate: true, added: false);
    }
    // The very first partner has no one to approve it — apply immediately.
    if (cfg.approverEmails.isEmpty) {
      cfg.approverEmails.add(email);
      await _storage.saveConfig(cfg);
      return const ApiResult(ok: true, immediate: true, added: true);
    }
    if (!cfg.isValid) {
      return ApiResult.error(
          'Finish setting up the Gmail account below before requesting changes.');
    }

    final state = await _storage.loadState();
    final requests = await _storage.loadPendingRequests();
    final reqId = state.takeNextId();
    try {
      final sent = await _email.sendApprovalEmail(
        cfg,
        reqId,
        'Request to add "$email" as a new approval partner. Approve to send '
        "them an invite (they'll still need to accept it themselves before "
        "they're actually added), or deny to leave the partner list unchanged.",
        recipients: [cfg.approverEmails.first],
      );
      requests.add(PendingRequest(
        id: reqId,
        type: RequestType.partnerAdd,
        detail: email,
        sentAt: DateTime.now(),
        messageId: sent.messageId,
        recipients: [cfg.approverEmails.first],
      ));
      await _storage.saveState(state, requests);
      return ApiResult(ok: true, immediate: false, requestId: reqId);
    } catch (e) {
      return ApiResult.error("Couldn't send the request email: $e");
    }
  }

  /// POST /api/partners/remove — goes through approval; needs >= 1 partner left.
  /// Ported from remove_partner_route().
  Future<ApiResult> partnersRemove(String email) async {
    email = email.trim();
    final cfg = await _storage.loadConfig();
    if (!cfg.approverEmails.contains(email)) {
      return ApiResult.error("That's not a current partner.");
    }
    if (cfg.approverEmails.length <= 1) {
      return ApiResult.error(
          "Can't remove your only partner — add another partner first.");
    }
    if (!cfg.isValid) {
      return ApiResult.error(
          'Finish setting up the Gmail account below before requesting changes.');
    }
    final state = await _storage.loadState();
    final requests = await _storage.loadPendingRequests();
    final reqId = state.takeNextId();
    try {
      final sent = await _email.sendApprovalEmail(
        cfg,
        reqId,
        'Request to remove "$email" as an approval partner. Approve to confirm, '
        'or deny to keep them as a partner.',
        recipients: [cfg.approverEmails.first],
      );
      requests.add(PendingRequest(
        id: reqId,
        type: RequestType.partnerRemove,
        detail: email,
        sentAt: DateTime.now(),
        messageId: sent.messageId,
        recipients: [cfg.approverEmails.first],
      ));
      await _storage.saveState(state, requests);
      return ApiResult(ok: true, requestId: reqId);
    } catch (e) {
      return ApiResult.error("Couldn't send the request email: $e");
    }
  }

  /// GET /api/settings.
  Future<AppConfig> getSettings() => _storage.loadConfig();

  /// POST /api/settings — saves ONLY the Gmail account (partners are managed
  /// via partnersAdd/partnersRemove). Ported from save_settings().
  Future<ApiResult> saveSettings({
    required String gmailAddress,
    required String gmailAppPassword,
  }) async {
    final gmail = gmailAddress.trim();
    final pw = gmailAppPassword.trim().replaceAll(' ', '');
    if (gmail.isEmpty || !gmail.contains('@')) {
      return ApiResult.error('Enter a valid Gmail address.');
    }
    if (pw.isEmpty) {
      return ApiResult.error('Enter the Gmail App Password.');
    }
    final cfg = await _storage.loadConfig();
    await _storage.saveConfig(
        cfg.copyWith(gmailAddress: gmail, gmailAppPassword: pw));
    return const ApiResult(ok: true);
  }

  /// Saves the puzzle-gauntlet settings (how many rounds, how hard) that
  /// gate everyday unlocking — see PuzzleGameScreen. No approval needed,
  /// same as the rest of Settings.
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

  /// Adds a carrier email-to-SMS gateway address (e.g. "5551234567@vtext.com")
  /// that tamper alerts also get sent to. No approval needed — unlike partner
  /// changes, this doesn't affect who can approve unlock/blocklist requests.
  Future<ApiResult> smsGatewaysAdd(String address) async {
    final addr = address.trim();
    if (addr.isEmpty || !addr.contains('@')) {
      return ApiResult.error('Enter a valid gateway address, e.g. '
          '5551234567@vtext.com.');
    }
    final cfg = await _storage.loadConfig();
    if (cfg.tamperAlertSmsGateways.contains(addr)) {
      return const ApiResult(ok: true, immediate: true, added: false);
    }
    cfg.tamperAlertSmsGateways.add(addr);
    await _storage.saveConfig(cfg);
    return const ApiResult(ok: true, immediate: true, added: true);
  }

  Future<ApiResult> smsGatewaysRemove(String address) async {
    final cfg = await _storage.loadConfig();
    cfg.tamperAlertSmsGateways.remove(address.trim());
    await _storage.saveConfig(cfg);
    return const ApiResult(ok: true, immediate: true);
  }

  /// Turns ON the strict adult-content filter. Tightening a restriction, so
  /// it applies immediately — no approval needed. The native VPN service
  /// picks up the change on its next ~3s refresh (see BlockVpnService.kt).
  Future<ApiResult> contentFilterEnable() async {
    final cfg = await _storage.loadConfig();
    if (cfg.adultContentFilterEnabled) {
      return const ApiResult(ok: true, immediate: true, added: false);
    }
    cfg.adultContentFilterEnabled = true;
    await _storage.saveConfig(cfg);
    await NativeBridge.instance.notifyStateChanged();
    return const ApiResult(ok: true, immediate: true, added: true);
  }

  /// Turns OFF the strict adult-content filter. Loosening a restriction, so
  /// (like partnersRemove) it goes through the first approval partner —
  /// unless there are no partners configured yet, in which case there's no
  /// one to gate it, so it applies immediately.
  Future<ApiResult> contentFilterDisable() async {
    final cfg = await _storage.loadConfig();
    if (!cfg.adultContentFilterEnabled) {
      return ApiResult.error('The content filter is already off.');
    }
    if (cfg.approverEmails.isEmpty) {
      cfg.adultContentFilterEnabled = false;
      await _storage.saveConfig(cfg);
      await NativeBridge.instance.notifyStateChanged();
      return const ApiResult(ok: true, immediate: true);
    }
    if (!cfg.isValid) {
      return ApiResult.error(
          'Finish setting up the Gmail account below before requesting changes.');
    }
    final state = await _storage.loadState();
    final requests = await _storage.loadPendingRequests();
    final reqId = state.takeNextId();
    try {
      final sent = await _email.sendApprovalEmail(
        cfg,
        reqId,
        'Request to turn OFF the strict adult-content filter. Approve to '
        'confirm, or deny to leave it on.',
        recipients: [cfg.approverEmails.first],
      );
      requests.add(PendingRequest(
        id: reqId,
        type: RequestType.contentFilterDisable,
        detail: 'adult_content_filter',
        sentAt: DateTime.now(),
        messageId: sent.messageId,
        recipients: [cfg.approverEmails.first],
      ));
      await _storage.saveState(state, requests);
      return ApiResult(ok: true, requestId: reqId);
    } catch (e) {
      return ApiResult.error("Couldn't send the request email: $e");
    }
  }

  /// Manually nudges one pending request's approver right now — the "Remind"
  /// button in the Request status list. Automatic reminders also go out on
  /// their own (BlockEngineService.sendReminders, every ~24h a request sits
  /// unresolved) but this lets the user trigger one immediately instead of
  /// waiting, e.g. right after confirming with their partner that a request
  /// email seems to have gone missing.
  Future<ApiResult> sendReminderNow(int requestId) async {
    final cfg = await _storage.loadConfig();
    if (!cfg.isValid) {
      return ApiResult.error(
          'Finish setting up the Gmail account in Settings first.');
    }
    try {
      final sent = await _engine.sendReminderNow(cfg, requestId);
      if (!sent) {
        return ApiResult.error(
            "Couldn't find that request, or it's already resolved.");
      }
      return const ApiResult(ok: true, immediate: true);
    } catch (e) {
      return ApiResult.error("Couldn't send the reminder: $e");
    }
  }

  // ---- In-person PIN ----------------------------------------------------

  static final RegExp _pinFormat = RegExp(r'^\d{4,8}$');

  /// Sets (or changes) the in-person PIN. Only the salted hash is persisted
  /// (see PinService/AppConfig.inPersonPinHash) — the PIN itself never
  /// touches disk.
  ///
  /// First-time setup (no PIN configured yet) applies immediately, same as
  /// the rest of Settings. But CHANGING an already-configured PIN is a
  /// different story: that PIN is itself the thing that's supposed to keep
  /// an in-person bypass from happening silently, so swapping it out is just
  /// as sensitive as using it. To change an existing PIN you must supply
  /// [currentPin] matching the one on file, and a tamper alert is always
  /// sent to the partner(s) the moment the change succeeds — otherwise
  /// someone could just reset the PIN in Settings and bypass locks forever
  /// with no one ever being told.
  Future<ApiResult> setInPersonPin(String pin, {String? currentPin}) async {
    final digits = pin.trim();
    if (!_pinFormat.hasMatch(digits)) {
      return ApiResult.error('PIN must be 4-8 digits.');
    }
    final cfg = await _storage.loadConfig();
    final isChange = cfg.hasInPersonPin;
    if (isChange) {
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
    if (isChange) {
      await NativeBridge.instance.sendTamperAlert(
        'pin_changed',
        detail: 'The in-person PIN was changed in Settings.',
      );
    }
    return const ApiResult(ok: true, immediate: true);
  }

  /// Removes the in-person PIN — after this, unlockWithPin() always fails.
  /// Requires the current PIN (same reasoning as setInPersonPin above), and
  /// always sends a tamper alert on success.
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
    await NativeBridge.instance.sendTamperAlert(
      'pin_changed',
      detail: 'The in-person PIN was removed in Settings.',
    );
    return const ApiResult(ok: true, immediate: true);
  }

  /// Unlocks [item] right away if [pin] matches the configured in-person
  /// PIN, bypassing the usual email-approval request entirely — meant for
  /// when the approval partner is standing right there. Because this skips
  /// approval, a tamper alert is ALWAYS sent to the partner(s) the instant
  /// the PIN is used successfully, so a bypass can never happen silently.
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
    final durationDesc =
        duration == 'indefinite' ? 'until re-locked' : '$duration minutes';
    await NativeBridge.instance.sendTamperAlert(
      'pin_unlock',
      detail: 'In-person PIN used to unlock "${item.name}" '
          '(${item.kind.wire}) for $durationDesc.',
    );
    return const ApiResult(ok: true, immediate: true);
  }

  // ---- Puzzle unlock ------------------------------------------------------

  /// Unlocks [item] immediately once the puzzle gauntlet (see
  /// PuzzleGameScreen) has been solved in full. This is now the normal,
  /// everyday way to unlock something — it replaces the old email-to-partner
  /// approval request. Unlike unlockWithPin, this does NOT send a tamper
  /// alert: solving the puzzles honestly is the expected, designed-for path,
  /// not a bypass of anything.
  Future<ApiResult> unlockWithPuzzle(BlockedItem item, String duration) async {
    await _engine.applyDirectUnlock(item, duration);
    return const ApiResult(ok: true, immediate: true);
  }
}
