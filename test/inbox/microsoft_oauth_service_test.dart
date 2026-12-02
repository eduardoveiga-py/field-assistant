import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/inbox/microsoft_oauth_service.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Microsoft PKCE & Cryptography Tests', () {
    test(
      'generateCodeVerifier creates URL-safe string of specified length',
      () {
        final verifier64 = MicrosoftOAuthService.generateCodeVerifier(
          length: 64,
        );
        final verifier128 = MicrosoftOAuthService.generateCodeVerifier(
          length: 128,
        );

        expect(verifier64.length, equals(64));
        expect(verifier128.length, equals(128));

        // RFC 7636 unreserved charset: [A-Z], [a-z], [0-9], "-", ".", "_", "~"
        final regex = RegExp(r'^[a-zA-Z0-9\-._~]+$');
        expect(regex.hasMatch(verifier64), isTrue);
        expect(regex.hasMatch(verifier128), isTrue);
      },
    );

    test('generateCodeChallenge produces correct S256 base64Url string without padding', () {
      const knownVerifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
      final challenge = MicrosoftOAuthService.generateCodeChallenge(
        knownVerifier,
      );

      // Verify no padding character '=' is present
      expect(challenge.contains('='), isFalse);

      // Compute independently with crypto and compare
      final expectedDigest = crypto.sha256.convert(ascii.encode(knownVerifier));
      final expectedChallenge = base64Url
          .encode(expectedDigest.bytes)
          .replaceAll('=', '');

      expect(challenge, equals(expectedChallenge));
    });
  });

  group('Microsoft Graph Parser & Payload Tests', () {
    test(
      'parseGraphMessage maps well-known folders and formats message model',
      () {
        final graphJson = {
          'id': 'AAMkAGI2AAAt1234',
          'subject': 'Informativo Mensal de Campo',
          'from': {
            'emailAddress': {
              'name': 'Superintendente',
              'address': 'superintendente@outlook.com',
            },
          },
          'toRecipients': [
            {
              'emailAddress': {
                'name': 'Pioneiro',
                'address': 'pioneiro@outlook.com',
              },
            },
          ],
          'ccRecipients': [
            {
              'emailAddress': {
                'name': 'Ajudante',
                'address': 'ajudante@outlook.com',
              },
            },
          ],
          'bccRecipients': <dynamic>[],
          'receivedDateTime': '2026-11-22T08:30:00Z',
          'isRead': true,
          'hasAttachments': false,
          'body': {
            'contentType': 'html',
            'content': '<p>Segue a <b>escala</b> de serviço de campo.</p>',
          },
        };

        final parsed = MicrosoftOAuthService.parseGraphMessage(
          graphJson,
          accountEmail: 'pioneiro@outlook.com',
          folderKey: 'inbox',
        );

        expect(parsed, isNotNull);
        expect(parsed!.id, equals('AAMkAGI2AAAt1234'));
        expect(parsed.subject, equals('Informativo Mensal de Campo'));
        expect(
          parsed.from,
          equals('Superintendente <superintendente@outlook.com>'),
        );
        expect(parsed.to, equals('pioneiro@outlook.com'));
        expect(parsed.cc, equals(['ajudante@outlook.com']));
        expect(parsed.folderName, equals('Caixa de Entrada'));
        expect(
          parsed.bodyHtml,
          equals('<p>Segue a <b>escala</b> de serviço de campo.</p>'),
        );
        expect(
          parsed.bodyText,
          contains('Segue a escala de serviço de campo.'),
        );
        expect(parsed.isRead, isTrue);
        expect(parsed.isDraft, isFalse);
      },
    );

    test('parseGraphMessage marks isDraft true when folderKey is drafts', () {
      final graphJson = {
        'id': 'draft_msg_001',
        'subject': 'Rascunho de Carta',
        'from': {
          'emailAddress': {'address': 'mim@outlook.com'},
        },
        'toRecipients': <dynamic>[],
        'body': {'contentType': 'text', 'content': 'Texto do rascunho.'},
      };

      final parsed = MicrosoftOAuthService.parseGraphMessage(
        graphJson,
        accountEmail: 'mim@outlook.com',
        folderKey: 'drafts',
      );

      expect(parsed, isNotNull);
      expect(parsed!.isDraft, isTrue);
      expect(parsed.folderName, equals('Rascunhos'));
    });

    test('buildSendMailPayload constructs expected Graph API JSON body', () {
      final payload = MicrosoftOAuthService.buildSendMailPayload(
        to: ['destinatario@outlook.com'],
        cc: ['copia@outlook.com'],
        bcc: ['oculto@outlook.com'],
        subject: 'Assunto do Envio',
        bodyText: 'Texto simples',
        bodyHtml: '<p>HTML formatado</p>',
        attachments: [
          {
            'name': 'foto.png',
            'contentType': 'image/png',
            'bytes': Uint8List.fromList([137, 80, 78, 71]),
          },
        ],
      );

      final msg = payload['message'] as Map<String, dynamic>;
      expect(msg['subject'], equals('Assunto do Envio'));
      expect(msg['body']['contentType'], equals('HTML'));
      expect(msg['body']['content'], equals('<p>HTML formatado</p>'));

      final toList = msg['toRecipients'] as List;
      expect(
        toList.first['emailAddress']['address'],
        equals('destinatario@outlook.com'),
      );

      final ccList = msg['ccRecipients'] as List;
      expect(
        ccList.first['emailAddress']['address'],
        equals('copia@outlook.com'),
      );

      final bccList = msg['bccRecipients'] as List;
      expect(
        bccList.first['emailAddress']['address'],
        equals('oculto@outlook.com'),
      );

      final attList = msg['attachments'] as List;
      expect(attList.length, equals(1));
      expect(
        attList.first['@odata.type'],
        equals('#microsoft.graph.fileAttachment'),
      );
      expect(attList.first['name'], equals('foto.png'));
      expect(attList.first['contentType'], equals('image/png'));
      expect(
        attList.first['contentBytes'],
        equals(base64.encode([137, 80, 78, 71])),
      );
      expect(payload['saveToSentItems'], equals('true'));
    });
  });

  group('MicrosoftOAuthService MockClient Tests', () {
    late OAuthTokenStore tokenStore;

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      tokenStore = const OAuthTokenStore();
    });

    test('getValidAccessToken automatically refreshes expiring token via refresh_token', () async {
      const accountId = 'ms_acc_refresh';
      const clientId = 'ms_test_client_id';

      // Token prestes a expirar (menos de 5 minutos restantes)
      final expiringBundle = OAuthTokenBundle(
        accessToken: 'old_expiring_access_token',
        refreshToken: 'valid_refresh_token_123',
        expiresAt: DateTime.now().add(const Duration(minutes: 2)),
        scopes: const ['User.Read', 'Mail.ReadWrite'],
      );
      await tokenStore.saveTokenBundle(accountId, expiringBundle);

      var refreshEndpointCalled = false;

      final mockClient = MockClient((request) async {
        expect(request.method, equals('POST'));
        expect(
          request.url.toString(),
          equals('https://login.microsoftonline.com/common/oauth2/v2.0/token'),
        );

        final body = request.body;
        expect(body, contains('grant_type=refresh_token'));
        expect(body, contains('refresh_token=valid_refresh_token_123'));
        expect(body, contains('client_id=ms_test_client_id'));

        refreshEndpointCalled = true;

        return http.Response(
          jsonEncode({
            'access_token': 'new_refreshed_access_token_999',
            'refresh_token': 'new_refresh_token_456',
            'expires_in': 3600,
            'scope': 'User.Read Mail.ReadWrite',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = MicrosoftOAuthService(
        httpClient: mockClient,
        tokenStore: tokenStore,
        clientId: clientId,
      );

      final token = await service.getValidAccessToken(accountId);

      expect(refreshEndpointCalled, isTrue);
      expect(token, equals('new_refreshed_access_token_999'));

      // Verifica se o bundle atualizado foi gravado no OAuthTokenStore
      final updatedBundle = await tokenStore.readTokenBundle(accountId);
      expect(updatedBundle, isNotNull);
      expect(
        updatedBundle!.accessToken,
        equals('new_refreshed_access_token_999'),
      );
      expect(updatedBundle.refreshToken, equals('new_refresh_token_456'));
      expect(updatedBundle.isExpiredOrExpiringSoon, isFalse);
    });

    test(
      'downloadAttachment downloads attachment bytes via Graph API MockClient',
      () async {
        const accountId = 'ms_acc_download';
        await tokenStore.saveTokenBundle(
          accountId,
          OAuthTokenBundle(
            accessToken: 'graph_token',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );

        final dummyBytes = Uint8List.fromList([7, 8, 9, 10, 11]);

        final mockClient = MockClient((request) async {
          expect(request.method, equals('GET'));
          expect(
            request.url.toString(),
            equals(
              'https://graph.microsoft.com/v1.0/me/messages/m1/attachments/a1',
            ),
          );
          expect(
            request.headers['Authorization'],
            equals('Bearer graph_token'),
          );

          return http.Response(
            jsonEncode({
              '@odata.type': '#microsoft.graph.fileAttachment',
              'id': 'a1',
              'name': 'documento.docx',
              'contentType': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
              'contentBytes': base64.encode(dummyBytes),
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = MicrosoftOAuthService(
          httpClient: mockClient,
          tokenStore: tokenStore,
        );

        final result = await service.downloadAttachment(
          accountId: accountId,
          messageId: 'm1',
          attachmentId: 'a1',
        );

        expect(result, equals(dummyBytes));
      },
    );

    test(
      'sendEmail posts JSON payload to Graph /me/sendMail via MockClient',
      () async {
        const accountId = 'ms_acc_sendmail';
        await tokenStore.saveTokenBundle(
          accountId,
          OAuthTokenBundle(
            accessToken: 'graph_send_token',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );

        var sendMailCalled = false;

        final mockClient = MockClient((request) async {
          expect(request.method, equals('POST'));
          expect(
            request.url.toString(),
            equals('https://graph.microsoft.com/v1.0/me/sendMail'),
          );
          expect(
            request.headers['Authorization'],
            equals('Bearer graph_send_token'),
          );
          expect(request.headers['Content-Type'], equals('application/json'));

          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final message = body['message'] as Map<String, dynamic>;
          expect(message['subject'], equals('Teste Envio Microsoft Graph'));
          expect(body['saveToSentItems'], equals('true'));

          sendMailCalled = true;

          return http.Response('', 202); // 202 Accepted
        });

        final service = MicrosoftOAuthService(
          httpClient: mockClient,
          tokenStore: tokenStore,
        );

        await service.sendEmail(
          accountId: accountId,
          to: ['destinatario@outlook.com'],
          subject: 'Teste Envio Microsoft Graph',
          bodyText: 'Corpo do e-mail Microsoft',
        );

        expect(sendMailCalled, isTrue);
      },
    );

    test('fetchMessages follows @odata.nextLink pagination and returns all accumulated messages', () async {
      const accountId = 'ms_acc_pagination';
      await tokenStore.saveTokenBundle(
        accountId,
        OAuthTokenBundle(
          accessToken: 'graph_pagination_token',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );

      var page1Called = false;
      var page2Called = false;

      final mockClient = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('/me/mailFolders/inbox/messages')) {
          if (url.contains('\$skip=2')) {
            page2Called = true;
            return http.Response(
              jsonEncode({
                'value': [
                  {
                    'id': 'msg_ms_3',
                    'subject': 'Mensagem Página 2',
                    'from': {
                      'emailAddress': {
                        'name': 'Autor 3',
                        'address': 'autor3@ms.com',
                      },
                    },
                    'receivedDateTime': '2026-11-22T12:00:00Z',
                    'isRead': true,
                    'hasAttachments': false,
                    'body': {'contentType': 'text', 'content': 'Corpo 3'},
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          } else {
            page1Called = true;
            return http.Response(
              jsonEncode({
                '@odata.nextLink': 'https://graph.microsoft.com/v1.0/me/mailFolders/inbox/messages?\$top=50&\$skip=2',
                'value': [
                  {
                    'id': 'msg_ms_1',
                    'subject': 'Mensagem Página 1 A',
                    'from': {
                      'emailAddress': {
                        'name': 'Autor 1',
                        'address': 'autor1@ms.com',
                      },
                    },
                    'receivedDateTime': '2026-11-22T10:00:00Z',
                    'isRead': false,
                    'hasAttachments': false,
                    'body': {'contentType': 'text', 'content': 'Corpo 1'},
                  },
                  {
                    'id': 'msg_ms_2',
                    'subject': 'Mensagem Página 1 B',
                    'from': {
                      'emailAddress': {
                        'name': 'Autor 2',
                        'address': 'autor2@ms.com',
                      },
                    },
                    'receivedDateTime': '2026-11-22T11:00:00Z',
                    'isRead': true,
                    'hasAttachments': true,
                    'body': {'contentType': 'text', 'content': 'Corpo 2'},
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
        }

        // Outras pastas retornam vazio
        return http.Response(
          jsonEncode({'value': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = MicrosoftOAuthService(
        httpClient: mockClient,
        tokenStore: tokenStore,
      );

      final result = await service.fetchMessages(
        accountId: accountId,
        accountEmail: 'user@outlook.com',
        maxResults: 60,
      );

      expect(page1Called, isTrue);
      expect(page2Called, isTrue);
      expect(result.length, equals(3));
      expect(
        result.map((m) => m.id),
        containsAll(['msg_ms_1', 'msg_ms_2', 'msg_ms_3']),
      );
      expect(
        result.firstWhere((m) => m.id == 'msg_ms_3').subject,
        equals('Mensagem Página 2'),
      );
    });

    test('fetchMessages automatically downloads small and inline attachments with base64 and contentId', () async {
      const accountId = 'ms_auto_attach_acc';
      final bundle = OAuthTokenBundle(
        accessToken: 'valid_token_auto_attach',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
      await tokenStore.saveTokenBundle(accountId, bundle);

      final dummyImageBytes = Uint8List.fromList([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
      ]);
      final dummyBase64 = base64.encode(dummyImageBytes);

      final mockClient = MockClient((request) async {
        final url = request.url.toString();

        if (url.contains('/me/mailFolders/inbox/messages')) {
          return http.Response(
            jsonEncode({
              'value': [
                {
                  'id': 'msg_with_inline',
                  'subject': 'E-mail com Imagem Inline',
                  'from': {
                    'emailAddress': {
                      'name': 'Fotos OneDrive',
                      'address': 'photos@onedrive.com',
                    },
                  },
                  'receivedDateTime': '2026-11-22T10:00:00Z',
                  'isRead': true,
                  'hasAttachments': true,
                  'body': {
                    'contentType': 'html',
                    'content': '<img src="cid:image001.png" />',
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        } else if (url.contains('/me/messages/msg_with_inline/attachments')) {
          return http.Response(
            jsonEncode({
              'value': [
                {
                  'id': 'att_inline_1',
                  'name': 'image001.png',
                  'contentType': 'image/png',
                  'size': dummyImageBytes.length,
                  'isInline': true,
                  'contentId': '<image001.png>',
                  'contentBytes': dummyBase64,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response(
          jsonEncode({'value': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = MicrosoftOAuthService(
        httpClient: mockClient,
        tokenStore: tokenStore,
      );

      final result = await service.fetchMessages(
        accountId: accountId,
        accountEmail: 'user@outlook.com',
        maxResults: 10,
      );

      expect(result.length, equals(1));
      final msg = result.first;
      expect(msg.attachments.length, equals(1));
      final att = msg.attachments.first;
      expect(att['isInline'], isTrue);
      expect(att['contentId'], equals('image001.png'));
      expect(att['base64'], equals(dummyBase64));
      expect(att['rawBytes'], equals(dummyImageBytes));
    });
  });

  group('Microsoft Device Code Flow Tests (LiveContainer / iOS)', () {
    test(
      'requestDeviceCode parses prompt payload and default scopes',
      () async {
        final mockClient = MockClient((request) async {
          expect(request.method, equals('POST'));
          expect(
            request.url.toString(),
            equals(MicrosoftOAuthService.deviceCodeEndpoint),
          );
          expect(request.body, contains('client_id=test_ms_client'));
          expect(request.body, contains('offline_access'));
          expect(request.body, contains('Mail.ReadWrite'));
          return http.Response(
            jsonEncode({
              'device_code': 'dev_code_abc',
              'user_code': 'WXYZ-1234',
              'verification_uri': 'https://microsoft.com/devicelogin',
              'verification_uri_complete':
                  'https://microsoft.com/devicelogin?otc=WXYZ-1234',
              'expires_in': 900,
              'interval': 5,
              'message': 'Sign in at microsoft.com/devicelogin',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = MicrosoftOAuthService(
          httpClient: mockClient,
          tokenStore: const OAuthTokenStore(),
          clientId: 'test_ms_client',
        );

        final prompt = await service.requestDeviceCode();
        expect(prompt.deviceCode, equals('dev_code_abc'));
        expect(prompt.userCode, equals('WXYZ-1234'));
        expect(
          prompt.verificationUri,
          equals('https://microsoft.com/devicelogin'),
        );
        expect(
          prompt.browserLaunchUri.toString(),
          equals('https://microsoft.com/devicelogin?otc=WXYZ-1234'),
        );
        expect(prompt.expiresInSeconds, equals(900));
        expect(prompt.intervalSeconds, equals(5));
      },
    );

    test('requestDeviceCode surfaces Azure public client flow guidance on unauthorized_client', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': 'unauthorized_client',
            'error_description': 'AADSTS7000218: public client flows disabled',
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = MicrosoftOAuthService(
        httpClient: mockClient,
        tokenStore: const OAuthTokenStore(),
        clientId: 'test_ms_client',
      );

      expect(
        () => service.requestDeviceCode(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('Allow public client flows'),
          ),
        ),
      );
    });

    test('pollDeviceCodeAuthentication handles authorization_pending, slow_down (+5s), success and /me profile', () async {
      var tokenPollAttempt = 0;
      final recordedWaits = <Duration>[];

      final mockClient = MockClient((request) async {
        final url = request.url.toString();
        if (url == MicrosoftOAuthService.tokenEndpoint) {
          tokenPollAttempt++;
          expect(
            request.body,
            contains(
              'grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code',
            ),
          );
          expect(request.body, contains('device_code=dev_code_poll'));

          if (tokenPollAttempt == 1) {
            return http.Response(
              jsonEncode({'error': 'authorization_pending'}),
              400,
            );
          }
          if (tokenPollAttempt == 2) {
            return http.Response(jsonEncode({'error': 'slow_down'}), 400);
          }
          return http.Response(
            jsonEncode({
              'access_token': 'dc_access_token_ok',
              'refresh_token': 'dc_refresh_token_ok',
              'expires_in': 3600,
              'scope': 'offline_access User.Read Mail.ReadWrite Mail.Send',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (url == '${MicrosoftOAuthService.graphBaseUrl}/me') {
          expect(
            request.headers['Authorization'],
            equals('Bearer dc_access_token_ok'),
          );
          return http.Response(
            jsonEncode({
              'mail': 'usuario.ipa@hotmail.com',
              'displayName': 'Usuário Hotmail',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('Not found', 404);
      });

      final service = MicrosoftOAuthService(
        httpClient: mockClient,
        tokenStore: const OAuthTokenStore(),
        clientId: 'test_ms_client',
      );

      const prompt = MicrosoftDeviceCodePrompt(
        deviceCode: 'dev_code_poll',
        userCode: 'ABCD-5678',
        verificationUri: 'https://microsoft.com/devicelogin',
        expiresInSeconds: 600,
        intervalSeconds: 3,
      );

      final res = await service.pollDeviceCodeAuthentication(
        prompt,
        waitFn: (d) async => recordedWaits.add(d),
      );

      expect(res, isNotNull);
      expect(res!.email, equals('usuario.ipa@hotmail.com'));
      expect(res.displayName, equals('Usuário Hotmail'));
      expect(res.tokenBundle.accessToken, equals('dc_access_token_ok'));
      expect(res.tokenBundle.refreshToken, equals('dc_refresh_token_ok'));
      expect(tokenPollAttempt, equals(3));
      expect(
        recordedWaits,
        equals(const [
          Duration(seconds: 3),
          Duration(seconds: 3),
          Duration(seconds: 8),
        ]),
      );
    });

    test(
      'pollDeviceCodeAuthentication returns null cleanly when cancelled',
      () async {
        var cancelled = false;
        final mockClient = MockClient((request) async {
          cancelled = true;
          return http.Response(
            jsonEncode({'error': 'authorization_pending'}),
            400,
          );
        });

        final service = MicrosoftOAuthService(
          httpClient: mockClient,
          tokenStore: const OAuthTokenStore(),
          clientId: 'test_ms_client',
        );

        const prompt = MicrosoftDeviceCodePrompt(
          deviceCode: 'dev_code_cancel',
          userCode: 'CANC-0001',
          verificationUri: 'https://microsoft.com/devicelogin',
          expiresInSeconds: 300,
          intervalSeconds: 1,
        );

        final res = await service.pollDeviceCodeAuthentication(
          prompt,
          isCancelled: () => cancelled,
          waitFn: (_) async {},
        );

        expect(res, isNull);
      },
    );

    test(
      'pollDeviceCodeAuthentication throws on authorization_declined',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({'error': 'authorization_declined'}),
            400,
          );
        });

        final service = MicrosoftOAuthService(
          httpClient: mockClient,
          tokenStore: const OAuthTokenStore(),
          clientId: 'test_ms_client',
        );

        const prompt = MicrosoftDeviceCodePrompt(
          deviceCode: 'dev_code_declined',
          userCode: 'DECL-0001',
          verificationUri: 'https://microsoft.com/devicelogin',
          expiresInSeconds: 300,
          intervalSeconds: 1,
        );

        expect(
          () => service.pollDeviceCodeAuthentication(
            prompt,
            waitFn: (_) async {},
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('Autorização recusada'),
            ),
          ),
        );
      },
    );
  });
}
