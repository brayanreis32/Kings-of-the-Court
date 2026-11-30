// Automatic FlutterFlow imports
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// KOTTeamLogo — team crest with graceful fallback (initials on navy with a
/// gold ring) while the image loads, when it fails or when there is no crest.
/// FlutterFlow parameters: logoUrl (String, nullable), teamName (String),
/// size (double, default 40), showRing (bool, default true).
class KOTTeamLogo extends StatelessWidget {
  const KOTTeamLogo({
    super.key,
    this.width,
    this.height,
    this.logoUrl,
    required this.teamName,
    this.size,
    this.showRing,
  });

  final double? width;
  final double? height;
  final String? logoUrl;
  final String teamName;
  final double? size;
  final bool? showRing;

  static const _navy = Color(0xFF14243A);
  static const _gold = Color(0xFFC9A227);
  static const _goldLight = Color(0xFFE5C76B);

  String get _initials {
    final parts = teamName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  Widget _fallback(double s) => Container(
        width: s,
        height: s,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: _navy, shape: BoxShape.circle),
        child: Text(
          _initials,
          style: TextStyle(
            color: _goldLight,
            fontWeight: FontWeight.w700,
            fontSize: s * 0.36,
            letterSpacing: 0.5,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = size ?? width ?? 40.0;
    final url = logoUrl ?? '';
    final image = url.isEmpty
        ? _fallback(s)
        : ClipOval(
            child: Image.network(
              url,
              width: s,
              height: s,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => _fallback(s),
              loadingBuilder: (context, child, progress) => progress == null ? child : _fallback(s),
            ),
          );
    return Semantics(
      label: 'Escudo $teamName',
      image: true,
      child: Container(
        width: s,
        height: s,
        padding: (showRing ?? true) ? EdgeInsets.all(s * 0.04) : EdgeInsets.zero,
        decoration: (showRing ?? true)
            ? const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [_gold, _goldLight], begin: Alignment.topLeft, end: Alignment.bottomRight),
              )
            : null,
        child: image,
      ),
    );
  }
}
