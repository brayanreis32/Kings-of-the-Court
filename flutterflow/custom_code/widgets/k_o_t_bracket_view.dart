// Automatic FlutterFlow imports
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:math' as math;

/// KOTBracketView — knockout bracket with connectors.
///
/// Feed it the rows of `v_matches` filtered by `tournament_id` and
/// `stage = 'knockout'` (FlutterFlow: Backend Query -> Supabase -> v_matches,
/// then pass the JSON list). Byes are supported: `bracket_position` is the
/// slot in the full power-of-two grid, so preliminary matches line up with
/// their quarter-final. The 3rd-place match is drawn under the final.
///
/// Parameters: matches (List<dynamic> JSON), onMatchTap (Action, String matchId).
class KOTBracketView extends StatefulWidget {
  const KOTBracketView({
    super.key,
    this.width,
    this.height,
    required this.matches,
    this.onMatchTap,
  });

  final double? width;
  final double? height;
  final List<dynamic> matches;
  final Future Function(String matchId)? onMatchTap;

  @override
  State<KOTBracketView> createState() => _KOTBracketViewState();
}

class _BracketMatch {
  _BracketMatch(this.json);
  final Map<String, dynamic> json;
  String get id => json['id'] as String;
  int get roundOrder => (json['round_order'] as num?)?.toInt() ?? 0;
  int get slot => (json['bracket_position'] as num?)?.toInt() ?? 1;
  String get stageType => (json['stage_type'] as String?) ?? 'knockout';
  String get roundName => (json['round_name'] as String?) ?? '';
  String get status => (json['status'] as String?) ?? 'scheduled';
}

class _KOTBracketViewState extends State<KOTBracketView> {
  static const _bg = Color(0xFF0B0B0D);
  static const _card = Color(0xFF12151A);
  static const _navy = Color(0xFF14243A);
  static const _gold = Color(0xFFC9A227);
  static const _goldLight = Color(0xFFE5C76B);
  static const _silver = Color(0xFFA8A8A8);
  static const _gray = Color(0xFF6B7280);

  static const double nodeW = 220;
  static const double nodeH = 76;
  static const double colGap = 56;
  static const double unit = 92; // vertical space per first-round slot
  static const double headerH = 36;

