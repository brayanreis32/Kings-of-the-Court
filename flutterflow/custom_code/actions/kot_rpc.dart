// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// kotRpc — calls a Postgres RPC (e.g. "finalize_match") with the signed-in
/// user's session and returns a uniform result the UI can branch on:
///   { "ok": true,  "data": <result> }
///   { "ok": false, "error": "<friendly message in pt-BR>", "code": "<sqlstate>" }
///
/// Every critical operation (draws, results, reopen, roles, roster…) is
/// validated again on the server, so a tampered client cannot bypass rules.
Future<dynamic> kotRpc(String functionName, dynamic params) async {
  try {
    final data = await SupaFlow.client.rpc(
      functionName,
      params: params is Map ? Map<String, dynamic>.from(params) : <String, dynamic>{},
    );
    return {'ok': true, 'data': data};
  } on PostgrestException catch (e) {
    return {'ok': false, 'error': _friendly(e.message, e.code), 'code': e.code ?? ''};
  } catch (e) {
    return {'ok': false, 'error': 'Falha de conexão. Tente novamente.', 'code': 'network'};
  }
}

String _friendly(String message, String? code) {
  final m = message.toLowerCase();
  if (code == '42501' || m.contains('permission denied') || m.contains('not allowed')) {
    if (m.contains('administrators') || m.contains('only')) return _translate(message);
    return 'Você não tem permissão para esta ação.';
  }
  if (code == '23505') {
    if (m.contains('jersey')) return 'Este número de camisa já está em uso no time.';
    if (m.contains('player_per_tournament')) return 'Este jogador já está inscrito em outro time nesta edição.';
    if (m.contains('slug')) return 'Já existe um campeonato com este identificador.';
    return 'Registro duplicado.';
  }
  return _translate(message);
}

String _translate(String message) {
  const map = {
    'Knockout match tied': 'Empate no mata-mata: registre a disputa de pênaltis para definir o vencedor.',
    'Use finalize_match': 'Use a ação Finalizar jogo.',
    'is finalized': 'Jogo finalizado. Para alterar, um administrador deve reabri-lo informando o motivo.',
    'A reason': 'Informe o motivo (mínimo de 5 caracteres).',
    'already an active': 'Já existe um sorteio ativo. Cancele-o com justificativa antes de sortear novamente.',
    'can no longer be cancelled': 'O sorteio já possui jogos iniciados e não pode mais ser cancelado.',
    'Both teams must be defined': 'Os dois times precisam estar definidos.',
    'lower than': 'O placar não pode ser menor que os gols registrados. Remova os eventos antes.',
    'Roster limit reached': 'Limite de jogadores do elenco atingido.',
    'not in the roster': 'O jogador não pertence ao elenco deste time.',
    'Reopen it first': 'O jogo seguinte do chaveamento já começou. Reabra-o primeiro.',
    'already started': 'O jogo seguinte do chaveamento já começou. Reabra-o primeiro.',
    'Only administrators': 'Somente administradores podem executar esta ação.',
    'live or paused': 'Só é possível registrar eventos com o jogo em andamento ou pausado.',
    'Invalid status change': 'Mudança de status não permitida.',
  };
  for (final entry in map.entries) {
    if (message.contains(entry.key)) return entry.value;
  }
  return message;
}
