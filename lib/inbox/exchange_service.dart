import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' as drift;
import 'package:eas_client/eas_client.dart' as eas;
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';

import '../database/app_database.dart';
import 'email_html_sanitizer.dart';
import 'email_offline_cache_service.dart';
import 'exchange_attachment_reader.dart';
import 'jw_email_service.dart';
import 'email_contacts_manager.dart';

/// Exchange MVP: only read incoming changes. Never sends commands that mutate
/// the mailbox and never claims to apply or acknowledge device policies.
class ExchangeException implements Exception {
  final String message;
  const ExchangeException(this.message);
  @override
  String toString() => message;
}

class _NoRedirectClient extends http.BaseClient {
  final http.Client _inner;
  _NoRedirectClient(http.Client? inner) : _inner = inner ?? http.Client();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    // Never forward Authorization to a redirect target automatically.
    request.followRedirects = false;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

abstract class ExchangeSession {
  Future<String> inboxId();
  Future<List<eas.EasFolder>> mailFolders();
  Future<eas.SyncResult> readPage(String folder, String key);
  Future<void> sendMail({
    required String to,
    required String subject,
    required String body,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<Map<String, dynamic>> attachments = const [],
  });
  void close();
}

/// Extensão de escrita/leitura completa para Exchange ActiveSync (EAS 14.1+),
/// permitindo marcação lida/não lida, movimentação entre pastas, exclusão e envio idempotente.
abstract class ExchangeWriteSession extends ExchangeSession {
  Future<void> markEmailRead({
    required String folderId,
    required String serverId,
    required bool isRead,
    String? preferredSyncKey,
    void Function(String newSyncKey)? onSyncKeyAdvanced,
  });

  Future<String?> moveEmail({
    required String serverId,
    required String srcFolderId,
    required String dstFolderId,
  });

  Future<String?> deleteEmail({
    required String serverId,
    required String folderId,
    bool permanent = false,
    String? preferredSyncKey,
    void Function(String newSyncKey)? onSyncKeyAdvanced,
  });

  Future<String?> findMessageServerId({
    required String folderId,
    required String subject,
    DateTime? aroundDate,
  });

  Future<void> sendMailRich({
    required String to,
    required String subject,
    required String bodyText,
    String? bodyHtml,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<Map<String, dynamic>> attachments = const [],
    String? clientRequestId,
    String? replyToServerId,
    String? replyToCollectionId,
    String? forwardFromServerId,
    String? forwardFromCollectionId,
  });
}

class ExchangeProtocolSession implements ExchangeWriteSession {
  final eas.EasHttpClient _client;
  final String _username;

  ExchangeProtocolSession({
    required String host,
    required String username,
    required String password,
    required String deviceId,
    http.Client? httpClient,
  }) : _username = username,
       _client = eas.EasHttpClient(
         server: _validateHost(host),
         credentials: eas.BasicCredentials(
           username: username,
           password: password,
         ),
         deviceId: normalizeEasDeviceId(deviceId),
         deviceType: 'FieldAssistant',
         protocolVersion: '14.1',
         commandTimeout: const Duration(seconds: 45),
         maxResponseSize: 16 * 1024 * 1024,
         httpClient: _NoRedirectClient(httpClient),
       );

  /// Normaliza qualquer ID para 1..32 caracteres alfanuméricos exigidos pelo EAS (MS-ASHTTP 2.2.1.1.1.2.3).
  static String normalizeEasDeviceId(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    if (cleaned.isEmpty) return 'FieldAssistantDev1';
    return cleaned.length > 32 ? cleaned.substring(0, 32) : cleaned;
  }

  static String _validateHost(String value) {
    if (kIsWeb) {
      throw const ExchangeException(
        'Exchange não está disponível diretamente no navegador Web.',
      );
    }
    final host = value.trim().toLowerCase();
    final uri = Uri.tryParse('https://$host');
    if (uri == null ||
        uri.host != host ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(r'^[a-z0-9.-]+$').hasMatch(host)) {
      throw const ExchangeException(
        'Informe apenas o nome do servidor Exchange, sem https://, porta ou caminho.',
      );
    }
    return host;
  }

