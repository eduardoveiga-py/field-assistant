import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/inbox/email_offline_cache_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('cacheia e lê anexos offline no KV de forma idempotente respeitando limite de segurança Web', () async {
    const entryId = 'email_gmail_001';
    final att = {'attachmentId': 'att-42', 'name': 'mapa_territorio.pdf'};
    final key = EmailOfflineCacheService.buildAttachmentCacheKey(att);
    final bytes = Uint8List.fromList(
      utf8.encode('%PDF-1.4\nanexo teste\n%%EOF'),
    );

    expect(
      await EmailOfflineCacheService.isAttachmentCached(
        db: db,
        entryId: entryId,
        attachmentKey: key,
      ),
      isFalse,
    );

    final ref = await EmailOfflineCacheService.cacheAttachmentBytes(
      db: db,
      entryId: entryId,
      attachmentKey: key,
      fileName: 'mapa_territorio.pdf',
      mimeType: 'application/pdf',
      bytes: bytes,
      forceKvForTesting: true,
    );
    expect(ref.storedInKv, isTrue);
    expect(ref.sizeBytes, bytes.length);

    expect(
      await EmailOfflineCacheService.isAttachmentCached(
        db: db,
        entryId: entryId,
        attachmentKey: key,
      ),
      isTrue,
    );

    final loaded = await EmailOfflineCacheService.readCachedAttachmentBytes(
      db: db,
      entryId: entryId,
      attachmentKey: key,
    );
    expect(loaded, bytes);

    // Respeita limite seguro Web
    final huge = Uint8List(EmailOfflineCacheService.maxWebSingleBlobBytes + 10);
    await expectLater(
      EmailOfflineCacheService.cacheAttachmentBytes(
        db: db,
        entryId: entryId,
        attachmentKey: 'huge',
        fileName: 'huge.zip',
        mimeType: 'application/zip',
        bytes: huge,
        forceKvForTesting: true,
      ),
      throwsStateError,
    );
  });

  test('extrai imagens externas, salva imagens válidas offline e injeta data URI somente em exibição', () async {
    const entryId = 'email_html_002';
    const png1x1 = [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x48,
      0x44,
      0x52,
    ];
    const rawHtml =
        '<p>Olá!</p>'
        '<img src="https://cdn.example.com/banner.png" alt="banner">'
        '<img src="https://cdn.example.com/broken.png">'
        '<img src="cid:inline1">';

    final urls = EmailOfflineCacheService.extractRemoteImageUrls(rawHtml);
    expect(urls, [
      'https://cdn.example.com/banner.png',
      'https://cdn.example.com/broken.png',
    ]);

    final client = MockClient((req) async {
      if (req.url.toString() == 'https://cdn.example.com/banner.png') {
        return http.Response.bytes(
          png1x1,
          200,
          headers: {'content-type': 'image/png'},
        );
      }
      return http.Response('Not Found', 404);
    });

    final status = await EmailOfflineCacheService.cacheRemoteImagesForEmail(
      db: db,
      entryId: entryId,
      html: rawHtml,
      httpClient: client,
      forceKvForTesting: true,
    );

    expect(status.cachedImageCount, 1);
    expect(status.failedImageUrls, ['https://cdn.example.com/broken.png']);

    final resolvedHtml =
        await EmailOfflineCacheService.resolveOfflineHtmlWithCachedImages(
          db: db,
          entryId: entryId,
          html: rawHtml,
        );
    expect(resolvedHtml, contains('data:image/png;base64,'));
    expect(resolvedHtml, isNot(contains('https://cdn.example.com/banner.png')));
    // Imagem que falhou e CID permanecem preservados sem quebra
    expect(resolvedHtml, contains('https://cdn.example.com/broken.png'));
    expect(resolvedHtml, contains('cid:inline1'));
  });
}