  @override
  Widget build(BuildContext context) {
    final all = widget.matches
        .whereType<Map>()
        .map((m) => _BracketMatch(Map<String, dynamic>.from(m)))
        .toList();
    final third = all.where((m) => m.stageType == 'third_place').toList();
    final main = all.where((m) => m.stageType != 'third_place').toList();
    if (main.isEmpty) {
      return const Center(
        child: Text('Chaveamento ainda não gerado', style: TextStyle(color: _silver)),
      );
    }

    final orders = main.map((m) => m.roundOrder).toSet().toList()..sort();
    final rounds = <int, List<_BracketMatch>>{
      for (final o in orders) o: main.where((m) => m.roundOrder == o).toList()..sort((a, b) => a.slot.compareTo(b.slot)),
    };
    final firstSlots = math.pow(2, orders.length - 1).toInt(); // matches in a full first round
    final canvasH = headerH + firstSlots * unit + (third.isNotEmpty ? nodeH + 60 : 0);
    final canvasW = orders.length * (nodeW + colGap);

    Offset nodeTopLeft(int roundIdx, int slot) {
      final span = math.pow(2, roundIdx).toDouble() * unit;
      final centerY = headerH + (slot - 0.5) * span;
      return Offset(roundIdx * (nodeW + colGap), centerY - nodeH / 2);
    }

    final positioned = <Widget>[];
    final lines = <List<Offset>>[];
    for (var r = 0; r < orders.length; r++) {
      final list = rounds[orders[r]]!;
      positioned.add(Positioned(
        left: r * (nodeW + colGap),
        top: 0,
        width: nodeW,
        height: headerH - 8,
        child: Text(
          list.first.roundName.toUpperCase(),
          textAlign: TextAlign.center,
          style: const TextStyle(color: _gold, fontWeight: FontWeight.w700, letterSpacing: 1.2, fontSize: 12),
        ),
      ));
      for (final m in list) {
        final tl = nodeTopLeft(r, m.slot);
        positioned.add(Positioned(left: tl.dx, top: tl.dy, width: nodeW, height: nodeH, child: _node(m)));
        if (r < orders.length - 1) {
          final nextSlot = (m.slot + 1) ~/ 2;
          final ntl = nodeTopLeft(r + 1, nextSlot);
          lines.add([Offset(tl.dx + nodeW, tl.dy + nodeH / 2), Offset(ntl.dx, ntl.dy + nodeH / 2)]);
        }
      }
    }
    if (third.isNotEmpty) {
      final r = orders.length - 1;
      final top = headerH + firstSlots * unit + 40;
      positioned.add(Positioned(
        left: r * (nodeW + colGap),
        top: top - 24,
        width: nodeW,
        child: Text(third.first.roundName.toUpperCase(),
            textAlign: TextAlign.center,
            style: const TextStyle(color: _silver, fontWeight: FontWeight.w700, letterSpacing: 1.2, fontSize: 11)),
      ));
      positioned.add(Positioned(left: r * (nodeW + colGap), top: top, width: nodeW, height: nodeH, child: _node(third.first)));
    }

    return Container(
      width: widget.width,
      height: widget.height,
      color: _bg,
      child: InteractiveViewer(
        constrained: false,
        minScale: 0.4,
        maxScale: 2.0,
        boundaryMargin: const EdgeInsets.all(48),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: canvasW,
            height: canvasH,
            child: Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _ConnectorPainter(lines))),
              ...positioned,
            ]),
          ),
        ),
      ),
    );
  }

  Widget _node(_BracketMatch m) {
    final j = m.json;
    final winner = j['winner_team_id'] as String?;
    final live = m.status == 'live' || m.status == 'paused';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: widget.onMatchTap == null ? null : () => widget.onMatchTap!(m.id),
        child: Container(
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: live ? _gold : _navy, width: live ? 1.5 : 1),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _teamRow(j['home_team_id'], j['home_team_name'] ?? j['home_source'], j['home_team_logo'],
                  j['home_score'], j['home_penalties'], winner),
              const SizedBox(height: 4),
              _teamRow(j['away_team_id'], j['away_team_name'] ?? j['away_source'], j['away_team_logo'],
                  j['away_score'], j['away_penalties'], winner),
            ],
          ),
        ),
      ),
    );
  }

  Widget _teamRow(dynamic teamId, dynamic name, dynamic logo, dynamic score, dynamic pens, String? winner) {
    final isWinner = winner != null && winner == teamId;
    final lost = winner != null && teamId != null && winner != teamId;
    final label = (name as String?) ?? 'A definir';
    final color = isWinner ? _goldLight : (lost ? _gray : Colors.white);
    return Row(children: [
      KOTTeamLogo(logoUrl: logo as String?, teamName: label, size: 22, showRing: isWinner),
      const SizedBox(width: 8),
      Expanded(
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: teamId == null ? _gray : color,
              fontStyle: teamId == null ? FontStyle.italic : FontStyle.normal,
              fontWeight: isWinner ? FontWeight.w700 : FontWeight.w500,
              fontSize: 13,
            )),
      ),
      if (pens != null)
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text('($pens)', style: const TextStyle(color: _silver, fontSize: 11)),
        ),
      SizedBox(
        width: 22,
        child: Text(score == null ? '–' : '$score',
            textAlign: TextAlign.right,
            style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 14)),
      ),
    ]);
  }
}

class _ConnectorPainter extends CustomPainter {
  _ConnectorPainter(this.lines);
  final List<List<Offset>> lines;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF1E3A5F)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    for (final l in lines) {
      final a = l[0];
      final b = l[1];
      final midX = (a.dx + b.dx) / 2;
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(midX, a.dy)
        ..lineTo(midX, b.dy)
        ..lineTo(b.dx, b.dy);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ConnectorPainter old) => old.lines != lines;
}