  @override
  Future<List<eas.EasFolder>> mailFolders() async {
    final folders = await eas.FolderSyncCommand(syncKey: '0').execute(_client);
    if (!folders.isSuccess) {
      throw ExchangeException(
        'Exchange recusou a listagem de pastas (código ${folders.status}).',
      );
    }
    final result = folders.addedFolders
        .where((f) => f.isMailFolder && f.serverId.isNotEmpty)
        .toList();
    if (result.where((f) => f.type == eas.EasFolderType.defaultInbox).length !=
            1 ||
        result.map((f) => f.serverId).toSet().length != result.length) {
      throw const ExchangeException(
        'Exchange não retornou uma lista de pastas de correio válida.',
      );
    }
    return result;
  }

  @override
  Future<String> inboxId() async => (await mailFolders())
      .singleWhere((f) => f.type == eas.EasFolderType.defaultInbox)
      .serverId;

  @override
  Future<eas.SyncResult> readPage(String folder, String key) => eas.SyncCommand(
    syncKey: key,
    collectionId: folder,
    protocolVersion: '14.1',
    windowSize: 10,
    // BodyPreference Type 2 = HTML (preserva formatação rica de e-mails JWPUB/jw.org).
    bodyType: 2,
    bodyTruncationSize: 262144,
  ).execute(_client);

  /// Leitura de anexos por intervalo via comando FetchAttachment do Exchange.
  Future<eas.ItemOperationsResult> readAttachmentRange(
    String reference,
    int start,
    int end,
  ) => eas.FetchAttachmentCommand(
    fileReference: reference,
    rangeStart: start,
    rangeEnd: end,
  ).execute(_client);

  /// Leitura completa de anexo sem Options/Range (fallback para servidores EAS que
  /// omitem Range/Total ou recusam intervalo parcial).
  Future<eas.ItemOperationsResult> readFullAttachment(String reference) =>
      eas.FetchAttachmentCommand(fileReference: reference).execute(_client);

  /// Baixa os bytes completos de um anexo Exchange validando tamanho e intervalos.
  Future<Uint8List> downloadAttachmentBytes(
    String fileReference, {
    int maxBytes = 15 * 1024 * 1024,
  }) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in ExchangeAttachmentReader.read(
      reference: fileReference,
      fetch: readAttachmentRange,
      fetchFull: readFullAttachment,
      maxBytes: maxBytes,
    )) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<String> _resolveActiveSyncKey(
    String folderId, {
    String? preferredSyncKey,
  }) async {
    if (preferredSyncKey != null &&
        preferredSyncKey.trim().isNotEmpty &&
        preferredSyncKey != '0') {
      return preferredSyncKey;
    }
    final initRes = await eas.SyncCommand(
      syncKey: '0',
      collectionId: folderId,
      protocolVersion: _client.protocolVersion,
    ).execute(_client);
    if (initRes.syncKey.isEmpty || initRes.syncKey == '0') {
      throw ExchangeException(
        'Exchange não retornou SyncKey inicial para pasta $folderId (código ${initRes.status}).',
      );
    }
    return initRes.syncKey;
  }

  Future<eas.SyncResult> _executeSyncCommandsWithRetry({
    required String folderId,
    required List<eas.SyncClientCommand> commands,
    String? preferredSyncKey,
    void Function(String newSyncKey)? onSyncKeyAdvanced,
  }) async {
    var syncKey = await _resolveActiveSyncKey(
      folderId,
      preferredSyncKey: preferredSyncKey,
    );
    var res = await eas.SyncCommand(
      syncKey: syncKey,
      collectionId: folderId,
      contentType: eas.SyncContentType.email,
      clientCommands: commands,
      protocolVersion: _client.protocolVersion,
    ).execute(_client);
    if (res.status == 3) {
      // SyncKey obsoleto -> renegocia SyncKey fresco com o servidor
      syncKey = await _resolveActiveSyncKey(folderId, preferredSyncKey: null);
      res = await eas.SyncCommand(
        syncKey: syncKey,
        collectionId: folderId,
        contentType: eas.SyncContentType.email,
        clientCommands: commands,
        protocolVersion: _client.protocolVersion,
      ).execute(_client);
    }
    if (res.status != 1) {
      throw ExchangeException(
        'Exchange recusou atualização na pasta $folderId (código ${res.status}).',
      );
    }
    if (res.syncKey.isNotEmpty && res.syncKey != '0') {
      onSyncKeyAdvanced?.call(res.syncKey);
    }
    return res;
  }

