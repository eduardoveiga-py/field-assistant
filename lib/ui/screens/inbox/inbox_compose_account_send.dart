part of '../inbox_screen.dart';

Future<void> _saveComposeDraft({
  required BuildContext ctx,
  required BuildContext hostContext,
  required WidgetRef ref,
  required AppDatabase db,
  required EmailAccount? selectedAccount,
  required JwEmailMessage? existingDraft,
  required TextEditingController toCtrl,
  required TextEditingController ccCtrl,
  required TextEditingController bccCtrl,
  required TextEditingController subjectCtrl,
  required TextEditingController contentCtrl,
  required TextEditingController tagsCtrl,
  required bool includeSignature,
  required List<Map<String, dynamic>> attachments,
  required void Function(String message, bool needsCfg) onValidationError,
}) async {
  final subject = subjectCtrl.text.trim();
  if (subject.isEmpty) {
    onValidationError('Informe o assunto para salvar o rascunho.', false);
    return;
  }
  final to = toCtrl.text.trim();
  final ccList = JwSmtpClient.parseRecipients(ccCtrl.text);
  final bccList = JwSmtpClient.parseRecipients(bccCtrl.text);
  final rawText = RichFormattedEditingController.readMarkup(contentCtrl).trim();
  final baseLocalHtml = EmailHtmlSanitizer.markdownToCleanHtml(
    rawText,
    preserveAppRefLinks: true,
  );
  final baseCleanPlain = EmailHtmlSanitizer.markdownToCleanPlainText(rawText);
  final String localHtmlBody;
  final String finalPlainBody;
  final sigHtml = selectedAccount?.signatureHtml.trim() ?? '';
  if (includeSignature && sigHtml.isNotEmpty) {
    final fullSigHtml = selectedAccount!.signatureHtml;
    localHtmlBody = '$baseLocalHtml<br><br>--<br>$fullSigHtml';
    finalPlainBody =
        '$baseCleanPlain\n\n--\n${EmailHtmlSanitizer.extractPlainText(fullSigHtml, cleanMarkdown: true)}';
  } else {
    localHtmlBody = baseLocalHtml;
    finalPlainBody = baseCleanPlain;
  }

  final tags = tagsCtrl.text
      .split(',')
      .map((t) => t.trim().replaceAll('#', ''))
      .where((t) => t.isNotEmpty)
      .toList();

  final emailEntry = await (db.select(
    db.appKvStore,
  )..where((t) => t.key.equals('jw_imap_email'))).getSingleOrNull();
  final userEmail = selectedAccount?.email ?? emailEntry?.value.trim() ?? '';

  final draft = JwEmailMessage(
    id: existingDraft?.id ?? const Uuid().v4(),
    accountEmail: selectedAccount?.email,
    folderName: 'Rascunhos',
    subject: subject,
    from: userEmail.isNotEmpty ? userEmail : 'local@dispositivo',
    to: to,
    cc: ccList,
    bcc: bccList,
    date: DateTime.now(),
    bodyText: finalPlainBody,
    bodyHtml: localHtmlBody.isNotEmpty ? localHtmlBody : null,
    attachments: attachments,
    isDraft: true,
    tags: tags,
  );
  await ref.read(jwEmailServiceProvider).saveDraft(draft);
  if (ctx.mounted) Navigator.pop(ctx);
  if (hostContext.mounted) {
    ScaffoldMessenger.of(hostContext).showSnackBar(
      const SnackBar(content: Text('Rascunho salvo na retenção permanente!')),
    );
  }
}

Future<void> _enqueueComposeInboxSync(
  AppDatabase db,
  InboxEntry row, {
  InboxEntry? previousRow,
}) async {
  final payload = SyncTimestamp.normalizeMapDates(row.toJson());
  if (previousRow != null) {
    payload['_base'] = SyncTimestamp.normalizeMapDates(previousRow.toJson());
  }
  await db
      .into(db.syncQueue)
      .insert(
        SyncQueueCompanion.insert(
          id: const Uuid().v4(),
          entityType: 'inbox_entries',
          entityId: row.id,
          operation: previousRow != null ? 'UPDATE' : 'INSERT',
          payload: jsonEncode(payload),
          createdAt: DateTime.now().toUtc(),
        ),
      );
}

