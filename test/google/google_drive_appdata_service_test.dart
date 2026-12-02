import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/google/google_drive_appdata_service.dart';

void main() {
  test('checkConnection lê metadados de conta e cota do Drive v3', () async {
    final client = MockClient((req) async {
      expect(req.headers['Authorization'], 'Bearer test-drive-token');
      expect(req.url.path, contains('/drive/v3/about'));
      return http.Response(
        jsonEncode({
          'user': {
            'emailAddress': 'pioneiro@gmail.com',
            'displayName': 'Pioneiro Silva',
          },
          'storageQuota': {'usage': '2048', 'limit': '16106127360'},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final service = GoogleDriveAppDataService(
      tokenProvider: ({bool interactive = false}) async => 'test-drive-token',
      httpClient: client,
    );

    final status = await service.checkConnection();
    expect(status.connected, isTrue);
    expect(status.email, 'pioneiro@gmail.com');
    expect(status.displayName, 'Pioneiro Silva');
    expect(status.storageUsedBytes, 2048);
    expect(status.storageLimitBytes, 16106127360);
  });

  test(
    'checkConnection reporta erro explícito quando token Drive não existe',
    () async {
      final service = GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => null,
      );

      final status = await service.checkConnection();
      expect(status.connected, isFalse);
      expect(status.errorMessage, contains('drive.appdata'));
    },
  );

  test('uploadEncryptedBlob cria arquivo em appDataFolder e atualiza sem parents em PATCH', () async {
    var callCount = 0;
    String? createMethod;
    String? createBody;
    String? updateMethod;
    String? updateBody;

    final client = MockClient((req) async {
      callCount++;
      final bodyText = utf8.decode(req.bodyBytes);
      if (callCount == 1) {
        createMethod = req.method;
        createBody = bodyText;
        return http.Response(
          jsonEncode({
            'id': 'drv_file_001',
            'name': 'voice_1.enc',
            'size': '11',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      updateMethod = req.method;
      updateBody = bodyText;
      return http.Response(
        jsonEncode({'id': 'drv_file_001', 'name': 'voice_1.enc', 'size': '12'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final service = GoogleDriveAppDataService(
      tokenProvider: ({bool interactive = false}) async => 'tok-123',
      httpClient: client,
    );

    final bytes1 = Uint8List.fromList(utf8.encode('cipher-v1!!'));
    final expectedSha1 = GoogleDriveAppDataService.sha256Hex(bytes1);
    final ref1 = await service.uploadEncryptedBlob(
      remoteName: 'voice_1.enc',
      encryptedBytes: bytes1,
      appProperties: {'fa_kind': 'voice_note'},
    );
    expect(ref1.fileId, 'drv_file_001');
    expect(ref1.sha256, expectedSha1);
    expect(createMethod, 'POST');
    expect(createBody, contains('appDataFolder'));
    expect(createBody, contains('fa_sha256'));

    final bytes2 = Uint8List.fromList(utf8.encode('cipher-v2!!!'));
    final ref2 = await service.uploadEncryptedBlob(
      remoteName: 'voice_1.enc',
      encryptedBytes: bytes2,
      existingFileId: 'drv_file_001',
    );
    expect(ref2.fileId, 'drv_file_001');
    expect(updateMethod, 'PATCH');
    // Google Drive API v3 proíbe 'parents' dentro de files.update
    expect(updateBody, isNot(contains('appDataFolder')));
  });

  test(
    'downloadEncryptedBlob verifica SHA-256 e rejeita payload adulterado',
    () async {
      final rawPayload = Uint8List.fromList([10, 20, 30, 40, 50]);
      final validSha = GoogleDriveAppDataService.sha256Hex(rawPayload);

      final client = MockClient((req) async {
        expect(req.url.queryParameters['alt'], 'media');
        return http.Response.bytes(
          rawPayload,
          200,
          headers: {'content-type': 'application/octet-stream'},
        );
      });

      final service = GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-dl',
        httpClient: client,
      );

      final downloaded = await service.downloadEncryptedBlob(
        'drv_ok',
        expectedSha256: validSha,
      );
      expect(downloaded, rawPayload);

      await expectLater(
        service.downloadEncryptedBlob('drv_ok', expectedSha256: 'deadbeef' * 8),
        throwsStateError,
      );
    },
  );

  test('listAppDataFiles percorre todas as páginas e deleteAppDataFile trata 404 com segurança', () async {
    var listPage = 0;
    final client = MockClient((req) async {
      if (req.method == 'GET' && req.url.path.endsWith('/files')) {
        listPage++;
        expect(req.url.queryParameters['spaces'], 'appDataFolder');
        if (listPage == 1) {
          return http.Response(
            jsonEncode({
              'nextPageToken': 'page_2',
              'files': [
                {'id': 'f1', 'name': 'a.enc', 'size': '100'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'files': [
              {
                'id': 'f2',
                'name': 'b.enc',
                'size': '250',
                'appProperties': {'fa_kind': 'pdf'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.method == 'DELETE' && req.url.path.endsWith('/files/f404')) {
        return http.Response(
          jsonEncode({
            'error': {'code': 404, 'message': 'File not found'},
          }),
          404,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('', 204);
    });

    final service = GoogleDriveAppDataService(
      tokenProvider: ({bool interactive = false}) async => 'tok-list',
      httpClient: client,
    );

    final listed = await service.listAppDataFiles();
    expect(listed.map((e) => e.fileId).toList(), ['f1', 'f2']);
    expect(listed.last.appProperties['fa_kind'], 'pdf');

    expect(await service.deleteAppDataFile('f1'), isTrue);
    expect(await service.deleteAppDataFile('f404'), isTrue);
  });
}