  @override
  Future<void> markEmailRead({
    required String folderId,
    required String serverId,
    required bool isRead,
    String? preferredSyncKey,
    void Function(String newSyncKey)? onSyncKeyAdvanced,
  }) async {
    await _executeSyncCommandsWithRetry(
      folderId: folderId,
      preferredSyncKey: preferredSyncKey,
      onSyncKeyAdvanced: onSyncKeyAdvanced,
      commands: [
        eas.SyncChangeItem(
          serverId: serverId,
          applicationData: eas.EmailSerializer.serializeReadFlag(isRead),
        ),
      ],
    );
  }

  @override
  Future<String?> moveEmail({
    required String serverId,
    required String srcFolderId,
    required String dstFolderId,
  }) async {
    if (srcFolderId == dstFolderId) return serverId;
    final results = await eas.MoveItemsCommand(
      serverIds: [serverId],
      srcFolderId: srcFolderId,
      dstFolderId: dstFolderId,
    ).execute(_client);
    if (results.isEmpty) {
      throw const ExchangeException(
        'Exchange não retornou resposta para MoveItems.',
      );
    }
    final first = results.first;
    if (first.status != 3) {
      // MS-ASCMD MoveItems: Status 3 == Success
      throw ExchangeException(
        'Exchange recusou mover mensagem (código ${first.status}).',
      );
    }
    return first.dstMsgId;
  }

  @override
  Future<String?> deleteEmail({
    required String serverId,
    required String folderId,
    bool permanent = false,
    String? preferredSyncKey,
    void Function(String newSyncKey)? onSyncKeyAdvanced,
  }) async {
    if (!permanent) {
      final folders = await mailFolders();
      final trashFolder = folders
          .where((f) => f.type == eas.EasFolderType.defaultDeletedItems)
          .firstOrNull;
      if (trashFolder != null && trashFolder.serverId != folderId) {
        return moveEmail(
          serverId: serverId,
          srcFolderId: folderId,
          dstFolderId: trashFolder.serverId,
        );
      }
    }
    await _executeSyncCommandsWithRetry(
      folderId: folderId,
      preferredSyncKey: preferredSyncKey,
      onSyncKeyAdvanced: onSyncKeyAdvanced,
      commands: [eas.SyncDeleteItem(serverId: serverId)],
    );
    return null;
  }

