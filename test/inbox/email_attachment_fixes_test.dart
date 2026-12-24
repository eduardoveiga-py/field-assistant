import 'dart:convert';

import 'package:drift/native.dart';
import 'package:eas_client/eas_client.dart' as eas;
import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/inbox/email_offline_cache_service.dart';
import 'package:ministerio_pessoal/inbox/exchange_service.dart';
import 'package:ministerio_pessoal/inbox/gmail_oauth_service.dart';
import 'package:ministerio_pessoal/inbox/jw_email_service.dart';
import 'package:ministerio_pessoal/inbox/microsoft_oauth_service.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';

class _MemoryTokenStore extends OAuthTokenStore {
  final Map<String, OAuthTokenBundle> _map = {};

  @override
  Future<OAuthTokenBundle?> readTokenBundle(String accountId) async =>
      _map[accountId];

  @override
  Future<void> saveTokenBundle(
    String accountId,
    OAuthTokenBundle bundle,
  ) async {
    _map[accountId] = bundle;
  }

  @override
  Future<void> deleteTokenBundle(String accountId) async {
    _map.remove(accountId);
  }
}

class _FakeExchangeSession implements ExchangeSession {
  int step = 0;

  @override
  Future<String> inboxId() async => 'inbox';

  @override
  Future<List<eas.EasFolder>> mailFolders() async => const [
    eas.EasFolder(
      serverId: 'inbox',
      parentId: '0',
      displayName: 'Caixa de entrada',
      type: eas.EasFolderType.defaultInbox,
    ),
  ];

