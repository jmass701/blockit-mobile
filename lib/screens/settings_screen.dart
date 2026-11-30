/// SettingsScreen — app settings. With no partner/approval system, this is
/// now just:
///   * Strict content filter toggle (immediate either way).
///   * In-person PIN (instant-unlock shortcut past the puzzle gauntlet).
///   * Unlock puzzles (count + difficulty) — the everyday unlock gate.
///   * Debug log (on-device diagnostics for the native enforcement services).
///   * A close (X) affordance (the AppBar back button here).
library;

import 'package:flutter/material.dart';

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

  final _pinController = TextEditingController();
  final _pinConfirmController = TextEditingController();
  final _currentPinController = TextEditingController();

  bool _contentFilterEnabled = false;
  bool _hasPin = false;
  bool _pinOpen = false;
  bool _obscurePin = true;
  int _puzzleCount = 3;
  String _puzzleDifficulty = 'medium';
  bool _puzzleOpen = false;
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
    setState(() {
      _contentFilterEnabled = cfg.adultContentFilterEnabled;
      _hasPin = cfg.hasInPersonPin;
      _puzzleCount = cfg.puzzleCount;
      _puzzleDifficulty = cfg.puzzleDifficulty;
      _loading = false;
    });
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
    _pinController.dispose();
    _pinConfirmController.dispose();
    _currentPinController.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.red : AppColors.ink,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _toggleContentFilter(bool value) async {
    final res = await _api.setContentFilter(value);
    if (res.ok) {
      _toast(value ? 'Strict content filter turned on' : 'Turned off');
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

  Widget _contentFilterSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child:
                  Text('STRICT CONTENT FILTER', style: AppTheme.sectionLabel()),
            ),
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
          'Turning it on or off both apply immediately.',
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
          'A quick numeric PIN that unlocks a blocked app or site '
          'immediately, skipping the puzzle gauntlet entirely. Changing or '
          'removing the PIN here requires the current PIN, so it can\'t be '
          'swapped out by whoever happens to pick up the phone.',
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
          'Unlocking a blocked app or site means solving a short memory '
          'game this many times in a row, at this difficulty. A wrong '
          'answer just restarts that round — there\'s no penalty, just '
          'friction.',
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
            'something did or didn\'t get blocked. Tap Refresh after trying '
            'to open a blocked app or toggling Accessibility off.',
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

  Widget _pendingLabel(String text) => Text(text,
      style: const TextStyle(
          fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.amber));
}