  @override
  Future<String?> findMessageServerId({
    required String folderId,
    required String subject,
    DateTime? aroundDate,
  }) async {
    try {
      final cleanSubj = subject.trim();
      if (cleanSubj.isEmpty) return null;
      final res = await eas.SearchCommand(
        query: cleanSubj,
        collectionId: folderId,
        rangeStart: 0,
        rangeEnd: 15,
      ).execute(_client);
      if (res.items.isEmpty) return null;
      for (final item in res.items) {
        final itemSubj =
            item.email?.subject.trim() ??
            item.properties?.childText('Email', 'Subject')?.trim() ??
            '';
        if (itemSubj.toLowerCase() == cleanSubj.toLowerCase()) {
          return item.longId;
        }
      }
      return res.items.first.longId;
    } catch (e, st) {
      AppLogger.debug(
        'Busca Exchange por ServerId falhou para "$subject": $e',
        st,
      );
      return null;
    }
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
  }) => sendMailRich(
    to: to,
    subject: subject,
    bodyText: body,
    from: from,
    cc: cc,
    bcc: bcc,
    attachments: attachments,
  );

  @override
  Future<void> sendMailRich({
    required String to,
    required String subject,
    required String bodyText,
    String? bodyHtml,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<Map<String, dynamic>> attachments = const [],
    String? clientRequestId,
    String? replyToServerId,
    String? replyToCollectionId,
    String? forwardFromServerId,
    String? forwardFromCollectionId,
  }) async {
    final clientId =
        (clientRequestId != null && clientRequestId.trim().isNotEmpty)
        ? clientRequestId.trim()
        : const Uuid().v4();
    final nowUtc = DateTime.now().toUtc();
    final sender = from ?? _username;
    final hasHtml = bodyHtml != null && bodyHtml.trim().isNotEmpty;

    final payload = StringBuffer()
      ..write('From: <$sender>\r\n')
      ..write('To: $to\r\n');
    if (cc.isNotEmpty) {
      payload.write('Cc: ${cc.join(", ")}\r\n');
    }
    if (bcc.isNotEmpty) {
      payload.write('Bcc: ${bcc.join(", ")}\r\n');
    }
    payload
      ..write('Subject: ${JwSmtpClient.encodeHeaderValue(subject)}\r\n')
      ..write('Date: ${JwSmtpClient.formatRfc2822Date(nowUtc)}\r\n')
      ..write('MIME-Version: 1.0\r\n');

    if (attachments.isEmpty && !hasHtml) {
      payload
        ..write('Content-Type: text/plain; charset=UTF-8\r\n')
        ..write('\r\n')
        ..write(bodyText);
    } else if (attachments.isEmpty && hasHtml) {
      final altBoundary =
          '===_EAS_ALT_${const Uuid().v4().replaceAll("-", "")}_===';
      payload
        ..write(
          'Content-Type: multipart/alternative; boundary="$altBoundary"\r\n\r\n',
        )
        ..write('--$altBoundary\r\n')
        ..write('Content-Type: text/plain; charset=UTF-8\r\n\r\n')
        ..write('$bodyText\r\n')
        ..write('--$altBoundary\r\n')
        ..write('Content-Type: text/html; charset=UTF-8\r\n\r\n')
        ..write('$bodyHtml\r\n')
        ..write('--$altBoundary--\r\n');
    } else {
      final boundary = '===_EAS_${const Uuid().v4().replaceAll("-", "")}_===';
      payload
        ..write('Content-Type: multipart/mixed; boundary="$boundary"\r\n')
        ..write('\r\n')
        ..write('--$boundary\r\n');
      if (hasHtml) {
        payload
          ..write('Content-Type: text/html; charset=UTF-8\r\n')
          ..write('Content-Transfer-Encoding: 8bit\r\n')
          ..write('\r\n')
          ..write(bodyHtml)
          ..write('\r\n');
      } else {
        payload
          ..write('Content-Type: text/plain; charset=UTF-8\r\n')
          ..write('Content-Transfer-Encoding: 8bit\r\n')
          ..write('\r\n')
          ..write(bodyText)
          ..write('\r\n');
      }

      for (final att in attachments) {
        final name = (att['name'] ?? 'anexo').toString();
        final base64Content = (att['base64'] ?? '').toString();
        final contentType = (att['contentType'] ?? 'application/octet-stream')
            .toString();
        if (base64Content.isNotEmpty) {
          payload
            ..write('--$boundary\r\n')
            ..write('Content-Type: $contentType; name="$name"\r\n')
            ..write('Content-Transfer-Encoding: base64\r\n')
            ..write('Content-Disposition: attachment; filename="$name"\r\n')
            ..write('\r\n')
            ..write(base64Content)
            ..write('\r\n');
        }
      }
      payload.write('--$boundary--\r\n');
    }

    final mime = payload.toString();
    if (replyToServerId != null &&
        replyToServerId.isNotEmpty &&
        replyToCollectionId != null &&
        replyToCollectionId.isNotEmpty) {
      try {
        await eas.SmartReplyCommand(
          clientId: clientId,
          serverId: replyToServerId,
          collectionId: replyToCollectionId,
          mimeContent: mime,
          saveInSentItems: true,
        ).execute(_client);
        return;
      } catch (e, st) {
        AppLogger.warning(
          'SmartReply Exchange falhou, enviando via SendMail padrão: $e',
          e,
          st,
        );
      }
    }
    if (forwardFromServerId != null &&
        forwardFromServerId.isNotEmpty &&
        forwardFromCollectionId != null &&
        forwardFromCollectionId.isNotEmpty) {
      try {
        await eas.SmartForwardCommand(
          clientId: clientId,
          serverId: forwardFromServerId,
          collectionId: forwardFromCollectionId,
          mimeContent: mime,
          saveInSentItems: true,
        ).execute(_client);
        return;
      } catch (e, st) {
        AppLogger.warning(
          'SmartForward Exchange falhou, enviando via SendMail padrão: $e',
          e,
          st,
        );
      }
    }

    await eas.SendMailCommand(
      clientId: clientId,
      mimeContent: mime,
      saveInSentItems: true,
    ).execute(_client);
  }

  @override
  void close() => _client.dispose();
}

String _digest(Object value) =>
    crypto.sha256.convert(utf8.encode(jsonEncode(value))).toString();