void _triggerComposeE2eeSync(WidgetRef ref) {
  unawaited(() async {
    try {
      await ref.read(supabaseSyncServiceProvider).sync();
    } catch (e, st) {
      AppLogger.debug('Sync E2EE pós-envio de e-mail adiado: $e', st);
    }
  }());
}

Future<({String? serverId, String? collectionId})> _resolveOriginalEasRefs(
  AppDatabase db,
  String? messageOrEntryId,
) async {
  if (messageOrEntryId == null || messageOrEntryId.trim().isEmpty) {
    return (serverId: null, collectionId: null);
  }
  final entryId = DelegatedEmailRelayService.normalizeEntryId(messageOrEntryId);
  final row =
      await (db.select(
            db.inboxEntries,
          )..where((t) => t.id.equals(entryId) | t.id.equals(messageOrEntryId)))
          .getSingleOrNull();
  if (row == null || row.metadata.isEmpty) {
    return (serverId: null, collectionId: null);
  }
  try {
    final meta = jsonDecode(row.metadata) as Map<String, dynamic>;
    final emailRaw = meta['email'] is Map ? meta['email'] as Map : null;
    final sid =
        meta['easServerId']?.toString() ?? emailRaw?['remoteId']?.toString();
    final cid =
        meta['easCollectionId']?.toString() ??
        emailRaw?['folderId']?.toString();
    return (serverId: sid, collectionId: cid);
  } catch (_) {
    return (serverId: null, collectionId: null);
  }
}

Future<void> _delegateComposeViaE2ee({
  required NavigatorState dialogNavigator,
  required ScaffoldMessengerState hostMessenger,
  required WidgetRef ref,
  required AppDatabase db,
  required EmailAccount selectedAccount,
  required JwEmailMessage? existingDraft,
  required String actionType,
  required String? replyToEntryId,
  required String? forwardFromEntryId,
  required String to,
  required List<String> ccList,
  required List<String> bccList,
  required String subject,
  required String bodyText,
  required String finalHtmlBody,
  required String localHtmlBody,
  required List<Map<String, dynamic>> attachments,
  required List<String> tags,
}) async {
  final replyRefs = actionType == 'email_reply'
      ? await _resolveOriginalEasRefs(db, replyToEntryId)
      : (serverId: null, collectionId: null);
  final fwdRefs = actionType == 'email_forward'
      ? await _resolveOriginalEasRefs(db, forwardFromEntryId)
      : (serverId: null, collectionId: null);

  await DelegatedEmailRelayService(db).enqueueEmailSend(
    acc: selectedAccount,
    existingDraft: existingDraft,
    actionType: actionType,
    to: to,
    cc: ccList,
    bcc: bccList,
    subject: subject,
    bodyText: bodyText,
    finalHtmlBody: finalHtmlBody,
    localHtmlBody: localHtmlBody,
    attachments: attachments,
    tags: tags,
    replyToServerId: replyRefs.serverId,
    replyToCollectionId: replyRefs.collectionId,
    forwardFromServerId: fwdRefs.serverId,
    forwardFromCollectionId: fwdRefs.collectionId,
  );
  _triggerComposeE2eeSync(ref);
  if (dialogNavigator.mounted) dialogNavigator.pop();
  if (hostMessenger.mounted) {
    hostMessenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Mensagem salva e enfileirada via E2EE — será enviada pelo dispositivo autenticado!',
        ),
        backgroundColor: Colors.blueAccent,
      ),
    );
  }
}

