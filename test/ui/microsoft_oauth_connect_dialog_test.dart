import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/inbox/microsoft_oauth_service.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';
import 'package:ministerio_pessoal/ui/widgets/microsoft_oauth_connect_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MicrosoftDeviceCodeDialog Widget Tests', () {
    testWidgets(
      'shows device userCode, copies & launches browser, and returns auth result on completion',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        String? clipboardCopied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardCopied =
                  (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        final pollCompleter = Completer<void>();
        Uri? launchedUri;
        var pollCount = 0;

        final mockClient = MockClient((request) async {
          final url = request.url.toString();
          if (url == MicrosoftOAuthService.deviceCodeEndpoint) {
            return http.Response(
              jsonEncode({
                'device_code': 'dlg_dev_code',
                'user_code': 'IOS9-LIVE',
                'verification_uri': 'https://microsoft.com/devicelogin',
                'expires_in': 600,
                'interval': 1,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (url == MicrosoftOAuthService.tokenEndpoint) {
            pollCount++;
            return http.Response(
              jsonEncode({
                'access_token': 'widget_access_token',
                'refresh_token': 'widget_refresh_token',
                'expires_in': 3600,
                'scope': 'offline_access User.Read Mail.ReadWrite Mail.Send',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (url == '${MicrosoftOAuthService.graphBaseUrl}/me') {
            return http.Response(
              jsonEncode({
                'mail': 'pioneiro@hotmail.com',
                'displayName': 'Pioneiro iPad',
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
          clientId: 'test_client_ios',
        );

        MicrosoftAuthResult? dialogResult;
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 568),
              textScaler: TextScaler.linear(2.0),
            ),
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        dialogResult = await showDialog<MicrosoftAuthResult>(
                          context: ctx,
                          barrierDismissible: false,
                          builder: (_) => MicrosoftDeviceCodeDialog(
                            service: service,
                            accountEmailHint: 'pioneiro@hotmail.com',
                            browserLauncher: (uri) async {
                              launchedUri = uri;
                              return true;
                            },
                            pollWaitOverride: (_) => pollCompleter.future,
                          ),
                        );
                      },
                      child: const Text('Conectar'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Conectar'));
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('txt_ms_device_user_code')),
          findsOneWidget,
        );
        expect(find.text('IOS9-LIVE'), findsOneWidget);
        expect(find.text('Conta: pioneiro@hotmail.com'), findsOneWidget);
        expect(
          find.byKey(const Key('btn_ms_direct_redirect_fallback')),
          findsOneWidget,
        );

        final openBtn = find.byKey(const Key('btn_ms_open_device_login'));
        await tester.ensureVisible(openBtn);
        await tester.pump();
        await tester.tap(openBtn);
        await tester.pump();

        expect(clipboardCopied, equals('IOS9-LIVE'));
        expect(
          launchedUri.toString(),
          equals('https://microsoft.com/devicelogin'),
        );

        pollCompleter.complete();
        await tester.pumpAndSettle();

        expect(pollCount, equals(1));
        expect(dialogResult, isNotNull);
        expect(dialogResult!.email, equals('pioneiro@hotmail.com'));
        expect(
          dialogResult!.tokenBundle.accessToken,
          equals('widget_access_token'),
        );
      },
    );

    testWidgets(
      'displays error and allows retry when requestDeviceCode fails, or clean cancel',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        var attempts = 0;
        final mockClient = MockClient((request) async {
          attempts++;
          if (attempts == 1) {
            return http.Response(
              jsonEncode({
                'error': 'unauthorized_client',
                'error_description': 'Public client flow disabled',
              }),
              400,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'device_code': 'retry_dev_code',
              'user_code': 'RTRY-2026',
              'verification_uri': 'https://microsoft.com/devicelogin',
              'expires_in': 600,
              'interval': 5,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = MicrosoftOAuthService(
          httpClient: mockClient,
          tokenStore: const OAuthTokenStore(),
          clientId: 'test_client_retry',
        );

        final waitCompleter = Completer<void>();
        MicrosoftAuthResult? result;
        var dialogClosedWithNull = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    final r = await showDialog<MicrosoftAuthResult>(
                      context: ctx,
                      barrierDismissible: false,
                      builder: (_) => MicrosoftDeviceCodeDialog(
                        service: service,
                        pollWaitOverride: (_) => waitCompleter.future,
                      ),
                    );
                    result = r;
                    dialogClosedWithNull = r == null;
                  },
                  child: const Text('Abrir'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir'));
        await tester.pump();
        await tester.pump();

        expect(
          find.textContaining('Allow public client flows'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('btn_ms_retry_device_code')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('btn_ms_retry_device_code')));
        await tester.pump();
        await tester.pump();

        expect(find.text('RTRY-2026'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_ms_cancel_device_code')));
        waitCompleter.complete();
        await tester.pumpAndSettle();

        expect(dialogClosedWithNull, isTrue);
        expect(result, isNull);
      },
    );
  });
}
