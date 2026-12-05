import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:eas_client/eas_client.dart' as eas;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../appointments/google_calendar_provider.dart';
import '../core/app_logger.dart';
import '../core/biometric_auth_service.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import 'email_account_model.dart';
import 'email_contacts_manager.dart';
import 'exchange_service.dart';
import 'gmail_oauth_service.dart';
import 'jw_email_service.dart';
import 'microsoft_oauth_service.dart';
import 'oauth_token_store.dart';

/// Resultado da tentativa de reivindicação e execução de ações delegadas via E2EE.
class DelegatedRelayProcessResult {
  final int claimedAndExecuted;
  final int failedPermanent;
  final int skippedNoCredentials;
  final List<String> warnings;

  const DelegatedRelayProcessResult({
    this.claimedAndExecuted = 0,
    this.failedPermanent = 0,
    this.skippedNoCredentials = 0,
    this.warnings = const [],
  });

  bool get didMutate => claimedAndExecuted > 0 || failedPermanent > 0;
}

/// Serviço de relay delegado E2EE entre dispositivos para operações de E-mail e Agenda.
///
/// Permite que qualquer dispositivo autenticado no Supabase + 24 palavras (inclusive Web
/// ou aparelhos secundários sem credenciais locais Exchange/IMAP/SMTP/OAuth) execute
/// leitura, movimentação, exclusão, resposta, encaminhamento e envio otimista:
/// 1) Atualiza `inbox_entries` e enfileira uma ação idempotente em `email_remote_actions`;
/// 2) Sincroniza imediatamente ambos com outros dispositivos via E2EE;
/// 3) Quando um dispositivo que possui as credenciais locais sincroniza, reivindica
///    a ação com lock otimista (`claimedByDeviceId` + `clientRequestId`), efetiva no
///    servidor oficial (`Exchange`, `Gmail`, `MS Graph`, `IMAP/SMTP`, `Google Calendar`)
///    e reconcilia o estado (`executed` / `failed` + `remoteId`) de volta via E2EE.
class DelegatedEmailRelayService {
  static const String secureDeviceIdKey = 'delegated_relay_device_id_v1';
  static const String localFallbackDeviceIdKey =
      '_local_delegated_device_id_v1';
  static const int maxRelayPayloadChars = 700000;
  static const int maxTransientAttempts = 3;

  final AppDatabase db;
  final String? deviceIdOverride;
  final FlutterSecureStorage secureStorage;
  final OAuthTokenStore tokenStore;
  final ExchangeWriteSession Function(
    EmailAccount acc,
    String password,
    String deviceId,
  )?
  exchangeSessionFactory;
  final Future<String?> Function(String accountId)? passwordReaderOverride;
  final Future<bool> Function(EmailAccount acc)? oauthCredentialCheckerOverride;
  final Future<ExternalEventDeleteResult> Function(
    String externalEventId,
    String? calendarId,
  )?
  calendarDeleteExecutor;
  final GmailOAuthService? gmailService;
  final MicrosoftOAuthService? microsoftService;
  final JwEmailService? jwEmailService;

  DelegatedEmailRelayService(
    this.db, {
    this.deviceIdOverride,
    FlutterSecureStorage? secureStorage,
    OAuthTokenStore? tokenStore,
    this.exchangeSessionFactory,
    this.passwordReaderOverride,
    this.oauthCredentialCheckerOverride,
    this.calendarDeleteExecutor,
    this.gmailService,
    this.microsoftService,
    this.jwEmailService,
  }) : secureStorage = secureStorage ?? const FlutterSecureStorage(),
       tokenStore =
           tokenStore ??
           OAuthTokenStore(
             secureStorage: secureStorage ?? const FlutterSecureStorage(),
           );

