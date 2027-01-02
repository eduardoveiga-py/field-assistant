import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/congregation_zip_share_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CongregationZipShareService', () {
    late AppDatabase db;
    late Map<String, Uint8List> storageObjects;
    late SupabaseClient fakeSupa;
    late CongregationZipShareService service;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      storageObjects = {};
      final mockHttp = MockClient((req) async {
        final path = req.url.path;
        // Create signed URL (must precede generic /storage/v1/object/ POST check)
        if (req.method == 'POST' && path.contains('/storage/v1/object/sign/')) {
          final key = path.split('/storage/v1/object/sign/').last;
          return http.Response(
            jsonEncode({'signedURL': '/object/sign/$key?token=sig-123'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        // Upload binary (Supabase uploadBinary sends multipart/form-data)
        if (req.method == 'POST' && path.contains('/storage/v1/object/')) {
          final key = path.split('/storage/v1/object/').last;
          final raw = req.bodyBytes;
          final ct = req.headers['content-type'] ?? '';
          storageObjects[key] = _extractMultipartFile(raw, ct);
          return http.Response(
            jsonEncode({'Key': key}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        // Unauthenticated signed download
        if (req.method == 'GET' && path.contains('/storage/v1/object/sign/')) {
          final key = path.split('/storage/v1/object/sign/').last;
          final data = storageObjects[key];
          if (data == null) return http.Response('Not found', 404);
          return http.Response.bytes(
            data,
            200,
            headers: {'content-type': 'application/zip'},
          );
        }
        // Delete / revoke
        if (req.method == 'DELETE' && path.contains('/storage/v1/object/')) {
          final bucket = path.split('/storage/v1/object/').last;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final prefixes = (body['prefixes'] as List).cast<String>();
          for (final p in prefixes) {
            storageObjects.remove('$bucket/$p');
          }
          return http.Response(
            jsonEncode([]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Unhandled ${req.method} ${req.url}', 400);
      });
      fakeSupa = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: mockHttp,
      );
      service = CongregationZipShareService(
        db: db,
        clientOverride: fakeSupa,
        ownerIdOverride: '11111111-1111-1111-1111-111111111111',
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('creates expiring read-only signed URL, preserves exact ZIP bytes & SHA-256, and revokes cleanly', () async {
      final zipBytes = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]);
      final expectedSha = crypto.sha256.convert(zipBytes).toString();

      final created = await service.createReadOnlyShareLink(
        zipBytes: zipBytes,
        fileName: 'contas_2026-11.zip',
        label: 'Contas Nov/2026',
        expiresIn: const Duration(days: 7),
        missingFiles: const ['2026-11/S-30.pdf'],
      );
      expect(created.signedUrl, contains('token=sig-123'));
      expect(created.sha256, expectedSha);
      expect(created.sizeBytes, zipBytes.length);
      expect(created.missingFiles, ['2026-11/S-30.pdf']);
      expect(storageObjects.values.single, zipBytes);

      // Simulate unauthenticated client downloading from the signed URL
      final unauthResp = await MockClient((req) async {
        final key = req.url.path.split('/storage/v1/object/sign/').last;
        final data = storageObjects[key];
        if (data == null) return http.Response('Not found', 404);
        return http.Response.bytes(
          data,
          200,
          headers: {'content-type': 'application/zip'},
        );
      }).get(Uri.parse(created.signedUrl));
      expect(unauthResp.statusCode, 200);
      expect(unauthResp.bodyBytes, zipBytes);

      final listed = await service.listLinks();
      expect(listed.length, 1);
      expect(listed.first.id, created.id);

      // Revoking removes from Storage and local KV list
      await service.revokeLink(created.id);
      expect(storageObjects, isEmpty);
      expect(await service.listLinks(), isEmpty);

      // Unauthenticated GET after revoke returns 404
      final revokedResp = await MockClient((req) async {
        final key = req.url.path.split('/storage/v1/object/sign/').last;
        final data = storageObjects[key];
        if (data == null) return http.Response('Not found', 404);
        return http.Response.bytes(data, 200);
      }).get(Uri.parse(created.signedUrl));
      expect(revokedResp.statusCode, 404);
    });

    test('rejects empty ZIP cleanly', () async {
      expect(
        () => service.createReadOnlyShareLink(
          zipBytes: Uint8List(0),
          fileName: 'empty.zip',
          label: 'Empty',
        ),
        throwsArgumentError,
      );
    });
  });
}

Uint8List _extractMultipartFile(List<int> raw, String contentType) {
  if (!contentType.contains('multipart/form-data')) {
    return Uint8List.fromList(raw);
  }
  final match = RegExp(r'boundary=([^;\s]+)').firstMatch(contentType);
  if (match == null) return Uint8List.fromList(raw);
  final boundary = ascii.encode('--${match.group(1)!}');
  final headerSep = ascii.encode('\r\n\r\n');
  int pos = 0;
  while (true) {
    final partStart = _indexOfBytes(raw, boundary, pos);
    if (partStart == -1) break;
    final afterBoundary = partStart + boundary.length;
    if (afterBoundary + 2 <= raw.length &&
        raw[afterBoundary] == 45 &&
        raw[afterBoundary + 1] == 45) {
      break;
    }
    final nextStart = _indexOfBytes(raw, boundary, afterBoundary + 2);
    if (nextStart == -1) break;
    final headerEnd = _indexOfBytes(raw, headerSep, afterBoundary + 2);
    if (headerEnd != -1 && headerEnd < nextStart) {
      final headers = utf8.decode(
        raw.sublist(afterBoundary + 2, headerEnd),
        allowMalformed: true,
      );
      if (headers.contains('filename=')) {
        final bodyStart = headerEnd + 4;
        final bodyEnd = nextStart >= 2 ? nextStart - 2 : nextStart;
        return Uint8List.fromList(raw.sublist(bodyStart, bodyEnd));
      }
    }
    pos = nextStart;
  }
  return Uint8List.fromList(raw);
}

int _indexOfBytes(List<int> haystack, List<int> needle, [int start = 0]) {
  for (var i = start; i <= haystack.length - needle.length; i++) {
    var ok = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}