  @override
  Future<eas.SyncResult> readPage(String folder, String key) async {
    step++;
    if (step == 1) {
      return const eas.SyncResult(
        status: 1,
        syncKey: 'k1',
        collectionId: 'inbox',
      );
    }
    return const eas.SyncResult(
      status: 1,
      syncKey: 'k2',
      collectionId: 'inbox',
      addedEmails: [
        eas.EasEmail(
          serverId: 'eas-msg-1',
          subject: 'Carta',
          from: 'secretario@jwpub.org',
          body: 'Segue anexo',
          attachments: [
            eas.EasAttachment(
              displayName: 'carta.pdf',
              fileReference: '1:42:0',
              contentType: 'application/pdf',
              estimatedSize: 1234,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Future<void> sendMail({
    required String to,
    required String subject,
    required String body,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<Map<String, dynamic>> attachments = const [],
  }) async {}

  @override
  void close() {}
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'buildAttachmentCacheKey uses fileReference when attachmentId is absent',
    () {
      final k1 = EmailOfflineCacheService.buildAttachmentCacheKey({
        'name': 'doc.pdf',
        'fileReference': '1:10:0',
      }, index: 0);
      final k2 = EmailOfflineCacheService.buildAttachmentCacheKey({
        'name': 'doc.pdf',
        'fileReference': '1:20:0',
      }, index: 0);
      expect(k1, startsWith('ref_'));
      expect(k1, isNot(equals(k2)));
    },
  );

  test('JwEmailMessage preserves remoteId in toJson and fromJson', () {
    final msg = JwEmailMessage(
      id: 'local_1',
      remoteId: 'AAMkAD==',
      subject: 'Teste',
      from: 'a@b.com',
      to: 'c@d.com',
      date: DateTime(2026, 12, 23),
      bodyText: 'Corpo',
    );
    final roundTrip = JwEmailMessage.fromJson(msg.toJson());
    expect(roundTrip.remoteId, 'AAMkAD==');
  });

  test(
    'ExchangeReadService does not store fileReference as local path',
    () async {
      final service = ExchangeReadService(db);
      await service.sync(
        session: _FakeExchangeSession(),
        host: 'mail.jw.org',
        account: 'user@jwpub.org',
        deviceId: 'dev1',
      );
      final rows = await db.select(db.inboxEntries).get();
      expect(rows, hasLength(1));
      final meta = jsonDecode(rows.single.metadata) as Map<String, dynamic>;
      final email = meta['email'] as Map<String, dynamic>;
      final atts = (email['attachments'] as List).cast<Map<String, dynamic>>();
      expect(atts, hasLength(1));
      expect(atts.single['fileReference'], '1:42:0');
      expect(atts.single.containsKey('path'), isFalse);
    },
  );

  test('jwEmailFromMime extracts PDF attachment metadata and base64', () {
    final rawPdf = utf8.encode('%PDF-1.4\nhello');
    final b64Pdf = base64Encode(rawPdf);
    final mimeText =
        'From: sender@example.org\r\n'
        'To: me@example.org\r\n'
        'Subject: With PDF\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: multipart/mixed; boundary="b1"\r\n'
        '\r\n'
        '--b1\r\n'
        'Content-Type: text/plain; charset="utf-8"\r\n'
        '\r\n'
        'Body text\r\n'
        '--b1\r\n'
        'Content-Type: application/pdf; name="anexo.pdf"\r\n'
        'Content-Disposition: attachment; filename="anexo.pdf"\r\n'
        'Content-Transfer-Encoding: base64\r\n'
        '\r\n'
        '$b64Pdf\r\n'
        '--b1--\r\n';
    final mime = mail.MimeMessage.parseFromText(mimeText);
    mime.uid = 77;
    mime.mimeData = mail.BinaryMimeData(
      utf8.encode(mimeText),
      containsHeader: true,
    );
    final parsed = jwEmailFromMime(mime);
    expect(parsed.attachments, hasLength(1));
    expect(parsed.attachments.single['name'], 'anexo.pdf');
    expect(parsed.attachments.single['type'], 'pdf');
    expect(base64Decode(parsed.attachments.single['base64'] as String), rawPdf);
  });

  test(
    'GmailOAuthService.downloadAttachment strips email_ prefix and encodes IDs',
    () async {
      final store = _MemoryTokenStore();
      await store.saveTokenBundle(
        'g1',
        OAuthTokenBundle(
          accessToken: 'tok',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          scopes: GmailOAuthService.defaultScopes,
        ),
      );
      Uri? requested;
      final client = MockClient((req) async {
        requested = req.url;
        return http.Response(
          jsonEncode({
            'data': base64UrlEncode([1, 2, 3]),
          }),
          200,
        );
      });
      final service = GmailOAuthService(httpClient: client, tokenStore: store);
      final bytes = await service.downloadAttachment(
        accountId: 'g1',
        messageId: 'email_msg123',
        attachmentId: 'att/1+2=',
      );
      expect(bytes, [1, 2, 3]);
      expect(
        requested?.path,
        contains('/messages/msg123/attachments/att%2F1%2B2%3D'),
      );
    },
  );

  test('MicrosoftOAuthService.downloadAttachment encodes IDs and rejects missing contentBytes', () async {
    final store = _MemoryTokenStore();
    await store.saveTokenBundle(
      'm1',
      OAuthTokenBundle(
        accessToken: 'tok',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        scopes: MicrosoftOAuthService.defaultScopes,
      ),
    );
    Uri? requested;
    final client = MockClient((req) async {
      requested = req.url;
      return http.Response(
        jsonEncode({
          '@odata.type': '#microsoft.graph.itemAttachment',
          'name': 'x',
        }),
        200,
      );
    });
    final service = MicrosoftOAuthService(
      httpClient: client,
      tokenStore: store,
    );
    await expectLater(
      service.downloadAttachment(
        accountId: 'm1',
        messageId: 'email_AAMk+1=',
        attachmentId: 'att/2+3=',
      ),
      throwsA(isA<Exception>()),
    );
    expect(
      requested?.path,
      contains('/messages/AAMk%2B1%3D/attachments/att%2F2%2B3%3D'),
    );
  });
}
