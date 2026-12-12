part of '../inbox_screen.dart';

Future<void> _sendComposeEmail({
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
  required void Function(bool sending, String? error, bool needsCfg)
  onUpdateState,
  String composeActionType = 'email_send',
  String? replyToEntryId,
  String? forwardFromEntryId,
}) async {
  final to = toCtrl.text.trim();
  final subject = subjectCtrl.text.trim();
  final rawText = RichFormattedEditingController.readMarkup(contentCtrl).trim();
  final baseCleanHtml = EmailHtmlSanitizer.markdownToCleanHtml(
    rawText,
    preserveAppRefLinks: false,
  );
  final baseLocalHtml = EmailHtmlSanitizer.markdownToCleanHtml(
    rawText,
    preserveAppRefLinks: true,
  );
  final baseCleanPlain = EmailHtmlSanitizer.markdownToCleanPlainText(rawText);
  final String finalHtmlBody;
  final String localHtmlBody;
  final String finalPlainBody;
  final sigHtml = selectedAccount?.signatureHtml.trim() ?? '';
  if (includeSignature && sigHtml.isNotEmpty) {
    final fullSigHtml = selectedAccount!.signatureHtml;
    finalHtmlBody = '$baseCleanHtml<br><br>--<br>$fullSigHtml';
    localHtmlBody = '$baseLocalHtml<br><br>--<br>$fullSigHtml';
    finalPlainBody =
        '$baseCleanPlain\n\n--\n${EmailHtmlSanitizer.extractPlainText(fullSigHtml, cleanMarkdown: true)}';
  } else {
    finalHtmlBody = baseCleanHtml;
    localHtmlBody = baseLocalHtml;
    finalPlainBody = baseCleanPlain;
  }
  final bodyText = finalPlainBody;
  final ccList = JwSmtpClient.parseRecipients(ccCtrl.text);
  final bccList = JwSmtpClient.parseRecipients(bccCtrl.text);
  if (to.isEmpty || JwSmtpClient.parseRecipients(to).isEmpty) {
    onUpdateState(
      false,
      'Informe pelo menos um destinatário de e-mail válido no campo "Para".',
      false,
    );
    return;
  }
  if (subject.isEmpty) {
    onUpdateState(false, 'O assunto não pode ficar em branco.', false);
    return;
  }

  onUpdateState(true, null, false);

  try {
    if (kIsWeb && selectedAccount == null) {
      onUpdateState(
        false,
        'Selecione uma conta de e-mail para enviar (no navegador Web, contas Exchange/SMTP usam o relay E2EE).',
        false,
      );
      return;
    }

    final tags = tagsCtrl.text
        .split(',')
        .map((t) => t.trim().replaceAll('#', ''))
        .where((t) => t.isNotEmpty)
        .toList();

    if (selectedAccount != null) {
      await _sendComposeWithSelectedAccount(
        ctx: ctx,
        hostContext: hostContext,
        ref: ref,
        db: db,
        selectedAccount: selectedAccount,
        existingDraft: existingDraft,
        to: to,
        ccList: ccList,
        bccList: bccList,
        subject: subject,
        bodyText: bodyText,
        finalHtmlBody: finalHtmlBody,
        localHtmlBody: localHtmlBody,
        attachments: attachments,
        tags: tags,
        composeActionType: composeActionType,
        replyToEntryId: replyToEntryId,
        forwardFromEntryId: forwardFromEntryId,
        onErrorState: (msg, needsCfg) => onUpdateState(false, msg, needsCfg),
      );
      return;
    }
    final protocol = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_mail_protocol'))).getSingleOrNull();

    if (protocol?.value == 'exchange') {
      final accounts = await EmailAccountsManager.loadAccounts(db);
      final exchangeAccounts = accounts
          .where((a) => a.isActive && a.incomingProtocol == 'exchange')
          .toList();
      final exchangeAcc = exchangeAccounts.isNotEmpty
          ? exchangeAccounts.first
          : null;
      const secureStore = FlutterSecureStorage();
      final accPass = exchangeAcc != null
          ? await secureStore.read(key: 'email_acc_${exchangeAcc.id}_password')
          : null;
      final accDeviceId = await secureStore.read(key: 'jw_eas_device_id');
      final hostEntry = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals('eas_host'))).getSingleOrNull();
      final emailEntry = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals('eas_email'))).getSingleOrNull();
      const secureStorage = FlutterSecureStorage();
      final password = await secureStorage.read(key: 'eas_password');
      final deviceId = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals('eas_device_id'))).getSingleOrNull();

      final resolvedHost = (exchangeAcc?.incomingHost.isNotEmpty ?? false)
          ? exchangeAcc!.incomingHost
          : hostEntry?.value;
      final resolvedEmail = (exchangeAcc?.email.isNotEmpty ?? false)
          ? exchangeAcc!.email
          : emailEntry?.value;
      final resolvedPassword = (accPass != null && accPass.isNotEmpty)
          ? accPass
          : password;
      final resolvedDeviceId = (accDeviceId != null && accDeviceId.isNotEmpty)
          ? accDeviceId
          : (deviceId?.value.isNotEmpty == true
                ? deviceId!.value
                : (exchangeAcc != null ? const Uuid().v4() : null));
      if (resolvedHost == null ||
          resolvedHost.isEmpty ||
          resolvedEmail == null ||
          resolvedEmail.isEmpty ||
          resolvedPassword == null ||
          resolvedPassword.isEmpty ||
          resolvedDeviceId == null ||
          resolvedDeviceId.isEmpty) {
        if (ctx.mounted) {
          onUpdateState(
            false,
            'Credenciais do Exchange não configuradas. Acesse Configurações para validar seu acesso.',
            true,
          );
        }
        return;
      }

      final session = ExchangeProtocolSession(
        host: resolvedHost,
        username: resolvedEmail,
        password: resolvedPassword,
        deviceId: resolvedDeviceId,
      );

      await session.sendMail(
        to: to,
        subject: subject,
        body: bodyText,
        cc: ccList,
        bcc: bccList,
        attachments: attachments,
      );

      final now = DateTime.now().toUtc();
      final sentMsg = JwEmailMessage(
        id: existingDraft?.id ?? const Uuid().v4(),
        folderName: 'Enviados',
        subject: subject,
        from: resolvedEmail,
        to: to,
        cc: ccList,
        bcc: bccList,
        date: now,
        bodyText: bodyText,
        attachments: attachments,
        isRead: true,
        isDraft: false,
        isPermanentRetained: true,
        tags: tags,
      );

      final isExchange = selectedAccount?.incomingProtocol == 'exchange';
      final metadata = {
        'permanentRetention': true,
        'isDraft': false,
        'sentAt': now.toIso8601String(),
        'exchangeMail': isExchange,
        'email': sentMsg.toJson(),
        'protocol': selectedAccount?.incomingProtocol ?? 'smtp',
      };

      final entryId = 'email_${sentMsg.id}';
      await db
          .into(db.inboxEntries)
          .insertOnConflictUpdate(
            InboxEntriesCompanion.insert(
              id: entryId,
              content: '${sentMsg.subject}\n\n${sentMsg.bodyText}',
              sourceType: const drift.Value('email'),
              suggestedCategory: drift.Value(isExchange ? 'email_jw' : 'email'),
              attachments: drift.Value(jsonEncode(sentMsg.attachments)),
              capturedAt: now,
              metadata: drift.Value(jsonEncode(metadata)),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final persisted = await (db.select(
        db.inboxEntries,
      )..where((t) => t.id.equals(entryId))).getSingle();
      await _enqueueComposeInboxSync(db, persisted);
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
              'E-mail enviado via Exchange e arquivado na pasta Enviados!',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
      return;
    }

    // Envio via SMTP
    final emailEntry = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_imap_email'))).getSingleOrNull();
    const secureStorage = FlutterSecureStorage();
    String? password = await secureStorage.read(key: 'jw_imap_password');
    if (password == null || password.isEmpty) {
      final legacyPass = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals('jw_imap_password'))).getSingleOrNull();
      password = legacyPass?.value;
    }
    final username = emailEntry?.value.trim() ?? '';
    if (username.isEmpty || password == null || password.isEmpty) {
      if (ctx.mounted) {
        onUpdateState(
          false,
          'Credenciais IMAP/SMTP não configuradas. Configure seu e-mail e senha teocráticos em Configurações antes de enviar.',
          true,
        );
      }
      return;
    }

    final smtpHostEntry = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_smtp_host'))).getSingleOrNull();
    final imapHostEntry = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_imap_host'))).getSingleOrNull();
    final smtpPortEntry = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_smtp_port'))).getSingleOrNull();
    final smtpSecEntry = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_smtp_security'))).getSingleOrNull();

    final smtpHost = (smtpHostEntry?.value.trim().isNotEmpty == true)
        ? smtpHostEntry!.value.trim()
        : ((imapHostEntry?.value.trim().isNotEmpty == true)
              ? imapHostEntry!.value.trim()
              : 'mail.jw.org');
    final securityMode = (smtpSecEntry?.value.trim().isNotEmpty == true)
        ? smtpSecEntry!.value.trim()
        : 'starttls';
    final smtpPort =
        int.tryParse(smtpPortEntry?.value ?? '') ??
        (securityMode == 'ssl' ? 465 : 587);

    final msgToSend = JwEmailMessage(
      id: existingDraft?.id ?? const Uuid().v4(),
      folderName: 'Enviados',
      subject: subject,
      from: username,
      to: to,
      cc: ccList,
      bcc: bccList,
      date: DateTime.now(),
      bodyText: bodyText,
      attachments: attachments,
      isRead: true,
      isDraft: false,
      tags: tags,
    );

    await ref
        .read(jwEmailServiceProvider)
        .sendEmail(
          host: smtpHost,
          port: smtpPort,
          username: username,
          password: password,
          message: msgToSend,
          securityMode: securityMode,
          draftId: existingDraft?.id,
        );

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
            'E-mail enviado com sucesso via SMTP ($smtpHost:$smtpPort) e arquivado!',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
  } catch (e, st) {
    AppLogger.warning('Falha ao enviar e-mail', e, st);
    if (ctx.mounted) {
      onUpdateState(
        false,
        'Falha no envio de e-mail: $e',
        e is JwEmailAuthException,
      );
    }
  }
}
