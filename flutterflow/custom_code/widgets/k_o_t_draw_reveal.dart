// Automatic FlutterFlow imports
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';

/// KOTDrawReveal — transparent, animated reveal of an official draw.
///
/// The draw is computed and stored on the SERVER (perform_draw). This widget
/// only replays `draw_data.sequence` step by step, so what is shown is exactly
/// what was recorded — it never randomizes anything itself.
///
/// Parameters: drawData (JSON = draws.draw_data), teams (List<dynamic> JSON of
/// teams rows: id, name, logo_url), stepMillis (int, default 1400),
/// autoplay (bool, default true).
class KOTDrawReveal extends StatefulWidget {
  const KOTDrawReveal({
    super.key,
    this.width,
    this.height,
    required this.drawData,
    required this.teams,
    this.stepMillis,
    this.autoplay,
  });

  final double? width;
  final double? height;
  final dynamic drawData;
  final List<dynamic> teams;
  final int? stepMillis;
  final bool? autoplay;

  @override
  State<KOTDrawReveal> createState() => _KOTDrawRevealState();
}

class _KOTDrawRevealState extends State<KOTDrawReveal> {
  static const _bg = Color(0xFF0B0B0D);
  static const _card = Color(0xFF12151A);
  static const _navy = Color(0xFF14243A);
  static const _gold = Color(0xFFC9A227);
  static const _goldLight = Color(0xFFE5C76B);
  static const _silver = Color(0xFFA8A8A8);

  int _revealed = 0;
  Timer? _timer;

  List<Map<String, dynamic>> get _sequence =>
      ((widget.drawData?['sequence'] as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

  Map<String, Map<String, dynamic>> get _teamIndex => {
        for (final t in widget.teams.whereType<Map>()) (t['id'] as String): Map<String, dynamic>.from(t),
      };

  @override
  void initState() {
    super.initState();
    if (widget.autoplay ?? true) _play();
  }

  void _play() {
    _timer?.cancel();
    setState(() => _revealed = 0);
    _timer = Timer.periodic(Duration(milliseconds: widget.stepMillis ?? 1400), (t) {
      if (!mounted) return;
      if (_revealed >= _sequence.length) {
        t.cancel();
        return;
      }
      setState(() => _revealed++);
    });
  }

  void _revealAll() {
    _timer?.cancel();
    setState(() => _revealed = _sequence.length);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _teamChip(String teamId, {bool highlight = false, String? caption}) {
    final t = _teamIndex[teamId];
    final name = (t?['name'] as String?) ?? '—';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: highlight ? _navy : _card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: highlight ? _gold : const Color(0xFF1E3A5F)),
        boxShadow: highlight ? [BoxShadow(color: _gold.withOpacity(0.25), blurRadius: 18)] : null,
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        KOTTeamLogo(logoUrl: t?['logo_url'] as String?, teamName: name, size: 28),
        const SizedBox(width: 10),
        Flexible(
          child: Text(name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: highlight ? _goldLight : Colors.white, fontWeight: FontWeight.w600)),
        ),
        if (caption != null) ...[
          const SizedBox(width: 10),
          Text(caption, style: const TextStyle(color: _silver, fontSize: 12)),
        ],
      ]),
    );
  }

  Widget _spotlight() {
    if (_revealed == 0) {
      return const Text('O SORTEIO VAI COMEÇAR',
          style: TextStyle(color: _silver, letterSpacing: 2, fontWeight: FontWeight.w600));
    }
    final step = _sequence[_revealed - 1];
    final dest = step['group'] != null
        ? 'Grupo ${step['group']}'
        : step['seed'] != null
            ? 'Posição ${step['seed']}'
            : 'Ordem ${step['position'] ?? step['step']}';
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 500),
      transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: FadeTransition(opacity: anim, child: child)),
      child: Column(
        key: ValueKey(_revealed),
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('BOLINHA ${step['step']}', style: const TextStyle(color: _gold, letterSpacing: 2, fontSize: 12)),
          const SizedBox(height: 10),
          _teamChip(step['team_id'] as String, highlight: true),
          const SizedBox(height: 8),
          Text(dest.toUpperCase(), style: const TextStyle(color: _goldLight, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
        ],
      ),
    );
  }

  Widget _board() {
    final shown = _sequence.take(_revealed).toList();
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final s in shown) {
      final key = s['group'] != null ? 'GRUPO ${s['group']}' : 'ORDEM DO SORTEIO';
      groups.putIfAbsent(key, () => []).add(s);
    }
    return Wrap(
      spacing: 16,
      runSpacing: 16,
      children: groups.entries
          .map((g) => Container(
                width: 260,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(12)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(g.key, style: const TextStyle(color: _gold, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                  const SizedBox(height: 8),
                  ...g.value.map((s) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: _teamChip(s['team_id'] as String,
                            caption: s['seed'] != null ? '#${s['seed']}' : null),
                      )),
                ]),
              ))
          .toList(),
    );
  }

  Widget _pairings() {
    final first = ((widget.drawData?['first_round'] as List?) ?? const []).whereType<Map>().toList();
    final direct = ((widget.drawData?['direct_entries'] as List?) ?? const []).cast<String>();
    if (first.isEmpty && direct.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 20),
      const Text('CONFRONTOS DA PRIMEIRA FASE',
          style: TextStyle(color: _gold, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
      const SizedBox(height: 8),
      ...first.map((p) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _teamChip(p['home_team_id'] as String),
              const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('x', style: TextStyle(color: _silver))),
              _teamChip(p['away_team_id'] as String),
            ]),
          )),
      if (direct.isNotEmpty) ...[
        const SizedBox(height: 12),
        const Text('ENTRADA DIRETA NA FASE SEGUINTE',
            style: TextStyle(color: _silver, fontWeight: FontWeight.w700, letterSpacing: 1.2, fontSize: 12)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: direct.map((id) => _teamChip(id)).toList()),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final done = _revealed >= _sequence.length && _sequence.isNotEmpty;
    return Container(
      width: widget.width,
      height: widget.height,
      color: _bg,
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: 170, child: Center(child: _spotlight())),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton.icon(
              onPressed: _play,
              icon: const Icon(Icons.replay, color: _silver, size: 18),
              label: const Text('Repetir', style: TextStyle(color: _silver)),
            ),
            if (!done)
              TextButton.icon(
                onPressed: _revealAll,
                icon: const Icon(Icons.fast_forward, color: _gold, size: 18),
                label: const Text('Revelar tudo', style: TextStyle(color: _gold)),
              ),
          ]),
          const SizedBox(height: 8),
          _board(),
          if (done) _pairings(),
        ]),
      ),
    );
  }
}
