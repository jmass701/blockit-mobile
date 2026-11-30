/// PuzzleGameScreen — the "solve puzzles instead of asking your partner"
/// unlock gate. This REPLACES the old email-approval step for everyday
/// unlocking: instead of waiting on a partner to approve, you play a short
/// memory/attention sequence game [rounds] times in a row — sequence length
/// and flash speed set by [difficulty], both configured in Settings — and
/// the chosen duration unlocks immediately once all rounds are solved.
///
/// This is meant as self-imposed friction (a pause before impulsively
/// opening something), not a security gate: a wrong tap just restarts the
/// current round with a fresh sequence. There's no failure state that locks
/// you out, and no limit on attempts.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class PuzzleSpec {
  final int tileCount;
  final int sequenceLength;
  final Duration flashOn;
  final Duration flashGap;
  const PuzzleSpec({
    required this.tileCount,
    required this.sequenceLength,
    required this.flashOn,
    required this.flashGap,
  });
}

/// Keep in sync with the difficulty labels offered in Settings
/// (AppConfig.puzzleDifficulty: 'easy' | 'medium' | 'hard').
const Map<String, PuzzleSpec> kPuzzleSpecs = {
  'easy': PuzzleSpec(
    tileCount: 4,
    sequenceLength: 3,
    flashOn: Duration(milliseconds: 550),
    flashGap: Duration(milliseconds: 260),
  ),
  'medium': PuzzleSpec(
    tileCount: 6,
    sequenceLength: 4,
    flashOn: Duration(milliseconds: 420),
    flashGap: Duration(milliseconds: 190),
  ),
  'hard': PuzzleSpec(
    tileCount: 9,
    sequenceLength: 6,
    flashOn: Duration(milliseconds: 320),
    flashGap: Duration(milliseconds: 140),
  ),
};

const List<Color> _tileColors = [
  AppColors.teal,
  Color(0xFF3B82F6), // blue
  AppColors.amber,
  Color(0xFF8B5CF6), // violet
  Color(0xFFEC4899), // pink
  AppColors.green,
  AppColors.red,
  Color(0xFF64748B), // slate
  Color(0xFFF97316), // orange
];

class PuzzleGameScreen extends StatefulWidget {
  final String itemName;
  final int rounds;
  final String difficulty;

  const PuzzleGameScreen({
    super.key,
    required this.itemName,
    required this.rounds,
    required this.difficulty,
  });

  /// Pushes the puzzle gauntlet full-screen. Resolves to `true` once all
  /// [rounds] rounds have been solved, or `null` if the user backed out
  /// (tapped the close button) before finishing.
  static Future<bool?> show(
    BuildContext context, {
    required String itemName,
    required int rounds,
    required String difficulty,
  }) {
    return Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PuzzleGameScreen(
        itemName: itemName,
        rounds: rounds,
        difficulty: difficulty,
      ),
    ));
  }

  @override
  State<PuzzleGameScreen> createState() => _PuzzleGameScreenState();
}

class _PuzzleGameScreenState extends State<PuzzleGameScreen> {
  late final PuzzleSpec _spec =
      kPuzzleSpecs[widget.difficulty] ?? kPuzzleSpecs['medium']!;
  final _rand = Random();

  int _round = 1;
  List<int> _sequence = [];
  List<int> _input = [];
  bool _showingSequence = true;
  bool _busy = false;
  int? _highlighted;
  String _status = 'Watch the sequence…';

  @override
  void initState() {
    super.initState();
    _startRound();
  }

  void _startRound() {
    _sequence = List.generate(
        _spec.sequenceLength, (_) => _rand.nextInt(_spec.tileCount));
    _input = [];
    _showingSequence = true;
    _busy = true;
    _status = 'Watch the sequence…';
    _playSequence();
  }

  Future<void> _playSequence() async {
    await Future.delayed(const Duration(milliseconds: 450));
    for (final tile in _sequence) {
      if (!mounted) return;
      setState(() => _highlighted = tile);
      await Future.delayed(_spec.flashOn);
      if (!mounted) return;
      setState(() => _highlighted = null);
      await Future.delayed(_spec.flashGap);
    }
    if (!mounted) return;
    setState(() {
      _showingSequence = false;
      _busy = false;
      _status = 'Your turn — repeat it back';
    });
  }

  void _tapTile(int tile) {
    if (_showingSequence || _busy) return;
    final idx = _input.length;
    setState(() {
      _input.add(tile);
      _highlighted = tile;
    });
    Future.delayed(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _highlighted = null);
    });

    if (_input[idx] != _sequence[idx]) {
      setState(() {
        _busy = true;
        _status = "Not quite — here's a new sequence";
      });
      Future.delayed(const Duration(milliseconds: 800), () {
        if (mounted) setState(_startRound);
      });
      return;
    }

    if (_input.length == _sequence.length) {
      if (_round >= widget.rounds) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _busy = true;
        _status = 'Round $_round of ${widget.rounds} done!';
      });
      Future.delayed(const Duration(milliseconds: 900), () {
        if (!mounted) return;
        setState(() => _round += 1);
        _startRound();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cols = _spec.tileCount <= 4 ? 2 : 3;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        elevation: 0,
        title: Text('Unlock "${widget.itemName}"',
            style:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        leading: IconButton(
          icon: const Icon(Icons.close, color: AppColors.gray500),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            children: [
              Text('Round $_round of ${widget.rounds}',
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.gray500)),
              const SizedBox(height: 8),
              Text(_status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 20),
              Expanded(
                child: GridView.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                  ),
                  itemCount: _spec.tileCount,
                  itemBuilder: (_, i) {
                    final lit = _highlighted == i;
                    final base = _tileColors[i % _tileColors.length];
                    return GestureDetector(
                      onTap: () => _tapTile(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        decoration: BoxDecoration(
                          color: lit ? base : base.withOpacity(0.25),
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          boxShadow: lit
                              ? [
                                  BoxShadow(
                                    color: base.withOpacity(0.55),
                                    blurRadius: 18,
                                    spreadRadius: 1,
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