  /// Resolve ou gera um identificador persistente e exclusivo deste dispositivo.
  Future<String> resolveDeviceId() async {
    if (deviceIdOverride != null && deviceIdOverride!.trim().isNotEmpty) {
      return deviceIdOverride!.trim();
    }
    try {
      final stored = await secureStorage.read(key: secureDeviceIdKey);
      if (stored != null && stored.trim().isNotEmpty) {
        return stored.trim();
      }
    } catch (e, st) {
      AppLogger.debug(
        'Leitura de deviceId delegado no storage seguro indisponível: $e',
        st,
      );
    }
    final kvRow = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(localFallbackDeviceIdKey))).getSingleOrNull();
    if (kvRow != null && kvRow.value.trim().isNotEmpty) {
      return kvRow.value.trim();
    }
    final generated = const Uuid().v4();
    try {
      await secureStorage.write(key: secureDeviceIdKey, value: generated);
    } catch (e, st) {
      AppLogger.debug(
        'Escrita de deviceId delegado no storage seguro falhou; usando fallback local: $e',
        st,
      );
    }
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: localFallbackDeviceIdKey,
            value: generated,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    return generated;
  }

  static String canonicalActionType(String rawType) {
    return switch (rawType.trim().toLowerCase()) {
      'read' || 'email_read' => 'email_read',
      'move' || 'email_move' => 'email_move',
      'delete' || 'email_delete' => 'email_delete',
      'send' || 'email_send' => 'email_send',
      'reply' || 'email_reply' => 'email_reply',
      'forward' || 'email_forward' => 'email_forward',
      'calendar_delete' => 'calendar_delete',
      _ => rawType.trim().toLowerCase(),
    };
  }

  static String normalizeEntryId(String messageOrEntryId) {
    final clean = messageOrEntryId.trim();
    if (clean.startsWith('email_')) return clean;
    return 'email_$clean';
  }

  /// Normaliza o e-mail/ID de entrada e enfileira uma mutação remota E2EE (`email_read`,
  /// `email_move`, `email_delete`), marcando o item local como pendente de relay.
  Future<String> enqueueEmailMutation({
    required JwEmailMessage msg,
    required EmailAccount acc,
    required String actionType,
    bool? isRead,
    String? targetFolderName,
    bool permanent = false,
    String? remoteIdOverride,
    String? easServerId,
    String? easCollectionId,
  }) async {
    final canonicalAction = canonicalActionType(actionType);
    final entryId = normalizeEntryId(msg.id);
    final now = DateTime.now().toUtc();

    final row = await _findInboxEntryRow(msg.id);
    String? metaEasServerId = easServerId;
    String? metaEasCollectionId = easCollectionId;
    String? metaRemoteId = remoteIdOverride;
    if (row != null && row.metadata.isNotEmpty) {
      try {
        final meta = jsonDecode(row.metadata) as Map<String, dynamic>;
        metaEasServerId ??= meta['easServerId']?.toString();
        metaEasCollectionId ??= meta['easCollectionId']?.toString();
        final emailRaw = meta['email'];
        if (emailRaw is Map) {
          metaRemoteId ??= emailRaw['remoteId']?.toString();
        }
      } catch (e, st) {
        AppLogger.debug(
          'Metadados ausentes ou inválidos ao preparar relay para ${msg.id}: $e',
          st,
        );
      }
    }

    final payload = <String, dynamic>{
      'entryId': entryId,
      'messageId': msg.id,
      'accountId': acc.id,
      'accountEmail': acc.email,
      'protocol': acc.incomingProtocol,
      'remoteId':
          metaRemoteId ??
          (msg.id.startsWith('email_') ? msg.id.substring(6) : msg.id),
      'remoteUid': msg.remoteUid,
      'mailboxPath': msg.folderId ?? msg.folderName ?? 'INBOX',
      if (metaEasServerId != null && metaEasServerId.isNotEmpty)
        'easServerId': metaEasServerId,
      if (metaEasCollectionId != null && metaEasCollectionId.isNotEmpty)
        'easCollectionId': metaEasCollectionId,
      'action': canonicalAction,
      'isRead': isRead ?? msg.isRead,
      'targetFolderName':
          targetFolderName ?? msg.folderName ?? 'Caixa de Entrada',
      'permanent': permanent,
      'subject': msg.subject,
      'attempts': 0,
    };

    final payloadJson = jsonEncode(payload);
    final actionId = await _upsertPendingRelayAction(
      accountId: acc.id,
      actionType: canonicalAction,
      targetEntryId: entryId,
      payloadJson: payloadJson,
      now: now,
    );

    if (row != null) {
      await _setInboxEntryRelayState(
        row,
        pendingRelay: true,
        relayActionId: actionId,
        clearError: true,
      );
    }
    return actionId;
  }

  /// Cria rascunho/mensagem otimista em `Enviadas`/`Enviados`, enfileira em `email_remote_actions`
  /// para envio real via dispositivo autenticado e publica ambos na fila E2EE.
  Future<({String entryId, String actionId})> enqueueEmailSend({
    required EmailAccount acc,
    JwEmailMessage? existingDraft,
    String actionType = 'email_send',
    required String to,
    List<String> cc = const [],
    List<String> bcc = const [],
    required String subject,
    required String bodyText,
    String? finalHtmlBody,
    String? localHtmlBody,
    List<Map<String, dynamic>> attachments = const [],
    List<String> tags = const [],
    String? replyToServerId,
    String? replyToCollectionId,
    String? forwardFromServerId,
    String? forwardFromCollectionId,
  }) async {
    final canonicalAction = canonicalActionType(actionType);
    final now = DateTime.now().toUtc();
    final msgId = existingDraft?.id ?? const Uuid().v4();
    final entryId = normalizeEntryId(msgId);
    final clientRequestId = const Uuid().v4();
    final actionId = const Uuid().v4();

    final sanitizedAttachments =
        JwEmailMessage.sanitizeAttachmentsForPersistence(attachments);

    final payloadMap = <String, dynamic>{
      'entryId': entryId,
      'messageId': msgId,
      'accountId': acc.id,
      'accountEmail': acc.email,
      'protocol': acc.outgoingProtocol.isNotEmpty
          ? acc.outgoingProtocol
          : acc.incomingProtocol,
      'incomingProtocol': acc.incomingProtocol,
      'from': acc.email,
      'to': to,
      'cc': cc,
      'bcc': bcc,
      'subject': subject,
      'bodyText': bodyText,
      if (finalHtmlBody != null && finalHtmlBody.isNotEmpty)
        'bodyHtml': finalHtmlBody,
      if (localHtmlBody != null && localHtmlBody.isNotEmpty)
        'localHtmlBody': localHtmlBody,
      'attachments': sanitizedAttachments,
      'tags': tags,
      if (replyToServerId != null && replyToServerId.isNotEmpty)
        'replyToServerId': replyToServerId,
      if (replyToCollectionId != null && replyToCollectionId.isNotEmpty)
        'replyToCollectionId': replyToCollectionId,
      if (forwardFromServerId != null && forwardFromServerId.isNotEmpty)
        'forwardFromServerId': forwardFromServerId,
      if (forwardFromCollectionId != null && forwardFromCollectionId.isNotEmpty)
        'forwardFromCollectionId': forwardFromCollectionId,
      'clientRequestId': clientRequestId,
      'attempts': 0,
    };

    final payloadJson = jsonEncode(payloadMap);
    if (payloadJson.length > maxRelayPayloadChars) {
      throw const FormatException(
        'Os anexos ultrapassam o limite seguro (~700 KB) para envio diferido via E2EE entre dispositivos.',
      );
    }

    final sentFolderName = acc.incomingProtocol == 'exchange'
        ? 'Enviados'
        : 'Enviadas';
    final sentMsg = JwEmailMessage(
      id: msgId,
      accountEmail: acc.email,
      folderName: sentFolderName,
      subject: subject,
      from: acc.email,
      to: to,
      cc: cc,
      bcc: bcc,
      date: now,
      bodyText: bodyText,
      bodyHtml: (localHtmlBody != null && localHtmlBody.isNotEmpty)
          ? localHtmlBody
          : (finalHtmlBody?.isNotEmpty == true ? finalHtmlBody : null),
      attachments: sanitizedAttachments,
      isRead: true,
      isDraft: false,
      isPermanentRetained: true,
      tags: tags,
    );

    final emailJson = sentMsg.toJson();
    emailJson['isLocalSentOnly'] = true;

    final existingRow = await _findInboxEntryRow(msgId);
    final isUpdate = existingRow != null;
    final nextEntryRev = (existingRow?.revision ?? 0) + 1;
    final meta = <String, dynamic>{
      'permanentRetention': true,
      'isDraft': false,
      'sentAt': now.toIso8601String(),
      'protocol': acc.incomingProtocol,
      if (acc.incomingProtocol == 'exchange') 'exchangeMail': true,
      'pendingRelay': true,
      'relayActionId': actionId,
      'clientRequestId': clientRequestId,
      'email': emailJson,
    };

    final cleanPreview = '$subject\n\n$bodyText'.trim();
    final actionEntry = EmailRemoteActionEntry(
      id: actionId,
      accountId: acc.id,
      actionType: canonicalAction,
      targetEntryId: entryId,
      payloadJson: payloadJson,
      clientRequestId: clientRequestId,
      status: 'pending',
      claimedByDeviceId: null,
      claimedAt: null,
      executedAt: null,
      errorMessage: null,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      if (existingDraft != null) {
        final draftKey = 'email_draft_${existingDraft.id}';
        if (draftKey != entryId) {
          final draftRow = await (db.select(
            db.inboxEntries,
          )..where((t) => t.id.equals(draftKey))).getSingleOrNull();
          if (draftRow != null) {
            final delDraft = draftRow.copyWith(
              deletedAt: drift.Value(now),
              updatedAt: now,
              revision: draftRow.revision + 1,
            );
            await db.update(db.inboxEntries).replace(delDraft);
            await _enqueueSyncRow(
              entityType: 'inbox_entries',
              entityId: draftKey,
              operation: 'DELETE',
              rowJson: delDraft.toJson(),
              baseJson: draftRow.toJson(),
              now: now,
            );
          }
        }
      }

      final companion = InboxEntriesCompanion.insert(
        id: entryId,
        content: cleanPreview,
        sourceType: const drift.Value('email'),
        suggestedCategory: drift.Value(
          acc.incomingProtocol == 'exchange' ? 'email_jw' : 'email',
        ),
        attachments: drift.Value(jsonEncode(sanitizedAttachments)),
        capturedAt: now,
        metadata: drift.Value(jsonEncode(meta)),
        createdAt: isUpdate ? existingRow.createdAt : now,
        updatedAt: now,
        revision: drift.Value(nextEntryRev),
      );
      await db.into(db.inboxEntries).insertOnConflictUpdate(companion);
      final persisted = await (db.select(
        db.inboxEntries,
      )..where((t) => t.id.equals(entryId))).getSingle();
      await _enqueueSyncRow(
        entityType: 'inbox_entries',
        entityId: entryId,
        operation: isUpdate ? 'UPDATE' : 'INSERT',
        rowJson: persisted.toJson(),
        baseJson: existingRow?.toJson(),
        now: now,
      );

      await db.into(db.emailRemoteActions).insert(actionEntry);
      await _enqueueSyncRow(
        entityType: 'email_remote_actions',
        entityId: actionId,
        operation: 'INSERT',
        rowJson: actionEntry.toJson(),
        now: now,
      );
    });

    for (final rcpt in [...JwSmtpClient.parseRecipients(to), ...cc, ...bcc]) {
      await EmailContactsManager.saveContact(
        db,
        email: rcpt,
        source: 'sent_recipient',
      );
    }

    return (entryId: entryId, actionId: actionId);
  }

  /// Enfileira exclusão remota de evento Google Calendar via E2EE quando o dispositivo
  /// atual ainda não possui autorização OAuth do calendário.
  Future<String> enqueueCalendarDelete({
    required String externalEventId,
    String? calendarId,
    String? externalAccount,
    String? localEventRowId,
  }) async {
    final now = DateTime.now().toUtc();
    final actionId = const Uuid().v4();
    final clientRequestId = const Uuid().v4();
    final payloadJson = jsonEncode({
      'externalEventId': externalEventId,
      if (calendarId != null && calendarId.isNotEmpty) 'calendarId': calendarId,
      if (externalAccount != null && externalAccount.isNotEmpty)
        'externalAccount': externalAccount,
      if (localEventRowId != null && localEventRowId.isNotEmpty)
        'localEventRowId': localEventRowId,
      'attempts': 0,
    });
    final action = EmailRemoteActionEntry(
      id: actionId,
      accountId: externalAccount?.trim().isNotEmpty == true
          ? externalAccount!.trim()
          : 'google_calendar',
      actionType: 'calendar_delete',
      targetEntryId: externalEventId,
      payloadJson: payloadJson,
      clientRequestId: clientRequestId,
      status: 'pending',
      claimedByDeviceId: null,
      claimedAt: null,
      executedAt: null,
      errorMessage: null,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.into(db.emailRemoteActions).insert(action);
      await _enqueueSyncRow(
        entityType: 'email_remote_actions',
        entityId: actionId,
        operation: 'INSERT',
        rowJson: action.toJson(),
        now: now,
      );
    });
    return actionId;
  }

  /// Verifica se este dispositivo possui credenciais locais capazes de executar [action].
  Future<bool> canExecuteActionLocally(
    EmailRemoteActionEntry action,
    List<EmailAccount> accounts,
  ) async {
    if (action.actionType == 'calendar_delete') {
      if (calendarDeleteExecutor != null) return true;
      return GoogleCalendarProvider().isAuthorized();
    }

    final payload = _decodePayload(action.payloadJson);
    final acc = _resolveAccount(action, payload, accounts);
    if (acc == null || !acc.isActive) return false;

    final protocol = acc.incomingProtocol;
    final outgoing = acc.outgoingProtocol.isNotEmpty
        ? acc.outgoingProtocol
        : protocol;
    final isSendAction =
        action.actionType == 'email_send' ||
        action.actionType == 'email_reply' ||
        action.actionType == 'email_forward';
    final effectiveProtocol = isSendAction ? outgoing : protocol;

    if (effectiveProtocol == 'gmail_api' ||
        effectiveProtocol == 'microsoft_graph') {
      if (oauthCredentialCheckerOverride != null) {
        return oauthCredentialCheckerOverride!(acc);
      }
      final bundle = await tokenStore.readTokenBundle(acc.id);
      if (bundle == null) return false;
      if (!bundle.isExpiredOrExpiringSoon && bundle.accessToken.isNotEmpty) {
        return true;
      }
      return (bundle.refreshToken?.trim().isNotEmpty ?? false);
    }

    if (kIsWeb &&
        exchangeSessionFactory == null &&
        (effectiveProtocol == 'exchange' ||
            effectiveProtocol == 'imap' ||
            effectiveProtocol == 'smtp')) {
      return false;
    }

    final pass = await _readAccountPassword(acc);
    return pass != null && pass.trim().isNotEmpty;
  }

  /// Varre `email_remote_actions`, reivindica com lease otimista as ações cujas
  /// credenciais existam neste dispositivo, executa no servidor oficial e grava o resultado.
  Future<DelegatedRelayProcessResult> processPendingRelayActions({
    bool interactive = false,
    Duration claimLease = const Duration(minutes: 2),
  }) async {
    final now = DateTime.now().toUtc();
    final myDeviceId = await resolveDeviceId();
    final rows =
        await (db.select(db.emailRemoteActions)
              ..where(
                (t) =>
                    t.deletedAt.isNull() &
                    (t.status.equals('pending') | t.status.equals('claimed')),
              )
              ..orderBy([(t) => drift.OrderingTerm.asc(t.createdAt)]))
            .get();

    if (rows.isEmpty) {
      return const DelegatedRelayProcessResult();
    }

    final accounts = await EmailAccountsManager.loadAccounts(db);
    var executedCount = 0;
    var failedCount = 0;
    var skippedNoCreds = 0;
    final warnings = <String>[];

    for (final row in rows) {
      final isExpiredClaim =
          row.status == 'claimed' &&
          row.claimedAt != null &&
          now.difference(row.claimedAt!.toUtc()) > claimLease;
      if (row.status == 'claimed' && !isExpiredClaim) {
        continue;
      }

      if (!await canExecuteActionLocally(row, accounts)) {
        skippedNoCreds++;
        continue;
      }

      // Reivindica atomicamente localmente antes da chamada ao servidor remoto.
      final claimedRow = row.copyWith(
        status: 'claimed',
        claimedByDeviceId: drift.Value(myDeviceId),
        claimedAt: drift.Value(now),
        updatedAt: now,
        revision: row.revision + 1,
      );
      await db.transaction(() async {
        await db.update(db.emailRemoteActions).replace(claimedRow);
        await _enqueueSyncRow(
          entityType: 'email_remote_actions',
          entityId: claimedRow.id,
          operation: 'UPDATE',
          rowJson: claimedRow.toJson(),
          baseJson: row.toJson(),
          now: now,
        );
      });

      final payload = _decodePayload(row.payloadJson);
      final acc = _resolveAccount(row, payload, accounts);

      try {
        await _executeClaimedAction(
          claimedRow,
          payload,
          acc: acc,
          myDeviceId: myDeviceId,
          interactive: interactive,
        );
        final doneAt = DateTime.now().toUtc();
        final doneRow = claimedRow.copyWith(
          status: 'executed',
          executedAt: drift.Value(doneAt),
          errorMessage: const drift.Value(null),
          updatedAt: doneAt,
          revision: claimedRow.revision + 1,
        );
        await db.transaction(() async {
          await db.update(db.emailRemoteActions).replace(doneRow);
          await _enqueueSyncRow(
            entityType: 'email_remote_actions',
            entityId: doneRow.id,
            operation: 'UPDATE',
            rowJson: doneRow.toJson(),
            baseJson: claimedRow.toJson(),
            now: doneAt,
          );
        });
        if (row.targetEntryId != null &&
            row.targetEntryId!.isNotEmpty &&
            row.actionType != 'calendar_delete') {
          final entryRow = await _findInboxEntryRow(row.targetEntryId!);
          if (entryRow != null) {
            await _setInboxEntryRelayState(
              entryRow,
              pendingRelay: false,
              executedByDeviceId: myDeviceId,
              clearError: true,
            );
          }
        }
        executedCount++;
      } catch (e, st) {
        final errAt = DateTime.now().toUtc();
        final attempts = (payload['attempts'] as num?)?.toInt() ?? 0;
        final nextAttempts = attempts + 1;
        final friendly = _friendlyError(e, acc);
        AppLogger.warning(
          'Falha ao executar ação delegada ${row.actionType} (${row.id}): $e',
          e,
          st,
        );

        final isPermanent =
            isPermanentFailure(e) || nextAttempts >= maxTransientAttempts;
        payload['attempts'] = nextAttempts;

        final nextRow = claimedRow.copyWith(
          status: isPermanent ? 'failed' : 'pending',
          claimedByDeviceId: isPermanent
              ? claimedRow.claimedByDeviceId == null
                    ? const drift.Value(null)
                    : drift.Value(claimedRow.claimedByDeviceId)
              : const drift.Value(null),
          claimedAt: isPermanent
              ? drift.Value(claimedRow.claimedAt)
              : const drift.Value(null),
          payloadJson: jsonEncode(payload),
          errorMessage: drift.Value(friendly),
          updatedAt: errAt,
          revision: claimedRow.revision + 1,
        );
        await db.transaction(() async {
          await db.update(db.emailRemoteActions).replace(nextRow);
          await _enqueueSyncRow(
            entityType: 'email_remote_actions',
            entityId: nextRow.id,
            operation: 'UPDATE',
            rowJson: nextRow.toJson(),
            baseJson: claimedRow.toJson(),
            now: errAt,
          );
        });

        if (isPermanent) {
          failedCount++;
          if (row.targetEntryId != null &&
              row.targetEntryId!.isNotEmpty &&
              row.actionType != 'calendar_delete') {
            final entryRow = await _findInboxEntryRow(row.targetEntryId!);
            if (entryRow != null) {
              await _setInboxEntryRelayState(
                entryRow,
                pendingRelay: false,
                relayError: friendly,
              );
            }
          }
        }
        warnings.add(
          acc != null
              ? '${acc.name}: $friendly'
              : 'Falha ao sincronizar ação delegada: $friendly',
        );
      }
    }

    return DelegatedRelayProcessResult(
      claimedAndExecuted: executedCount,
      failedPermanent: failedCount,
      skippedNoCredentials: skippedNoCreds,
      warnings: warnings,
    );
  }

  static bool isPermanentFailure(Object e) {
    final lower = e.toString().toLowerCase();
    return lower.contains('errorinvalididmalformed') ||
        lower.contains('invalididmalformed') ||
        lower.contains('id is malformed') ||
        lower.contains('invalid compression id') ||
        lower.contains('autenticação recusada') ||
        lower.contains('acesso exchange negado') ||
        e is FormatException ||
        e is ArgumentError;
  }

  Future<void> _executeClaimedAction(
    EmailRemoteActionEntry action,
    Map<String, dynamic> payload, {
    required EmailAccount? acc,
    required String myDeviceId,
    required bool interactive,
  }) async {
    if (action.actionType == 'calendar_delete') {
      final externalEventId =
          payload['externalEventId']?.toString() ?? action.targetEntryId ?? '';
      final calendarId = payload['calendarId']?.toString();
      final result = calendarDeleteExecutor != null
          ? await calendarDeleteExecutor!(externalEventId, calendarId)
          : await GoogleCalendarProvider().deleteExternalEventDetailed(
              db,
              externalEventId,
              calendarIdOverride: calendarId,
              allowHideReadOnly: true,
            );
      if (result.outcome == ExternalEventDeleteOutcome.failed ||
          result.outcome == ExternalEventDeleteOutcome.queuedForRelay) {
        throw StateError(
          result.message ??
              'Não foi possível excluir evento do Google Calendar.',
        );
      }
      return;
    }

    if (acc == null) {
      throw StateError('Conta de e-mail ${action.accountId} não encontrada.');
    }

    final type = canonicalActionType(action.actionType);
    if (type == 'email_send' ||
        type == 'email_reply' ||
        type == 'email_forward') {
      await _executeSendRelay(acc, payload, action.clientRequestId, myDeviceId);
      return;
    }

    await _executeMutationRelay(acc, payload, type, myDeviceId, interactive);
  }

  Future<void> _executeMutationRelay(
    EmailAccount acc,
    Map<String, dynamic> payload,
    String canonicalAction,
    String myDeviceId,
    bool interactive,
  ) async {
    final protocol = acc.incomingProtocol;
    final entryId = payload['entryId']?.toString() ?? '';
    var messageId =
        payload['remoteId']?.toString() ??
        payload['messageId']?.toString() ??
        entryId;
    final isRead = payload['isRead'] as bool? ?? true;
    final targetFolder =
        payload['targetFolderName']?.toString() ?? 'Caixa de Entrada';
    final permanent = payload['permanent'] as bool? ?? false;

    if (protocol == 'exchange') {
      final pass = await _readAccountPassword(acc);
      if (pass == null || pass.trim().isEmpty) {
        throw const ExchangeException(
          'Senha Exchange não configurada neste dispositivo.',
        );
      }
      final easDeviceId = await _resolveEasDeviceId(myDeviceId);
      final session =
          exchangeSessionFactory?.call(acc, pass, easDeviceId) ??
          ExchangeProtocolSession(
            host: acc.incomingHost,
            username: acc.username,
            password: pass,
            deviceId: easDeviceId,
          );
      try {
        var folderId =
            payload['easCollectionId']?.toString() ??
            payload['mailboxPath']?.toString() ??
            '';
        final folders = await session.mailFolders();
        if (folderId.isEmpty ||
            folderId == 'INBOX' ||
            folderId == 'Caixa de Entrada') {
          folderId = await session.inboxId();
        }
        var serverId = payload['easServerId']?.toString() ?? '';
        if (serverId.isEmpty ||
            MicrosoftOAuthService.isSyntheticLocalId(serverId)) {
          final rawRid = payload['remoteId']?.toString() ?? '';
          if (rawRid.isNotEmpty &&
              !MicrosoftOAuthService.isSyntheticLocalId(rawRid)) {
            serverId = rawRid;
          } else {
            final subj = payload['subject']?.toString() ?? '';
            if (subj.isNotEmpty) {
              serverId =
                  await session.findMessageServerId(
                    folderId: folderId,
                    subject: subj,
                  ) ??
                  '';
            }
          }
        }
        if (serverId.isEmpty) {
          throw const FormatException(
            'Identificador Exchange (ServerId) indisponível para sincronizar alteração.',
          );
        }

        final syncKeyStoreId = ExchangeReadService.folderSyncKvKey(
          acc.incomingHost,
          acc.email,
          easDeviceId,
          folderId,
        );
        final prefRow = await (db.select(
          db.appKvStore,
        )..where((t) => t.key.equals(syncKeyStoreId))).getSingleOrNull();
        final preferredSyncKey = prefRow?.value;

        Future<void> saveNewKey(String newKey) async {
          await db
              .into(db.appKvStore)
              .insertOnConflictUpdate(
                AppKvStoreCompanion.insert(
                  key: syncKeyStoreId,
                  value: newKey,
                  updatedAt: drift.Value(DateTime.now().toUtc()),
                ),
              );
        }

        String? updatedServerId;
        String? updatedFolderId;
        switch (canonicalAction) {
          case 'email_read':
            await session.markEmailRead(
              folderId: folderId,
              serverId: serverId,
              isRead: isRead,
              preferredSyncKey: preferredSyncKey,
              onSyncKeyAdvanced: (k) => unawaited(saveNewKey(k)),
            );
            break;
          case 'email_move':
            final dstFolder = _matchExchangeFolder(folders, targetFolder);
            if (dstFolder == null) {
              throw StateError(
                'Pasta Exchange "$targetFolder" não encontrada no servidor.',
              );
            }
            updatedServerId = await session.moveEmail(
              serverId: serverId,
              srcFolderId: folderId,
              dstFolderId: dstFolder.serverId,
            );
            updatedFolderId = dstFolder.serverId;
            break;
          case 'email_delete':
            updatedServerId = await session.deleteEmail(
              serverId: serverId,
              folderId: folderId,
              permanent: permanent,
              preferredSyncKey: preferredSyncKey,
              onSyncKeyAdvanced: (k) => unawaited(saveNewKey(k)),
            );
            break;
        }
        if (entryId.isNotEmpty &&
            ((updatedServerId != null && updatedServerId.isNotEmpty) ||
                updatedFolderId != null)) {
          await _updateExchangeEntryIds(
            entryId,
            serverId: updatedServerId,
            collectionId: updatedFolderId,
          );
        }
      } finally {
        session.close();
      }
      return;
    }

    if (protocol == 'gmail_api') {
      final gmail = gmailService ?? GmailOAuthService();
      switch (canonicalAction) {
        case 'email_read':
          await gmail.markMessageRead(
            accountId: acc.id,
            messageId: messageId,
            isRead: isRead,
            allowInteractiveRefresh: interactive,
          );
          break;
        case 'email_move':
          await gmail.moveMessageToFolder(
            accountId: acc.id,
            messageId: messageId,
            targetFolderName: targetFolder,
            allowInteractiveRefresh: interactive,
          );
          break;
        case 'email_delete':
          await gmail.deleteMessage(
            accountId: acc.id,
            messageId: messageId,
            permanent: permanent,
            allowInteractiveRefresh: interactive,
          );
          break;
      }
      return;
    }

    if (protocol == 'microsoft_graph') {
      final ms = microsoftService ?? MicrosoftOAuthService();
      final svc =
          jwEmailService ??
          JwEmailService(db: db, biometricAuth: BiometricAuthService());
      switch (canonicalAction) {
        case 'email_read':
          await ms.markMessageRead(
            accountId: acc.id,
            messageId: messageId,
            isRead: isRead,
          );
          break;
        case 'email_move':
          final newRemoteId = await ms.moveMessageToFolder(
            accountId: acc.id,
            messageId: messageId,
            targetFolderName: targetFolder,
          );
          if (newRemoteId != null && newRemoteId.isNotEmpty) {
            await svc.moveEmailsToFolder(
              [payload['messageId']?.toString() ?? entryId],
              targetFolderName: targetFolder,
              updatedRemoteIds: {
                if (payload['messageId'] != null)
                  payload['messageId'].toString(): newRemoteId,
                entryId: newRemoteId,
              },
            );
          }
          break;
        case 'email_delete':
          final newRemoteId = await ms.deleteMessage(
            accountId: acc.id,
            messageId: messageId,
            permanent: permanent,
          );
          if (!permanent && newRemoteId != null && newRemoteId.isNotEmpty) {
            await svc.moveEmailsToFolder(
              [payload['messageId']?.toString() ?? entryId],
              targetFolderName: 'Lixeira',
              updatedRemoteIds: {
                if (payload['messageId'] != null)
                  payload['messageId'].toString(): newRemoteId,
                entryId: newRemoteId,
              },
            );
          }
          break;
      }
      return;
    }

    if (protocol == 'imap') {
      if (kIsWeb) {
        throw const JwEmailException(
          'IMAP direto indisponível no navegador Web.',
        );
      }
      final pass = await _readAccountPassword(acc);
      if (pass == null || pass.trim().isEmpty) {
        throw const JwEmailAuthException('Senha IMAP não configurada.');
      }
      final uid = (payload['remoteUid'] as num?)?.toInt();
      if (uid == null || uid <= 0) return;
      final mailboxPath = payload['mailboxPath']?.toString() ?? 'INBOX';
      final imapClient =
          (jwEmailService ??
                  JwEmailService(db: db, biometricAuth: BiometricAuthService()))
              .imapClient;
      switch (canonicalAction) {
        case 'email_read':
          await imapClient.pushReadFlag(
            host: acc.incomingHost,
            port: acc.incomingPort,
            username: acc.username,
            password: pass,
            mailboxPath: mailboxPath,
            uids: [uid],
            isRead: isRead,
          );
          break;
        case 'email_move':
          await imapClient.pushMoveToFolder(
            host: acc.incomingHost,
            port: acc.incomingPort,
            username: acc.username,
            password: pass,
            sourceMailbox: mailboxPath,
            uids: [uid],
            targetFolderName: targetFolder,
          );
          break;
        case 'email_delete':
          await imapClient.pushDeleteUids(
            host: acc.incomingHost,
            port: acc.incomingPort,
            username: acc.username,
            password: pass,
            sourceMailbox: mailboxPath,
            uids: [uid],
            permanent: permanent,
          );
          break;
      }
    }
  }

  Future<void> _executeSendRelay(
    EmailAccount acc,
    Map<String, dynamic> payload,
    String clientRequestId,
    String myDeviceId,
  ) async {
    final entryId = payload['entryId']?.toString() ?? '';
    final to = payload['to']?.toString() ?? '';
    final cc =
        (payload['cc'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final bcc =
        (payload['bcc'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final subject = payload['subject']?.toString() ?? '';
    final bodyText = payload['bodyText']?.toString() ?? '';
    final bodyHtml = payload['bodyHtml']?.toString();
    final attachments =
        (payload['attachments'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];

    final outgoingProtocol = acc.outgoingProtocol.isNotEmpty
        ? acc.outgoingProtocol
        : acc.incomingProtocol;

    String? returnedRemoteId;
    if (outgoingProtocol == 'gmail_api' ||
        acc.incomingProtocol == 'gmail_api') {
      final gmail = gmailService ?? GmailOAuthService();
      returnedRemoteId = await gmail.sendEmail(
        accountId: acc.id,
        from: acc.email,
        to: JwSmtpClient.parseRecipients(to),
        cc: cc,
        bcc: bcc,
        subject: subject,
        bodyText: bodyText,
        bodyHtml: bodyHtml,
        attachments: attachments,
      );
    } else if (outgoingProtocol == 'microsoft_graph' ||
        acc.incomingProtocol == 'microsoft_graph') {
      final ms = microsoftService ?? MicrosoftOAuthService();
      final sentBefore = DateTime.now().toUtc();
      await ms.sendEmail(
        accountId: acc.id,
        to: JwSmtpClient.parseRecipients(to),
        cc: cc,
        bcc: bcc,
        subject: subject,
        bodyText: bodyText,
        bodyHtml: bodyHtml,
        attachments: attachments,
      );
      returnedRemoteId = await ms.findRecentSentMessageId(
        accountId: acc.id,
        subject: subject,
        sentAfterUtc: sentBefore,
      );
    } else if (outgoingProtocol == 'exchange' ||
        acc.incomingProtocol == 'exchange') {
      final pass = await _readAccountPassword(acc);
      if (pass == null || pass.trim().isEmpty) {
        throw const ExchangeException(
          'Senha Exchange não configurada neste dispositivo.',
        );
      }
      final easDeviceId = await _resolveEasDeviceId(myDeviceId);
      final session =
          exchangeSessionFactory?.call(acc, pass, easDeviceId) ??
          ExchangeProtocolSession(
            host: acc.incomingHost,
            username: acc.username,
            password: pass,
            deviceId: easDeviceId,
          );
      try {
        await session.sendMailRich(
          to: to,
          subject: subject,
          bodyText: bodyText,
          bodyHtml: bodyHtml,
          from: acc.email,
          cc: cc,
          bcc: bcc,
          attachments: attachments,
          clientRequestId: clientRequestId,
          replyToServerId: payload['replyToServerId']?.toString(),
          replyToCollectionId: payload['replyToCollectionId']?.toString(),
          forwardFromServerId: payload['forwardFromServerId']?.toString(),
          forwardFromCollectionId: payload['forwardFromCollectionId']
              ?.toString(),
        );
      } finally {
        session.close();
      }
    } else {
      final pass = await _readAccountPassword(acc);
      if (pass == null || pass.trim().isEmpty) {
        throw const JwEmailAuthException(
          'Senha SMTP não configurada neste dispositivo.',
        );
      }
      final emailSvc =
          jwEmailService ??
          JwEmailService(db: db, biometricAuth: BiometricAuthService());
      final msgToSend = JwEmailMessage(
        id: payload['messageId']?.toString() ?? const Uuid().v4(),
        accountEmail: acc.email,
        folderName: 'Enviadas',
        subject: subject,
        from: acc.email,
        to: to,
        cc: cc,
        bcc: bcc,
        date: DateTime.now().toUtc(),
        bodyText: bodyText,
        bodyHtml: bodyHtml,
        attachments: attachments,
        isRead: true,
        isDraft: false,
      );
      await emailSvc.smtpClient.sendMail(
        host: acc.outgoingHost,
        port: acc.outgoingPort,
        username: acc.username,
        password: pass,
        message: msgToSend,
        securityMode: acc.outgoingSecurity,
      );
    }

    if (entryId.isNotEmpty &&
        returnedRemoteId != null &&
        returnedRemoteId.isNotEmpty) {
      await _bindRemoteSentId(entryId, returnedRemoteId);
    }
  }

  static eas.EasFolder? _matchExchangeFolder(
    List<eas.EasFolder> folders,
    String targetFolderName,
  ) {
    final lower = targetFolderName.trim().toLowerCase();
    eas.EasFolderType? desiredType;
    if (lower == 'lixeira' ||
        lower == 'trash' ||
        lower == 'itens excluídos' ||
        lower == 'deleted') {
      desiredType = eas.EasFolderType.defaultDeletedItems;
    } else if (lower == 'enviadas' ||
        lower == 'enviados' ||
        lower == 'sent' ||
        lower == 'itens enviados') {
      desiredType = eas.EasFolderType.defaultSentItems;
    } else if (lower == 'rascunhos' || lower == 'drafts') {
      desiredType = eas.EasFolderType.defaultDrafts;
    } else if (lower == 'caixa de entrada' || lower == 'inbox') {
      desiredType = eas.EasFolderType.defaultInbox;
    }
    if (desiredType != null) {
      final byType = folders.where((f) => f.type == desiredType).firstOrNull;
      if (byType != null) return byType;
    }
    return folders
            .where((f) => f.displayName.trim().toLowerCase() == lower)
            .firstOrNull ??
        folders.where((f) => f.serverId == targetFolderName).firstOrNull;
  }

  Future<String?> _readAccountPassword(EmailAccount acc) async {
    if (passwordReaderOverride != null) {
      return passwordReaderOverride!(acc.id);
    }
    final accPass = await EmailAccountsManager.getAccountPassword(acc.id, db);
    if (accPass != null && accPass.trim().isNotEmpty) return accPass;
    if (kIsWeb) return null;
    if (acc.incomingProtocol == 'exchange') {
      return secureStorage.read(key: 'eas_password');
    }
    if (acc.incomingProtocol == 'imap' || acc.outgoingProtocol == 'smtp') {
      return secureStorage.read(key: 'jw_imap_password');
    }
    return null;
  }

  Future<String> _resolveEasDeviceId(String fallback) async {
    if (kIsWeb) return fallback;
    try {
      final stored = await secureStorage.read(key: 'jw_eas_device_id');
      if (stored != null && stored.trim().isNotEmpty) return stored.trim();
    } catch (e, st) {
      AppLogger.debug(
        'Leitura de jw_eas_device_id no storage seguro indisponível: $e',
        st,
      );
    }
    final kv = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('eas_device_id'))).getSingleOrNull();
    if (kv != null && kv.value.trim().isNotEmpty) return kv.value.trim();
    return fallback;
  }

  Future<String> _upsertPendingRelayAction({
    required String accountId,
    required String actionType,
    required String targetEntryId,
    required String payloadJson,
    required DateTime now,
  }) async {
    final existing =
        await (db.select(db.emailRemoteActions)..where(
              (t) =>
                  t.deletedAt.isNull() &
                  t.accountId.equals(accountId) &
                  t.actionType.equals(actionType) &
                  t.targetEntryId.equals(targetEntryId) &
                  t.status.equals('pending'),
            ))
            .getSingleOrNull();

    if (existing != null) {
      final updated = existing.copyWith(
        payloadJson: payloadJson,
        clientRequestId: const Uuid().v4(),
        errorMessage: const drift.Value(null),
        updatedAt: now,
        revision: existing.revision + 1,
      );
      await db.transaction(() async {
        await db.update(db.emailRemoteActions).replace(updated);
        await _enqueueSyncRow(
          entityType: 'email_remote_actions',
          entityId: updated.id,
          operation: 'UPDATE',
          rowJson: updated.toJson(),
          baseJson: existing.toJson(),
          now: now,
        );
      });
      return updated.id;
    }

    final actionId = const Uuid().v4();
    final entry = EmailRemoteActionEntry(
      id: actionId,
      accountId: accountId,
      actionType: actionType,
      targetEntryId: targetEntryId,
      payloadJson: payloadJson,
      clientRequestId: const Uuid().v4(),
      status: 'pending',
      claimedByDeviceId: null,
      claimedAt: null,
      executedAt: null,
      errorMessage: null,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );
    await db.transaction(() async {
      await db.into(db.emailRemoteActions).insert(entry);
      await _enqueueSyncRow(
        entityType: 'email_remote_actions',
        entityId: actionId,
        operation: 'INSERT',
        rowJson: entry.toJson(),
        now: now,
      );
    });
    return actionId;
  }

  Future<InboxEntry?> _findInboxEntryRow(String messageOrEntryId) async {
    final direct = await (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(messageOrEntryId))).getSingleOrNull();
    if (direct != null) return direct;
    final prefixed = normalizeEntryId(messageOrEntryId);
    if (prefixed == messageOrEntryId) return null;
    return (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(prefixed))).getSingleOrNull();
  }

  Future<void> _setInboxEntryRelayState(
    InboxEntry row, {
    required bool pendingRelay,
    String? relayActionId,
    String? executedByDeviceId,
    String? relayError,
    bool clearError = false,
  }) async {
    if (row.metadata.isEmpty) return;
    try {
      final meta = Map<String, dynamic>.from(jsonDecode(row.metadata) as Map);
      meta['pendingRelay'] = pendingRelay;
      if (!pendingRelay) {
        meta.remove('pendingRelay');
      }
      if (relayActionId != null) meta['relayActionId'] = relayActionId;
      if (executedByDeviceId != null) {
        meta['sentViaRelayDeviceId'] = executedByDeviceId;
      }
      if (clearError) {
        meta.remove('relayError');
      } else if (relayError != null) {
        meta['relayError'] = relayError;
      }
      final now = DateTime.now().toUtc();
      final updated = row.copyWith(
        metadata: jsonEncode(meta),
        updatedAt: now,
        revision: row.revision + 1,
      );
      await db.transaction(() async {
        await db.update(db.inboxEntries).replace(updated);
        await _enqueueSyncRow(
          entityType: 'inbox_entries',
          entityId: row.id,
          operation: 'UPDATE',
          rowJson: updated.toJson(),
          baseJson: row.toJson(),
          now: now,
        );
      });
    } catch (e, st) {
      AppLogger.debug(
        'Falha ao atualizar estado de relay em inbox_entries (${row.id}): $e',
        st,
      );
    }
  }

  Future<void> _bindRemoteSentId(String entryId, String remoteId) async {
    final row = await _findInboxEntryRow(entryId);
    if (row == null || row.metadata.isEmpty) return;
    try {
      final meta = Map<String, dynamic>.from(jsonDecode(row.metadata) as Map);
      final emailRaw = meta['email'];
      if (emailRaw is Map) {
        final emailMap = Map<String, dynamic>.from(emailRaw);
        emailMap['remoteId'] = remoteId;
        emailMap.remove('isLocalSentOnly');
        meta['email'] = emailMap;
      }
      meta.remove('pendingRelay');
      meta.remove('relayError');
      final now = DateTime.now().toUtc();
      final updated = row.copyWith(
        metadata: jsonEncode(meta),
        updatedAt: now,
        revision: row.revision + 1,
      );
      await db.transaction(() async {
        await db.update(db.inboxEntries).replace(updated);
        await _enqueueSyncRow(
          entityType: 'inbox_entries',
          entityId: row.id,
          operation: 'UPDATE',
          rowJson: updated.toJson(),
          baseJson: row.toJson(),
          now: now,
        );
      });
    } catch (e, st) {
      AppLogger.debug(
        'Falha ao vincular remoteSentId delegado ($entryId): $e',
        st,
      );
    }
  }

  Future<void> _updateExchangeEntryIds(
    String entryId, {
    String? serverId,
    String? collectionId,
  }) async {
    final row = await _findInboxEntryRow(entryId);
    if (row == null || row.metadata.isEmpty) return;
    try {
      final meta = Map<String, dynamic>.from(jsonDecode(row.metadata) as Map);
      if (serverId != null && serverId.isNotEmpty) {
        meta['easServerId'] = serverId;
      }
      if (collectionId != null && collectionId.isNotEmpty) {
        meta['easCollectionId'] = collectionId;
      }
      final emailRaw = meta['email'];
      if (emailRaw is Map) {
        final emailMap = Map<String, dynamic>.from(emailRaw);
        if (serverId != null && serverId.isNotEmpty) {
          emailMap['remoteId'] = serverId;
        }
        if (collectionId != null && collectionId.isNotEmpty) {
          emailMap['folderId'] = collectionId;
        }
        meta['email'] = emailMap;
      }
      final now = DateTime.now().toUtc();
      final updated = row.copyWith(
        metadata: jsonEncode(meta),
        updatedAt: now,
        revision: row.revision + 1,
      );
      await db.transaction(() async {
        await db.update(db.inboxEntries).replace(updated);
        await _enqueueSyncRow(
          entityType: 'inbox_entries',
          entityId: row.id,
          operation: 'UPDATE',
          rowJson: updated.toJson(),
          baseJson: row.toJson(),
          now: now,
        );
      });
    } catch (e, st) {
      AppLogger.debug(
        'Falha ao atualizar IDs Exchange em inbox_entries ($entryId): $e',
        st,
      );
    }
  }

  Future<void> _enqueueSyncRow({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> rowJson,
    Map<String, dynamic>? baseJson,
    required DateTime now,
  }) async {
    final payload = SyncTimestamp.normalizeMapDates(rowJson);
    if (baseJson != null) {
      payload['_base'] = SyncTimestamp.normalizeMapDates(baseJson);
    }
    await db
        .into(db.syncQueue)
        .insert(
          SyncQueueCompanion.insert(
            id: const Uuid().v4(),
            entityType: entityType,
            entityId: entityId,
            operation: operation,
            payload: jsonEncode(payload),
            createdAt: now,
          ),
        );
  }

  Map<String, dynamic> _decodePayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (e, st) {
      AppLogger.debug('Payload JSON inválido em EmailRemoteActions: $e', st);
    }
    return <String, dynamic>{};
  }

  EmailAccount? _resolveAccount(
    EmailRemoteActionEntry action,
    Map<String, dynamic> payload,
    List<EmailAccount> accounts,
  ) {
    final byId = accounts.where((a) => a.id == action.accountId).firstOrNull;
    if (byId != null) return byId;
    final accEmail = (payload['accountEmail']?.toString() ?? '')
        .trim()
        .toLowerCase();
    if (accEmail.isNotEmpty) {
      return accounts
          .where((a) => a.email.trim().toLowerCase() == accEmail)
          .firstOrNull;
    }
    return null;
  }

  String _friendlyError(Object e, EmailAccount? acc) {
    if (acc != null && e is ExchangeException) return e.message;
    return e.toString().replaceAll('Exception: ', '').trim();
  }
}
