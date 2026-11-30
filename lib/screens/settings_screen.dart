/// SettingsScreen — the Flutter counterpart of the web dashboard's #settingsModal.
///   * Collapsible Gmail account section (tap the label to expand; auto-expanded
///     when the account isn't set up yet — matches setGmailFieldsOpen()).
///   * Approval Partners list showing existing partners plus the pending states:
///       - "Awaiting approval"  (partner_add — first partner hasn't approved)
///       - "Invite sent"        (partner_invite — invitee hasn't accepted)
///       - "Removal pending"    (partner_remove)
///     add/remove wired to the two-stage flow in LocalApiService.
///   * A close (X) affordance (the AppBar back button here).
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/pending_request.dart';
import '../services/local_api_service.dart';
import '../services/native_bridge.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final LocalApiService _api = LocalApiService.instance;

  final _gmailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _partnerController = TextEditingController();
  final _smsGatewayController = TextEditingController();
  final _pinController = TextEditingController();
  final _pinConfirmController = TextEditingController();
  final _currentPinController = TextEditingController();
  late final TapGestureRecognizer _appPasswordsLinkRecognizer =
      TapGestureRecognizer()..onTap = _openAppPasswordsPage;

  bool _gmailOpen = false;
  bool _obscurePassword = true;

  List<String> _partners = [];
  List<String> _pendingRemovals = [];
  List<String> _pendingAdds = [];
  List<String> _pendingInvites = [];
  List<String> _smsGateways = [];
  bool _contentFilterEnabled = false;
  bool _contentFilterDisablePending = false;
  bool _hasPin = false;
  bool _pinOpen = false;
  bool _obscurePin = true;
  int _puzzleCount = 3;
  String _puzzleDifficulty = 'medium';
  bool _puzzleOpen = false;
  String? _error;
  bool _loading = true;

  // Debug log — on-device diagnostics for the accessibility/VPN enforcement
  // services, since their whole point is running without the Flutter engine
  // being alive, so in-app print()/breakpoints can't see them.
  bool _debugOpen = false;
  String _debugLog = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cfg = await _api.getSettings();
    final snap = await _api.status();
    final pending = snap.pendingRequests
        .where((r) => r.status == RequestStatus.pending)
        .toList();
    setState(() {
      _gmailController.text = cfg.gmailAddress;
      _passwordController.text = cfg.gmailAppPassword;
      _partners = cfg.approverEmails;
      _pendingRemovals = _detailsOf(pending, RequestType.partnerRemove);
      _pendingAdds = _detailsOf(pending, RequestType.partnerAdd);
      _pendingInvites = _detailsOf(pending, RequestType.partnerInvite);
      _smsGateways = cfg.tamperAlertSmsGateways;
      _contentFilterEnabled = cfg.adultContentFilterEnabled;
      _contentFilterDisablePending = pending
          .any((r) => r.type == RequestType.contentFilterDisable);
      _hasPin = cfg.hasInPersonPin;
      _puzzleCount = cfg.puzzleCount;
      _puzzleDifficulty = cfg.puzzleDifficulty;
      // Auto-expand the Gmail section when it isn't configured yet.
      _gmailOpen =
          cfg.gmailAddress.isEmpty || cfg.gmailAppPassword.isEmpty;
      _loading = false;
    });
  }

  List<String> _detailsOf(List<PendingRequest> reqs, RequestType type) =>
      reqs.where((r) => r.type == type).map((r) => r.detail).toList();

  Future<void> _openAppPasswordsPage() async {
    final uri = Uri.parse('https://myaccount.google.com/apppasswords');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      _toast(
          'Could not open the link — visit myaccount.google.com/apppasswords '
          'in your browser.',
          error: true);
    }
  }

  Future<void> _refreshDebugLog() async {
    final log = await NativeBridge.instance.getDebugLog();
    if (mounted) setState(() => _debugLog = log);
  }

  Future<void> _clearDebugLog() async {
    await NativeBridge.instance.clearDebugLog();
    await _refreshDebugLog();
  }

  @override
  void dispose() {
    _gmailController.dispose();
    _passwordController.dispose();
    _partnerController.dispose();
    _smsGatewayController.dispose();
    _pinController.dispose();
    _pinConfirmController.dispose();
    _currentPinController.dispose();
    _appPasswordsLinkRecognizer.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.red : AppColors.ink,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _save() async {
    setState(() => _error = null);
    final res = await _api.saveSettings(
      gmailAddress: _gmailController.text,
      gmailAppPassword: _passwordController.text,
    );
    if (res.ok) {
      _toast('Settings saved');
      await _load();
    } else {
      setState(() => _error = res.error);
    }
  }

  Future<void> _addPartner() async {
    final email = _partnerController.text.trim();
    if (email.isEmpty) return;
    final res = await _api.partnersAdd(email);
    if (res.ok && res.immediate) {
      _partnerController.clear();
      _toast(res.added
          ? 'Added "$email" as a partner'
          : '"$email" is already a partner');
    } else if (res.ok && res.requestId != null) {
      _partnerController.clear();
      _toast('Request #${res.requestId} sent — needs the first '
          "partner's approval");
    } else {
      _toast(res.error ?? 'Could not add partner', error: true);
    }
    await _load();
  }

  Future<void> _removePartner(String email) async {
    final res = await _api.partnersRemove(email);
    if (res.ok) {
      _toast('Request #${res.requestId} sent — removing "$email" needs '
          "the first partner's approval");
    } else {
      _toast(res.error ?? 'Could not request removal', error: true);
    }
    await _load();
  }

  Future<void> _addSmsGateway() async {
    final addr = _smsGatewayController.text.trim();
    if (addr.isEmpty) return;
    final res = await _api.smsGatewaysAdd(addr);
    if (res.ok) {
      _smsGatewayController.clear();
      _toast(res.added ? 'Added "$addr"' : '"$addr" is already added');
    } else {
      _toast(res.error ?? 'Could not add that address', error: true);
    }
    await _load();
  }

  Future<void> _removeSmsGateway(String addr) async {
    await _api.smsGatewaysRemove(addr);
    _toast('Removed "$addr"');
    await _load();
  }

  Future<void> _toggleContentFilter(bool value) async {
    final res = value
        ? await _api.contentFilterEnable()
        : await _api.contentFilterDisable();
    if (res.ok && res.immediate) {
      _toast(value ? 'Strict content filter turned on' : 'Turned off');
    } else if (res.ok && res.requestId != null) {
      _toast('Request #${res.requestId} sent — turning it off needs '
          "the first partner's approval");
    } else {
      _toast(res.error ?? 'Could not update the content filter', error: true);
    }
    await _load();
  }

  Future<void> _savePin() async {
    final pin = _pinController.text.trim();
    final confirm = _pinConfirmController.text.trim();
    if (pin != confirm) {
      _toast('PINs don\'t match', error: true);
      return;
    }
    if (_hasPin && _currentPinController.text.trim().isEmpty) {
      _toast('Enter your current PIN to change it', error: true);
      return;
    }
    final res = await _api.setInPersonPin(
      pin,
      currentPin: _hasPin ? _currentPinController.text.trim() : null,
    );
    if (res.ok) {
      _pinController.clear();
      _pinConfirmController.clear();
      _currentPinController.clear();
      _toast(_hasPin ? 'PIN changed' : 'In-person PIN set up');
    } else {
      _toast(res.error ?? 'Could not save the PIN', error: true);
    }
    await _load();
  }

  Future<void> _removePin() async {
    final current = _currentPinController.text.trim();
    if (current.isEmpty) {
      _toast('Enter your current PIN to remove it', error: true);
      return;
    }
    final res = await _api.removeInPersonPin(current);
    if (res.ok) {
      _pinController.clear();
      _pinConfirmController.clear();
      _currentPinController.clear();
      _toast('In-person PIN removed');
    } else {
      _toast(res.error ?? 'Could not remove the PIN', error: true);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
          body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        leading: IconButton(
          icon: const Icon(Icons.close, color: AppColors.gray500),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Who BlockIT emails for approval.',
              style: TextStyle(fontSize: 14, color: AppColors.gray500)),
          const SizedBox(height: 16),
          _gmailSection(),
          const Divider(height: 40, color: AppColors.gray200),
          _partnerSection(),
          const Divider(height: 40, color: AppColors.gray200),
          _smsGatewaySection(),
          const Divider(height: 40, color: AppColors.gray200),
          _contentFilterSection(),
          const Divider(height: 40, color: AppColors.gray200),
          _pinSection(),
          const Divider(height: 40, color: AppColors.gray200),
          _puzzleSection(),
          const Divider(height: 40, color: AppColors.gray200),
          _debugLogSection(),
        ],
      ),
    );
  }

  Widget _debugLogSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () {
            setState(() => _debugOpen = !_debugOpen);
            if (_debugOpen) _refreshDebugLog();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text('DEBUG LOG', style: AppTheme.sectionLabel()),
                ),
                Icon(_debugOpen ? Icons.expand_less : Icons.expand_more,
                    size: 20, color: AppColors.gray500),
              ],
            ),
          ),
        ),
        if (_debugOpen) ...[
          const SizedBox(height: 10),
          const Text(
            'Raw record of what the app-blocking and site-blocking services '
            'have actually done on this device — useful for figuring out why '
            'something did or didn\'t get blocked/alerted. Tap Refresh after '
            'trying to open a blocked app or toggling Accessibility off.',
            style: TextStyle(
                fontSize: 12, color: AppColors.gray500, height: 1.5),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton(
                  onPressed: _refreshDebugLog, child: const Text('Refresh')),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _clearDebugLog,
                style: TextButton.styleFrom(foregroundColor: AppColors.red),
                child: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              border: Border.all(color: AppColors.gray200),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: SelectableText(
              _debugLog.isEmpty
                  ? 'Tap Refresh to load the log.'
                  : _debugLog,
              style: const TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: Color(0xFF374151)),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Long-press the text above to select all, then copy it to share.',
            style: TextStyle(fontSize: 11, color: AppColors.gray500),
          ),
        ],
      ],
    );
  }

  Widget _gmailSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _gmailOpen = !_gmailOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'GMAIL ACCOUNT BLOCKIT SENDS/CHECKS MAIL FROM',
                    style: AppTheme.sectionLabel(),
                  ),
                ),
                Icon(_gmailOpen ? Icons.expand_less : Icons.expand_more,
                    size: 20, color: AppColors.gray500),
              ],
            ),
          ),
        ),
        if (_gmailOpen) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _gmailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(hintText: 'you@gmail.com'),
          ),
          const SizedBox(height: 12),
          Text('GMAIL APP PASSWORD', style: AppTheme.sectionLabel()),
          const SizedBox(height: 6),
          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            decoration: InputDecoration(
              hintText: '16 characters, no spaces',
              suffixIcon: TextButton(
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                child: Text(_obscurePassword ? 'Show' : 'Hide'),
              ),
            ),
          ),
          const SizedBox(height: 8),
          RichText(
            text: TextSpan(
              style: const TextStyle(fontSize: 12, color: AppColors.gray500),
              children: [
                const TextSpan(
                    text: 'Not your normal Gmail password — generate one '
                        'at '),
                TextSpan(
                  text: 'myaccount.google.com/apppasswords',
                  style: const TextStyle(
                      color: AppColors.teal,
                      decoration: TextDecoration.underline,
                      fontWeight: FontWeight.w600),
                  recognizer: _appPasswordsLinkRecognizer,
                ),
                const TextSpan(text: ' (needs 2-Step Verification on first).'),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style: const TextStyle(fontSize: 13, color: AppColors.red)),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _save,
              style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12)),
              child: const Text('Save'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _partnerSection() {
    final rows = <Widget>[];
    for (final email in _partners) {
      final removalPending = _pendingRemovals.contains(email);
      rows.add(_partnerRow(
        email,
        trailing: removalPending
            ? _pendingLabel('Removal pending')
            : TextButton(
                onPressed: () => _removePartner(email),
                style: TextButton.styleFrom(
                    foregroundColor: AppColors.red,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 0),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                child: const Text('Remove',
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
              ),
      ));
    }
    for (final email in _pendingAdds) {
      rows.add(_partnerRow(email,
          trailing: _pendingLabel('Awaiting approval')));
    }
    for (final email in _pendingInvites) {
      rows.add(_partnerRow(email, trailing: _pendingLabel('Invite sent')));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('APPROVAL PARTNERS', style: AppTheme.sectionLabel()),
        const SizedBox(height: 10),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text('No partners yet — add one below.',
                style: TextStyle(color: AppColors.gray500)),
          )
        else
          ...rows,
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _partnerController,
                keyboardType: TextInputType.emailAddress,
                decoration:
                    const InputDecoration(hintText: "add a partner's email"),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _addPartner, child: const Text('Add')),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Any partner can approve an unlock or blocklist change — any one '
          'reply is enough. Adding or removing a partner is different: only '
          'the first approval partner can approve those, and there must always '
          'be at least one partner. Adding someone new is two steps — the '
          'first partner approves, then the new person gets their own invite '
          'email and has to accept it themselves. (The very first partner you '
          'add goes through instantly.)',
          style: TextStyle(
              fontSize: 12, color: AppColors.gray500, height: 1.5),
        ),
      ],
    );
  }

  Widget _smsGatewaySection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('TEXT ALERTS (OPTIONAL)', style: AppTheme.sectionLabel()),
        const SizedBox(height: 10),
        if (_smsGateways.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text('No text-alert addresses yet.',
                style: TextStyle(color: AppColors.gray500)),
          )
        else
          for (final addr in _smsGateways)
            _partnerRow(
              addr,
              trailing: TextButton(
                onPressed: () => _removeSmsGateway(addr),
                style: TextButton.styleFrom(
                    foregroundColor: AppColors.red,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 0),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                child: const Text('Remove',
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _smsGatewayController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                    hintText: 'e.g. 5551234567@vtext.com'),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
                onPressed: _addSmsGateway, child: const Text('Add')),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          "Tamper alerts (uninstall attempt, blocking turned off) also get "
          "sent here as a text, via your carrier's email-to-SMS gateway — "
          "find yours by searching \"[your carrier] email to text\". "
          "Regular unlock/blocklist approval emails are NOT duplicated "
          "here, only tamper alerts. Not all carriers support this (AT&T "
          "notably doesn't).",
          style: TextStyle(
              fontSize: 12, color: AppColors.gray500, height: 1.5),
        ),
      ],
    );
  }

  Widget _contentFilterSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('STRICT CONTENT FILTER', style: AppTheme.sectionLabel()),
            ),
            if (_contentFilterDisablePending)
              _pendingLabel('Turn-off pending')
            else
              Switch(
                value: _contentFilterEnabled,
                onChanged: _toggleContentFilter,
                activeColor: AppColors.teal,
              ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'When on, all web browsing is routed through a content-filtering '
          'DNS resolver that automatically blocks pornography and other '
          'adult sites — no need to add them to the blocklist yourself. '
          'Turning it on applies immediately; turning it off needs your '
          "first approval partner's OK, same as removing a blocked site.",
          style: TextStyle(
              fontSize: 12, color: AppColors.gray500, height: 1.5),
        ),
      ],
    );
  }

  Widget _pinSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _pinOpen = !_pinOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text('IN-PERSON PIN', style: AppTheme.sectionLabel()),
                ),
                if (_hasPin) ...[
                  _pendingLabel('PIN set'),
                  const SizedBox(width: 8),
                ],
                Icon(_pinOpen ? Icons.expand_less : Icons.expand_more,
                    size: 20, color: AppColors.gray500),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'A quick numeric PIN for unlocking a blocked app or site in person '
          '— e.g. handing your partner the phone — instead of emailing for '
          'approval. Using the PIN ALWAYS sends a tamper alert to your '
          "approval partner(s) the moment it's used, so it can never bypass "
          'blocking quietly. Changing or removing the PIN here also always '
          'sends a tamper alert, and requires the current PIN — so it '
          "can't be swapped out quietly either.",
          style: TextStyle(
              fontSize: 12, color: AppColors.gray500, height: 1.5),
        ),
        if (_pinOpen) ...[
          const SizedBox(height: 12),
          if (_hasPin) ...[
            TextField(
              controller: _currentPinController,
              obscureText: _obscurePin,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(hintText: 'Current PIN'),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _pinController,
            obscureText: _obscurePin,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              hintText: _hasPin ? 'New 4-8 digit PIN' : '4-8 digit PIN',
              suffixIcon: TextButton(
                onPressed: () => setState(() => _obscurePin = !_obscurePin),
                child: Text(_obscurePin ? 'Show' : 'Hide'),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _pinConfirmController,
            obscureText: _obscurePin,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(hintText: 'Confirm PIN'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _savePin,
                  style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12)),
                  child: Text(_hasPin ? 'Change PIN' : 'Set PIN'),
                ),
              ),
              if (_hasPin) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _removePin,
                  style: TextButton.styleFrom(foregroundColor: AppColors.red),
                  child: const Text('Remove'),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _savePuzzleSettings({int? count, String? difficulty}) async {
    final newCount = count ?? _puzzleCount;
    final newDifficulty = difficulty ?? _puzzleDifficulty;
    final res = await _api.savePuzzleSettings(
        count: newCount, difficulty: newDifficulty);
    if (res.ok) {
      setState(() {
        _puzzleCount = newCount;
        _puzzleDifficulty = newDifficulty;
      });
    } else {
      _toast(res.error ?? 'Could not save puzzle settings', error: true);
    }
  }

  Widget _puzzleSection() {
    const difficulties = ['easy', 'medium', 'hard'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _puzzleOpen = !_puzzleOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child:
                      Text('UNLOCK PUZZLES', style: AppTheme.sectionLabel()),
                ),
                Icon(_puzzleOpen ? Icons.expand_less : Icons.expand_more,
                    size: 20, color: AppColors.gray500),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Instead of emailing a partner for approval, unlocking a blocked '
          'app or site now means solving a short memory game this many '
          'times in a row, at this difficulty. A wrong answer just restarts '
          'that round — there\'s no penalty, just friction.',
          style: TextStyle(
              fontSize: 12, color: AppColors.gray500, height: 1.5),
        ),
        if (_puzzleOpen) ...[
          const SizedBox(height: 14),
          Text('Puzzles in a row: $_puzzleCount',
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(
            children: [
              _stepperButton(Icons.remove, () {
                if (_puzzleCount > 1) {
                  _savePuzzleSettings(count: _puzzleCount - 1);
                }
              }),
              const SizedBox(width: 12),
              Text('$_puzzleCount',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
              _stepperButton(Icons.add, () {
                if (_puzzleCount < 10) {
                  _savePuzzleSettings(count: _puzzleCount + 1);
                }
              }),
            ],
          ),
          const SizedBox(height: 16),
          const Text('Difficulty',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(
            children: difficulties.map((d) {
              final selected = d == _puzzleDifficulty;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    onTap: () => _savePuzzleSettings(difficulty: d),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected ? AppColors.teal : AppColors.gray100,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Text(
                        d[0].toUpperCase() + d.substring(1),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: selected ? Colors.white : AppColors.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  Widget _stepperButton(IconData icon, VoidCallback onTap) {
    return Material(
      color: AppColors.gray100,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, size: 18, color: AppColors.ink),
        ),
      ),
    );
  }

  Widget _partnerRow(String email, {required Widget trailing}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        border: Border.all(color: AppColors.gray200),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(email,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );
  }

  Widget _pendingLabel(String text) => Text(text,
      style: const TextStyle(
          fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.amber));
}