class ExchangeReadResult {
  final int saved;
  final bool moreAvailable;
  final int foldersRead;
  const ExchangeReadResult(
    this.saved,
    this.moreAvailable, {
    this.foldersRead = 1,
  });
}

class ExchangeReadService {
  final AppDatabase db;
  ExchangeReadService(this.db);

  /// Chave canônica no `AppKvStore` onde o SyncKey de uma pasta Exchange é armazenado.
  static String folderSyncKvKey(
    String host,
    String account,
    String deviceId,
    String folder,
  ) =>
      'eas_sync_${_digest([host.toLowerCase(), account.toLowerCase(), deviceId, folder])}';

  /// Saves previews only; not a complete mailbox backup. Each page, its
  /// outgoing sync queue records and its new Exchange key commit atomically.
  Future<ExchangeReadResult> sync({
    required ExchangeSession session,
    required String host,
    required String account,
    required String deviceId,
    int maxPages = 50,
    bool allMailFolders = false,
  }) async {
    if (maxPages < 1) throw ArgumentError.value(maxPages, 'maxPages');
    try {
      final folders = allMailFolders
          ? await session.mailFolders()
          : [
              eas.EasFolder(
                serverId: await session.inboxId(),
                parentId: '0',
                displayName: 'Caixa de entrada',
                type: eas.EasFolderType.defaultInbox,
              ),
            ];
      if (folders.isEmpty ||
          folders.any((f) => !f.isMailFolder || f.serverId.isEmpty) ||
          folders.map((f) => f.serverId).toSet().length != folders.length) {
        throw const ExchangeException(
          'Exchange retornou pastas de correio inválidas; nada foi apagado.',
        );
      }
      var totalSaved = 0;
      var anyMore = false;
      for (final mailFolder in folders) {
        final folder = mailFolder.serverId;
        final keyId = folderSyncKvKey(host, account, deviceId, folder);
        final row = await (db.select(
          db.appKvStore,
        )..where((t) => t.key.equals(keyId))).getSingleOrNull();
        var key = row?.value ?? '0';
        var saved = 0;
        var resetAttempted = false;
        var more = true;
        for (var page = 0; page < maxPages && more; page++) {
          final result = await session.readPage(folder, key);
          if (result.status == 3 && key != '0' && !resetAttempted) {
            key = '0';
            resetAttempted = true;
            continue;
          }
          if (result.status != 1 ||
              result.collectionId != folder ||
              result.syncKey.isEmpty ||
              result.syncKey == '0') {
            throw ExchangeException(
              'Exchange recusou a sincronização (código ${result.status}); mensagens locais preservadas.',
            );
          }
          if (result.moreAvailable && result.syncKey == key) {
            throw const ExchangeException(
              'Exchange não avançou a sincronização; mensagens locais preservadas.',
            );
          }
          final initial = key == '0';
          final changedIds = result.changedEmails
              .map((m) => m.serverId)
              .toSet();
          final changes = [...result.addedEmails, ...result.changedEmails];
          if (changes.any((m) => m.serverId.isEmpty)) {
            throw const ExchangeException(
              'Exchange retornou mensagem sem identificador; lote não salvo.',
            );
          }
          final pendingAttachmentCaches =
              <({String entryId, int index, Map<String, dynamic> att})>[];
          await db.transaction(() async {
            final now = DateTime.now();
            for (final item in changes) {
              final serverKey = _digest([
                host.toLowerCase(),
                account.toLowerCase(),
                folder,
                item.serverId,
              ]);
              // Preserve download references locally even though attachment bytes
              // are not imported yet. A partial Change with no attachment field
              // must never erase known references.
              if (item.attachments.isNotEmpty) {
                final refKey =
                    'eas_attachment_refs_${_digest([host.toLowerCase(), account.toLowerCase(), folder, item.serverId])}';
                final prior = await (db.select(
                  db.appKvStore,
                )..where((t) => t.key.equals(refKey))).getSingleOrNull();
                final savedRefs = <Map<String, dynamic>>[];
                if (prior != null) {
                  final decoded = jsonDecode(prior.value);
                  if (decoded is! Map ||
                      decoded['version'] != 1 ||
                      decoded['attachments'] is! List) {
                    throw const FormatException(
                      'Índice local de anexos inválido; lote preservado.',
                    );
                  }
                  for (final value in decoded['attachments'] as List) {
                    if (value is! Map) {
                      throw const FormatException(
                        'Índice local de anexos inválido.',
                      );
                    }
                    savedRefs.add(Map<String, dynamic>.from(value));
                  }
                }
                for (final attachment in item.attachments) {
                  final ref = attachment.fileReference;
                  final entry = <String, dynamic>{
                    'fileReference': ref,
                    'name': attachment.displayName,
                    'estimatedSize': attachment.estimatedSize,
                    'contentType': attachment.contentType,
                    'isInline': attachment.isInline,
                    'method': attachment.method,
                  };
                  final index = ref.isEmpty
                      ? -1
                      : savedRefs.indexWhere((e) => e['fileReference'] == ref);
                  if (index >= 0) {
                    savedRefs[index] = entry;
                  } else if (!savedRefs.any(
                    (e) => jsonEncode(e) == jsonEncode(entry),
                  )) {
                    savedRefs.add(entry);
                  }
                }
                await db
                    .into(db.appKvStore)
                    .insertOnConflictUpdate(
                      AppKvStoreCompanion.insert(
                        key: refKey,
                        value: jsonEncode({
                          'version': 1,
                          'host': host.toLowerCase(),
                          'account': account.toLowerCase(),
                          'folderId': folder,
                          'serverId': item.serverId,
                          'attachments': savedRefs,
                        }),
                        updatedAt: drift.Value(now),
                      ),
                    );
              }
              // Change responses can be partial; keep previous snapshots rather
              // than replacing them with blank fields.
              final data = [
                item.subject,
                item.from,
                item.to,
                item.body,
                item.bodyTruncated,
                item.dateReceived?.toIso8601String(),
                item.attachments.length,
              ];
              final id =
                  'email_eas_${_digest([host.toLowerCase(), account.toLowerCase(), folder, item.serverId, data])}';
              if (changedIds.contains(item.serverId)) {
                final matchedByServerKey =
                    await (db.select(db.inboxEntries)
                          ..where((t) => t.metadata.like('%$serverKey%')))
                        .getSingleOrNull();
                if (matchedByServerKey != null &&
                    matchedByServerKey.metadata.isNotEmpty) {
                  try {
                    final existingMeta = Map<String, dynamic>.from(
                      jsonDecode(matchedByServerKey.metadata) as Map,
                    );
                    final existingEmailRaw = existingMeta['email'];
                    if (existingEmailRaw is Map) {
                      final existingEmail = Map<String, dynamic>.from(
                        existingEmailRaw,
                      );
                      if (existingMeta['pendingRelay'] != true &&
                          ((existingEmail['isRead'] as bool? ?? false) !=
                                  item.read ||
                              existingEmail['remoteId'] != item.serverId ||
                              existingMeta['easServerId'] != item.serverId)) {
                        existingEmail['isRead'] = item.read;
                        existingEmail['remoteId'] = item.serverId;
                        existingEmail['folderId'] = folder;
                        existingEmail['folderName'] = mailFolder.displayName;
                        existingMeta['email'] = existingEmail;
                        existingMeta['easServerId'] = item.serverId;
                        existingMeta['easCollectionId'] = folder;
                        final nextRev = matchedByServerKey.revision + 1;
                        await (db.update(
                              db.inboxEntries,
                            )..where((t) => t.id.equals(matchedByServerKey.id)))
                            .write(
                              InboxEntriesCompanion(
                                metadata: drift.Value(jsonEncode(existingMeta)),
                                updatedAt: drift.Value(now),
                                revision: drift.Value(nextRev),
                              ),
                            );
                        final updatedRow =
                            await (db.select(db.inboxEntries)..where(
                                  (t) => t.id.equals(matchedByServerKey.id),
                                ))
                                .getSingle();
                        await db
                            .into(db.syncQueue)
                            .insert(
                              SyncQueueCompanion.insert(
                                id: const Uuid().v4(),
                                entityType: 'inbox_entries',
                                entityId: matchedByServerKey.id,
                                operation: 'UPDATE',
                                payload: jsonEncode(
                                  SyncTimestamp.normalizeMapDates(
                                    updatedRow.toJson(),
                                  ),
                                ),
                                createdAt: now,
                              ),
                            );
                      }
                    }
                  } catch (_) {}
                  continue;
                }
              }
              final exists = await (db.select(
                db.inboxEntries,
              )..where((t) => t.id.equals(id))).getSingleOrNull();
              if (exists != null) {
                if (exists.metadata.isNotEmpty) {
                  try {
                    final existingMeta = Map<String, dynamic>.from(
                      jsonDecode(exists.metadata) as Map,
                    );
                    final existingEmailRaw = existingMeta['email'];
                    if (existingEmailRaw is Map) {
                      final existingEmail = Map<String, dynamic>.from(
                        existingEmailRaw,
                      );
                      if ((existingEmail['isRead'] as bool? ?? false) !=
                          item.read) {
                        existingEmail['isRead'] = item.read;
                        existingMeta['email'] = existingEmail;
                        await (db.update(
                          db.inboxEntries,
                        )..where((t) => t.id.equals(exists.id))).write(
                          InboxEntriesCompanion(
                            metadata: drift.Value(jsonEncode(existingMeta)),
                            updatedAt: drift.Value(now),
                            revision: drift.Value(exists.revision + 1),
                          ),
                        );
                      }
                    }
                  } catch (_) {}
                }
                continue;
              }
              final body = item.body ?? '';
              final attachmentsList = item.attachments.map((att) {
                final name = att.displayName.isNotEmpty
                    ? att.displayName
                    : (att.fileReference.isNotEmpty
                          ? att.fileReference
                          : 'anexo');
                final ct = att.contentType?.toLowerCase() ?? '';
                final type = ct.contains('pdf')
                    ? 'pdf'
                    : (ct.contains('image') ||
                              ct.contains('png') ||
                              ct.contains('jpeg') ||
                              ct.contains('jpg')
                          ? 'image'
                          : (ct.contains('word') || ct.contains('doc')
                                ? 'doc'
                                : 'file'));
                return {
                  'name': name,
                  'fileReference': att.fileReference,
                  'size': att.estimatedSize,
                  'contentType': att.contentType,
                  'mimeType': att.contentType ?? 'application/octet-stream',
                  'type': type,
                  'isInline': att.isInline,
                  if (att.contentId != null && att.contentId!.isNotEmpty)
                    'contentId': att.contentId,
                };
              }).toList();

              for (var ai = 0; ai < attachmentsList.length; ai++) {
                final attMap = attachmentsList[ai];
                final ref = attMap['fileReference']?.toString() ?? '';
                if (ref.isNotEmpty) {
                  pendingAttachmentCaches.add((
                    entryId: id,
                    index: ai,
                    att: attMap,
                  ));
                }
              }

              final isHtmlBody =
                  item.bodyType == 2 || EmailHtmlSanitizer.looksLikeHtml(body);
              final plainBody = isHtmlBody
                  ? EmailHtmlSanitizer.extractPlainText(body)
                  : body;

              final message = JwEmailMessage(
                folderId: folder,
                folderName: mailFolder.displayName,
                id: id.substring('email_'.length),
                subject: item.subject.isEmpty ? '(Sem assunto)' : item.subject,
                from: item.from,
                to: item.to,
                accountEmail: account.toLowerCase(),
                date: item.dateReceived ?? now,
                bodyHtml: isHtmlBody ? body : null,
                bodyText: plainBody,
                attachments: attachmentsList,
                isRead: item.read,
                isPermanentRetained: false,
              );
              await EmailContactsManager.recordSender(db, item.from);
              final emailJson = Map<String, dynamic>.from(message.toJson())
                ..['remoteId'] = item.serverId;
              final metadata = {
                'email': emailJson,
                'exchangePreview': true,
                'exchangeMail': true,
                'exchangeServerKey': serverKey,
                'easServerId': item.serverId,
                'easCollectionId': folder,
                'bodyMayBeIncomplete': item.body == null || item.bodyTruncated,
                'attachmentCount': item.attachments.length,
              };
              await db
                  .into(db.inboxEntries)
                  .insert(
                    InboxEntriesCompanion.insert(
                      id: id,
                      content: '${message.subject}\n\n$plainBody',
                      sourceType: const drift.Value('email'),
                      suggestedCategory: const drift.Value('email_jw'),
                      capturedAt: message.date,
                      metadata: drift.Value(jsonEncode(metadata)),
                      createdAt: now,
                      updatedAt: now,
                    ),
                  );
              // Do not advance the EAS key if durable cross-device queueing fails.
              final inserted = await (db.select(
                db.inboxEntries,
              )..where((t) => t.id.equals(id))).getSingle();
              await db
                  .into(db.syncQueue)
                  .insert(
                    SyncQueueCompanion.insert(
                      id: const Uuid().v4(),
                      entityType: 'inbox_entries',
                      entityId: id,
                      operation: 'INSERT',
                      payload: jsonEncode(
                        SyncTimestamp.normalizeMapDates(inserted.toJson()),
                      ),
                      createdAt: now,
                    ),
                  );
              saved++;
            }
            // Exclusões remotas ou expiração de janela no Exchange não apagam
            // prévias locais (invariante preservado em exchange_read_test.dart).
            await db
                .into(db.appKvStore)
                .insertOnConflictUpdate(
                  AppKvStoreCompanion.insert(
                    key: keyId,
                    value: result.syncKey,
                    updatedAt: drift.Value(now),
                  ),
                );
          });
          if (session is ExchangeProtocolSession &&
              pendingAttachmentCaches.isNotEmpty) {
            const maxSingleBytes = 2 * 1024 * 1024;
            const maxCumulativePerEmail = 5 * 1024 * 1024;
            final bytesByEntry = <String, int>{};
            for (final req in pendingAttachmentCaches) {
              final ref = req.att['fileReference']?.toString() ?? '';
              final estSize = (req.att['size'] as num?)?.toInt() ?? 0;
              final isInline = req.att['isInline'] as bool? ?? false;
              final alreadyForEmail = bytesByEntry[req.entryId] ?? 0;
              if (ref.isEmpty ||
                  (!isInline && estSize > maxSingleBytes) ||
                  (alreadyForEmail + estSize > maxCumulativePerEmail)) {
                continue;
              }
              try {
                final bytes = await session.downloadAttachmentBytes(
                  ref,
                  maxBytes: maxSingleBytes,
                );
                if (bytes.isEmpty) continue;
                bytesByEntry[req.entryId] = alreadyForEmail + bytes.length;
                final attKey = EmailOfflineCacheService.buildAttachmentCacheKey(
                  req.att,
                  index: req.index,
                );
                await EmailOfflineCacheService.cacheAttachmentBytes(
                  db: db,
                  entryId: req.entryId,
                  attachmentKey: attKey,
                  fileName: req.att['name']?.toString() ?? 'anexo',
                  mimeType:
                      req.att['mimeType']?.toString() ??
                      'application/octet-stream',
                  bytes: bytes,
                );
              } catch (e, st) {
                AppLogger.warning(
                  'Falha ao pré-baixar anexo Exchange (${req.att['name']}): $e',
                  e,
                  st,
                );
              }
            }
          }
          key = result.syncKey;
          // EAS initial key negotiation is followed by a fetch even if the first
          // response has no MoreAvailable flag.
          more =
              (initial && result.syncKey.isNotEmpty && result.syncKey != '0') ||
              result.moreAvailable;
        }
        totalSaved += saved;
        anyMore = anyMore || more;
      }
      return ExchangeReadResult(
        totalSaved,
        anyMore,
        foldersRead: folders.length,
      );
    } on ExchangeException {
      rethrow;
    } on eas.EasRemoteWipeException {
      throw const ExchangeException(
        'O servidor solicita ação de segurança no dispositivo. Procure o administrador; nada foi apagado ou confirmado pelo aplicativo.',
      );
    } on eas.EasAuthException {
      throw const ExchangeException(
        'Autenticação Exchange recusada. Confirme o método de acesso permitido com o administrador.',
      );
    } on eas.EasForbiddenException {
      throw const ExchangeException(
        'Acesso Exchange negado. Confirme a permissão para este dispositivo com o administrador.',
      );
    } on eas.EasCommandException catch (e) {
      if (e.requiresProvisioning) {
        throw const ExchangeException(
          'O servidor exige políticas de dispositivo que este aplicativo ainda não aplica. Procure o administrador.',
        );
      }
      throw ExchangeException(
        'Falha no comando Exchange (HTTP ${e.statusCode ?? '-'}, código ${e.easStatus ?? '-'}).',
      );
    } on TimeoutException {
      throw const ExchangeException('Tempo esgotado na conexão Exchange.');
    } catch (_) {
      throw const ExchangeException(
        'Não foi possível conectar ou ler o Exchange. Confira o servidor, a rede e a autenticação.',
      );
    } finally {
      session.close();
    }
  }
}
