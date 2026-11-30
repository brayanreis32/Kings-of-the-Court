// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// kotUploadImage — uploads a crest / logo / banner / photo following the
/// storage path convention `{bucket}/{entityId}/{kind}-{timestamp}.{ext}`
/// that the Storage RLS policies enforce, validates type and size on the
/// client (the bucket validates again on the server) and returns a
/// result: { "ok": true, "url": "<public url>" } or { "ok": false, "error": "<pt-BR message>" }.
///
/// bucket: tournament-logos | tournament-banners | team-logos | player-photos
/// entityId: tournament id, team id or player id (owner of the file)
/// kind: e.g. "crest", "logo", "banner", "photo"
Future<dynamic> kotUploadImage(FFUploadedFile file, String bucket, String entityId, String kind) async {
  Map<String, dynamic> fail(String msg) => {'ok': false, 'error': msg};
  const limits = {
    'tournament-logos': 2 * 1024 * 1024,
    'tournament-banners': 5 * 1024 * 1024,
    'team-logos': 2 * 1024 * 1024,
    'player-photos': 3 * 1024 * 1024,
  };
  final bytes = file.bytes;
  if (bytes == null || bytes.isEmpty) {
    return fail('Selecione um arquivo.');
  }
  if (!limits.containsKey(bucket)) {
    return fail('Destino inválido.');
  }
  if (bytes.length > limits[bucket]!) {
    return fail('Arquivo muito grande (máx. ${limits[bucket]! ~/ (1024 * 1024)} MB).');
  }
  final name = (file.name ?? 'image.png').toLowerCase();
  final ext = name.contains('.') ? name.split('.').last : 'png';
  const types = {'png': 'image/png', 'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'webp': 'image/webp', 'svg': 'image/svg+xml'};
  final contentType = types[ext];
  if (contentType == null || (ext == 'svg' && !bucket.endsWith('logos'))) {
    return fail('Formato não suportado. Use PNG, JPG ou WEBP.');
  }
  final path = '$entityId/$kind-${DateTime.now().millisecondsSinceEpoch}.$ext';
  try {
    await SupaFlow.client.storage.from(bucket).uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType, upsert: true, cacheControl: '3600'),
        );
    return {'ok': true, 'url': SupaFlow.client.storage.from(bucket).getPublicUrl(path)};
  } on StorageException catch (e) {
    return fail(e.statusCode == '403' || e.message.contains('row-level security')
        ? 'Você não tem permissão para enviar este arquivo.'
        : 'Falha no upload: ${e.message}');
  }
}