Future<void> _sendComposeWithSelectedAccount({
  required BuildContext ctx,
  required BuildContext hostContext,
  required WidgetRef ref,
  required AppDatabase db,
  required EmailAccount selectedAccount,
  required JwEmailMessage? existingDraft,
  required String to,
  required List<String> ccList,
  required List<String> bccList,
  required String subject,
  required String bodyText,
  required String finalHtmlBody,
  required String localHtmlBody,
  required List<Map<String, dynamic>> attachments,
  required List<String> tags,
  required void Function(String message, bool needsCfg) onErrorState,
  String composeActionType = 'email_send',
  String? replyToEntryId,
  String? forwardFromEntryId,
}) async {
  final dialogNavigator = Navigator.of(ctx);
  final hostMessenger = ScaffoldMessenger.of(hostContext);
  if (selectedAccount.outgoingProtocol == 'gmail_api' ||
      selectedAccount.incomingProtocol == 'gmail_api') {
    final tokenBundle = await const OAuthTokenStore().readTokenBundle(
      selectedAccount.id,
    );
    if ((tokenBundle == null || tokenBundle.accessToken.isEmpty) &&
        SupabaseSyncService.isInitialized) {
      await _delegateComposeViaE2ee(
        dialogNavigator: dialogNavigator,
        hostMessenger: hostMessenger,
        ref: ref,
        db: db,
        selectedAccount: selectedAccount,
        existingDraft: existingDraft,
        actionType: composeActionType,
        replyToEntryId: replyToEntryId,
        forwardFromEntryId: forwardFromEntryId,
        to: to,
        ccList: ccList,
        bccList: bccList,
        subject: subject,
        bodyText: bodyText,
        finalHtmlBody: finalHtmlBody,
        localHtmlBody: localHtmlBody,
        attachments: attachments,
        tags: tags,
      );
      return;
    }

    final service = GmailOAuthService();
    final String? remoteSentId;
    try {
      remoteSentId = await service.sendEmail(
        accountId: selectedAccount.id,
        from: selectedAccount.email,
        to: JwSmtpClient.parseRecipients(to),
        cc: ccList,
        bcc: bccList,
        subject: subject,
        bodyText: bodyText,
        bodyHtml: finalHtmlBody.isNotEmpty ? finalHtmlBody : null,
        attachments: attachments,
      );
    } catch (e, st) {
      if (SupabaseSyncService.isInitialized) {
        AppLogger.warning(
          'Envio direto Gmail falhou; delegando via E2EE: $e',
          e,
          st,
        );
        await _delegateComposeViaE2ee(
          dialogNavigator: dialogNavigator,
          hostMessenger: hostMessenger,
          ref: ref,
          db: db,
          selectedAccount: selectedAccount,
          existingDraft: existingDraft,
          actionType: composeActionType,
          replyToEntryId: replyToEntryId,
          forwardFromEntryId: forwardFromEntryId,
          to: to,
          ccList: ccList,
          bccList: bccList,
          subject: subject,
          bodyText: bodyText,
          finalHtmlBody: finalHtmlBody,
          localHtmlBody: localHtmlBody,
          attachments: attachments,
          tags: tags,
        );
        return;
      }
      rethrow;
    }

    final now = DateTime.now().toUtc();
    final effectiveId = (remoteSentId != null && remoteSentId.isNotEmpty)
        ? remoteSentId
        : (existingDraft?.id ?? const Uuid().v4());
    final sentMsg = JwEmailMessage(
      id: effectiveId,
      accountEmail: selectedAccount.email,
      folderName: 'Enviadas',
      subject: subject,
      from: selectedAccount.email,
      to: to,
      cc: ccList,
      bcc: bccList,
      date: now,
      bodyText: bodyText,
      bodyHtml: localHtmlBody.isNotEmpty ? localHtmlBody : null,
      attachments: attachments,
      isRead: true,
      isDraft: false,
      isPermanentRetained: true,
      tags: tags,
    );

    final sentEmailMap = sentMsg.toJson();
    if (remoteSentId != null && remoteSentId.isNotEmpty) {
      sentEmailMap['remoteId'] = remoteSentId;
    } else {
      sentEmailMap['isLocalSentOnly'] = true;
    }

    final metadata = {
      'permanentRetention': true,
      'isDraft': false,
      'sentAt': now.toIso8601String(),
      'protocol': 'gmail_api',
      'email': sentEmailMap,
    };

    if (existingDraft != null && existingDraft.id != effectiveId) {
      final oldDraftKey = existingDraft.id.startsWith('email_')
          ? existingDraft.id
          : 'email_${existingDraft.id}';
      await (db.delete(
        db.inboxEntries,
      )..where((t) => t.id.equals(oldDraftKey))).go();
    }

    final entryId = 'email_${sentMsg.id}';
    final prev = await (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(entryId))).getSingleOrNull();
    await db
        .into(db.inboxEntries)
        .insertOnConflictUpdate(
          InboxEntriesCompanion.insert(
            id: entryId,
            content: '${sentMsg.subject}\n\n${sentMsg.bodyText}',
            sourceType: const drift.Value('email'),
            suggestedCategory: const drift.Value('email'),
            attachments: drift.Value(jsonEncode(sentMsg.attachments)),
            capturedAt: now,
            metadata: drift.Value(jsonEncode(metadata)),
            createdAt: prev?.createdAt ?? now,
            updatedAt: now,
            revision: drift.Value((prev?.revision ?? 0) + 1),
          ),
        );
    final persisted = await (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(entryId))).getSingle();
    await _enqueueComposeInboxSync(db, persisted, previousRow: prev);
    _triggerComposeE2eeSync(ref);

    for (final rcpt in [
      ...JwSmtpClient.parseRecipients(to),
      ...ccList,
      ...bccList,
    ]) {
      await EmailContactsManager.saveContact(
        db,
        email: rcpt,
        source: 'sent_recipient',
      );
    }

    if (ctx.mounted) Navigator.pop(ctx);
    if (hostContext.mounted) {
      ScaffoldMessenger.of(hostContext).showSnackBar(
        const SnackBar(
          content: Text(
            'E-mail enviado via Gmail REST API e arquivado na pasta Enviadas!',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
    return;
  }

  if (selectedAccount.outgoingProtocol == 'microsoft_graph' ||
      selectedAccount.incomingProtocol == 'microsoft_graph') {
    final tokenBundle = await const OAuthTokenStore().readTokenBundle(
      selectedAccount.id,
    );
    if ((tokenBundle == null || tokenBundle.accessToken.isEmpty) &&
        SupabaseSyncService.isInitialized) {
      await _delegateComposeViaE2ee(
        dialogNavigator: dialogNavigator,
        hostMessenger: hostMessenger,
        ref: ref,
        db: db,
        selectedAccount: selectedAccount,
        existingDraft: existingDraft,
        actionType: composeActionType,
        replyToEntryId: replyToEntryId,
        forwardFromEntryId: forwardFromEntryId,
        to: to,
        ccList: ccList,
        bccList: bccList,
        subject: subject,
        bodyText: bodyText,
        finalHtmlBody: finalHtmlBody,
        localHtmlBody: localHtmlBody,
        attachments: attachments,
        tags: tags,
      );
      return;
    }

    final service = MicrosoftOAuthService();
    try {
      await service.sendEmail(
        accountId: selectedAccount.id,
        to: JwSmtpClient.parseRecipients(to),
        cc: ccList,
        bcc: bccList,
        subject: subject,
        bodyText: bodyText,
        bodyHtml: finalHtmlBody.isNotEmpty ? finalHtmlBody : null,
        attachments: attachments,
      );
    } catch (e, st) {
      if (SupabaseSyncService.isInitialized) {
        AppLogger.warning(
          'Envio direto Microsoft Graph falhou; delegando via E2EE: $e',
          e,
          st,
        );
        await _delegateComposeViaE2ee(
          dialogNavigator: dialogNavigator,
          hostMessenger: hostMessenger,
          ref: ref,
          db: db,
          selectedAccount: selectedAccount,
          existingDraft: existingDraft,
          actionType: composeActionType,
          replyToEntryId: replyToEntryId,
          forwardFromEntryId: forwardFromEntryId,
          to: to,
          ccList: ccList,
          bccList: bccList,
          subject: subject,
          bodyText: bodyText,
          finalHtmlBody: finalHtmlBody,
          localHtmlBody: localHtmlBody,
          attachments: attachments,
          tags: tags,
        );
        return;
      }
      rethrow;
    }

    final now = DateTime.now().toUtc();
    final remoteSentId = await service.findRecentSentMessageId(
      accountId: selectedAccount.id,
      subject: subject,
      sentAfterUtc: now,
    );
    final effectiveId = (remoteSentId != null && remoteSentId.isNotEmpty)
        ? remoteSentId
        : (existingDraft?.id ?? const Uuid().v4());
    final sentMsg = JwEmailMessage(
      id: effectiveId,
      accountEmail: selectedAccount.email,
      folderName: 'Enviadas',
      subject: subject,
      from: selectedAccount.email,
      to: to,
      cc: ccList,
      bcc: bccList,
      date: now,
      bodyText: bodyText,
      bodyHtml: localHtmlBody.isNotEmpty ? localHtmlBody : null,
      attachments: attachments,
      isRead: true,
      isDraft: false,
      isPermanentRetained: true,
      tags: tags,
    );

    final sentEmailMap = sentMsg.toJson();
    if (remoteSentId != null && remoteSentId.isNotEmpty) {
      sentEmailMap['remoteId'] = remoteSentId;
    } else {
      sentEmailMap['isLocalSentOnly'] = true;
    }

    final metadata = {
      'permanentRetention': true,
      'isDraft': false,
      'sentAt': now.toIso8601String(),
      'protocol': 'microsoft_graph',
      'email': sentEmailMap,
    };

    if (existingDraft != null && existingDraft.id != effectiveId) {
      final oldDraftKey = existingDraft.id.startsWith('email_')
          ? existingDraft.id
          : 'email_${existingDraft.id}';
      await (db.delete(
        db.inboxEntries,
      )..where((t) => t.id.equals(oldDraftKey))).go();
    }

    final entryId = 'email_${sentMsg.id}';
    final prev = await (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(entryId))).getSingleOrNull();
    await db
        .into(db.inboxEntries)
        .insertOnConflictUpdate(
          InboxEntriesCompanion.insert(
            id: entryId,
            content: '${sentMsg.subject}\n\n${sentMsg.bodyText}',
            sourceType: const drift.Value('email'),
            suggestedCategory: const drift.Value('email'),
            attachments: drift.Value(jsonEncode(sentMsg.attachments)),
            capturedAt: now,
            metadata: drift.Value(jsonEncode(metadata)),
            createdAt: prev?.createdAt ?? now,
            updatedAt: now,
            revision: drift.Value((prev?.revision ?? 0) + 1),
          ),
        );
    final persisted = await (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(entryId))).getSingle();
    await _enqueueComposeInboxSync(db, persisted, previousRow: prev);
    _triggerComposeE2eeSync(ref);

    for (final rcpt in [
      ...JwSmtpClient.parseRecipients(to),
      ...ccList,
      ...bccList,
    ]) {
      await EmailContactsManager.saveContact(
        db,
        email: rcpt,
        source: 'sent_recipient',
      );
    }

    if (ctx.mounted) Navigator.pop(ctx);
    if (hostContext.mounted) {
      ScaffoldMessenger.of(hostContext).showSnackBar(
        const SnackBar(
          content: Text(
            'E-mail enviado via Microsoft Graph API e arquivado na pasta Enviadas!',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
    return;
  }

  final pass = kIsWeb
      ? null
      : await EmailAccountsManager.getAccountPassword(selectedAccount.id, db);
  if (kIsWeb || pass == null || pass.trim().isEmpty) {
    if (SupabaseSyncService.isInitialized) {
      await _delegateComposeViaE2ee(
        dialogNavigator: dialogNavigator,
        hostMessenger: hostMessenger,
        ref: ref,
        db: db,
        selectedAccount: selectedAccount,
        existingDraft: existingDraft,
        actionType: composeActionType,
        replyToEntryId: replyToEntryId,
        forwardFromEntryId: forwardFromEntryId,
        to: to,
        ccList: ccList,
        bccList: bccList,
        subject: subject,
        bodyText: bodyText,
        finalHtmlBody: finalHtmlBody,
        localHtmlBody: localHtmlBody,
        attachments: attachments,
        tags: tags,
      );
      return;
    }
    if (ctx.mounted) {
      onErrorState(
        'Senha não configurada neste dispositivo para a conta ${selectedAccount.name}. '
        'Informe a senha em Ajustes > Contas de E-mail ou conecte o Supabase E2EE para envio via outro dispositivo.',
        true,
      );
    }
    return;
  }

  if (selectedAccount.incomingProtocol == 'exchange') {
    final storage = const FlutterSecureStorage();
    final deviceId =
        (await storage.read(key: 'jw_eas_device_id')) ?? const Uuid().v4();
    final session = ExchangeProtocolSession(
      host: selectedAccount.incomingHost,
      username: selectedAccount.username,
      password: pass,
      deviceId: deviceId,
    );

    final replyRefs = composeActionType == 'email_reply'
        ? await _resolveOriginalEasRefs(db, replyToEntryId)
        : (serverId: null, collectionId: null);
    final fwdRefs = composeActionType == 'email_forward'
        ? await _resolveOriginalEasRefs(db, forwardFromEntryId)
        : (serverId: null, collectionId: null);

    try {
      await session.sendMailRich(
        to: to,
        subject: subject,
        bodyText: bodyText,
        bodyHtml: finalHtmlBody.isNotEmpty ? finalHtmlBody : null,
        from: selectedAccount.email,
        cc: ccList,
        bcc: bccList,
        attachments: attachments,
        replyToServerId: replyRefs.serverId,
        replyToCollectionId: replyRefs.collectionId,
        forwardFromServerId: fwdRefs.serverId,
        forwardFromCollectionId: fwdRefs.collectionId,
      );
    } catch (e, st) {
      session.close();
      if (SupabaseSyncService.isInitialized) {
        AppLogger.warning(
          'Envio direto Exchange falhou; delegando via E2EE: $e',
          e,
          st,
        );
        await _delegateComposeViaE2ee(
          dialogNavigator: dialogNavigator,
          hostMessenger: hostMessenger,
          ref: ref,
          db: db,
          selectedAccount: selectedAccount,
          existingDraft: existingDraft,
          actionType: composeActionType,
          replyToEntryId: replyToEntryId,
          forwardFromEntryId: forwardFromEntryId,
          to: to,
          ccList: ccList,
          bccList: bccList,
          subject: subject,
          bodyText: bodyText,
          finalHtmlBody: finalHtmlBody,
          localHtmlBody: localHtmlBody,
          attachments: attachments,
          tags: tags,
        );
        return;
      }
      rethrow;
    } finally {
      session.close();
    }

    final now = DateTime.now().toUtc();
    final sentMsg = JwEmailMessage(
      id: existingDraft?.id ?? const Uuid().v4(),
      accountEmail: selectedAccount.email,
      folderName: 'Enviados',
      subject: subject,
      from: selectedAccount.email,
      to: to,
      cc: ccList,
      bcc: bccList,
      date: now,
      bodyText: bodyText,
      bodyHtml: localHtmlBody.isNotEmpty ? localHtmlBody : null,
      attachments: attachments,
      isRead: true,
      isDraft: false,
      isPermanentRetained: true,
      tags: tags,
    );

    final metadata = {
      'permanentRetention': true,
      'isDraft': false,
      'sentAt': now.toIso8601String(),
      'exchangeMail': true,
      'email': sentMsg.toJson(),
    };

    final entryId = 'email_${sentMsg.id}';
    final prev = await (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(entryId))).getSingleOrNull();
    await db
        .into(db.inboxEntries)
        .insertOnConflictUpdate(
          InboxEntriesCompanion.insert(
            id: entryId,
            content: '${sentMsg.subject}\n\n${sentMsg.bodyText}',
            sourceType: const drift.Value('email'),
            suggestedCategory: const drift.Value('email'),
            attachments: drift.Value(jsonEncode(sentMsg.attachments)),
            capturedAt: now,
            metadata: drift.Value(jsonEncode(metadata)),
            createdAt: prev?.createdAt ?? now,
            updatedAt: now,
            revision: drift.Value((prev?.revision ?? 0) + 1),
          ),
        );
    final persisted = await (db.select(
      db.inboxEntries,
    )..where((t) => t.id.equals(entryId))).getSingle();
    await _enqueueComposeInboxSync(db, persisted, previousRow: prev);
    _triggerComposeE2eeSync(ref);

    for (final rcpt in [
      ...JwSmtpClient.parseRecipients(to),
      ...ccList,
      ...bccList,
    ]) {
      await EmailContactsManager.saveContact(
        db,
        email: rcpt,
        source: 'sent_recipient',
      );
    }

    if (ctx.mounted) Navigator.pop(ctx);
    if (hostContext.mounted) {
      ScaffoldMessenger.of(hostContext).showSnackBar(
        SnackBar(
          content: Text(
            'E-mail enviado via Exchange (${selectedAccount.name}) e arquivado na pasta Enviados!',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
    return;
  } else {
    // Envio via SMTP com fallback para relay E2EE se offline
    final msgToSend = JwEmailMessage(
      id: existingDraft?.id ?? const Uuid().v4(),
      accountEmail: selectedAccount.email,
      folderName: 'Enviados',
      subject: subject,
      from: selectedAccount.email,
      to: to,
      cc: ccList,
      bcc: bccList,
      date: DateTime.now(),
      bodyText: bodyText,
      bodyHtml: finalHtmlBody.isNotEmpty ? finalHtmlBody : null,
      attachments: attachments,
      isRead: true,
      isDraft: false,
      tags: tags,
    );

    try {
      await ref
          .read(jwEmailServiceProvider)
          .sendEmail(
            host: selectedAccount.outgoingHost,
            port: selectedAccount.outgoingPort,
            username: selectedAccount.username,
            password: pass,
            message: msgToSend,
            securityMode: selectedAccount.outgoingSecurity,
            draftId: existingDraft?.id,
          );
    } catch (e, st) {
      if (SupabaseSyncService.isInitialized) {
        AppLogger.warning(
          'Envio direto SMTP falhou; delegando via E2EE: $e',
          e,
          st,
        );
        await _delegateComposeViaE2ee(
          dialogNavigator: dialogNavigator,
          hostMessenger: hostMessenger,
          ref: ref,
          db: db,
          selectedAccount: selectedAccount,
          existingDraft: existingDraft,
          actionType: composeActionType,
          replyToEntryId: replyToEntryId,
          forwardFromEntryId: forwardFromEntryId,
          to: to,
          ccList: ccList,
          bccList: bccList,
          subject: subject,
          bodyText: bodyText,
          finalHtmlBody: finalHtmlBody,
          localHtmlBody: localHtmlBody,
          attachments: attachments,
          tags: tags,
        );
        return;
      }
      rethrow;
    }

    _triggerComposeE2eeSync(ref);

    for (final rcpt in [
      ...JwSmtpClient.parseRecipients(to),
      ...ccList,
      ...bccList,
    ]) {
      await EmailContactsManager.saveContact(
        db,
        email: rcpt,
        source: 'sent_recipient',
      );
    }

    if (ctx.mounted) Navigator.pop(ctx);
    if (hostContext.mounted) {
      ScaffoldMessenger.of(hostContext).showSnackBar(
        SnackBar(
          content: Text(
            'E-mail enviado com sucesso via SMTP (${selectedAccount.outgoingHost}:${selectedAccount.outgoingPort}) e arquivado!',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
    return;
  }
}
