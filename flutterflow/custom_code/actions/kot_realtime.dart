// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';

/// kotSubscribeTournament — live updates without manual reload.
///
/// Subscribes to Supabase Realtime (postgres_changes) for one tournament:
/// matches, match_events, standings, draws, announcements and awards.
/// Changes are debounced (400 ms) and then `onChange` runs — in FlutterFlow
/// wire it to "Refresh Database Request" / "Rebuild" on the page.
/// RLS is applied by Realtime, so every user only receives what they can see.
///
/// Call it in the page's On Page Load; call kotUnsubscribeTournament on dispose.
final Map<String, RealtimeChannel> _kotChannels = {};

Future kotSubscribeTournament(String tournamentId, Future Function() onChange) async {
  await kotUnsubscribeTournament(tournamentId);
  Timer? debounce;
  void fire(PostgresChangePayload _) {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 400), () => onChange());
  }

  final filter = PostgresChangeFilter(
    type: PostgresChangeFilterType.eq,
    column: 'tournament_id',
    value: tournamentId,
  );
  final channel = SupaFlow.client.channel('kotc-tournament-$tournamentId');
  for (final table in const ['matches', 'match_events', 'standings', 'draws', 'announcements', 'tournament_awards']) {
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: table,
      filter: filter,
      callback: fire,
    );
  }
  channel.onPostgresChanges(
    event: PostgresChangeEvent.update,
    schema: 'public',
    table: 'tournaments',
    filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'id', value: tournamentId),
    callback: fire,
  );
  channel.subscribe();
  _kotChannels[tournamentId] = channel;
}

Future kotUnsubscribeTournament(String tournamentId) async {
  final existing = _kotChannels.remove(tournamentId);
  if (existing != null) {
    await SupaFlow.client.removeChannel(existing);
  }
}
