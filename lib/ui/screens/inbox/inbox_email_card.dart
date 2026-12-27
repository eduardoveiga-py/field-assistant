part of '../inbox_screen.dart';

extension _InboxEmailCard on _InboxScreenState {
  Widget _buildEmailCard(
    JwEmailMessage msg,
    bool isDark, {
    bool isHub = false,
    bool isSelected = false,
    bool isSelectionMode = false,
    bool isChecked = false,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    List<EmailAccount>? accounts,
  }) {
    final cleanPreview = EmailHtmlSanitizer.extractPlainText(
      msg.bodyText.isNotEmpty ? msg.bodyText : msg.bodyHtml,
      cleanMarkdown: true,
    ).replaceAll('\n', ' ').trim();
    final isUnread = !msg.isRead;
    final senderName = EmailHtmlSanitizer.displaySenderName(msg.from);
    final initials = EmailHtmlSanitizer.senderInitials(msg.from);

    String? accBadge;
    if (!isHub && accounts != null && accounts.isNotEmpty) {
      final acc = accounts.firstWhereOrNull(
        (a) => a.email.toLowerCase() == (msg.accountEmail ?? '').toLowerCase(),
      );
      if (acc != null) {
        final isExchange = acc.incomingProtocol == 'exchange';
        final rawName = acc.name.trim();
        if (isExchange) {
          accBadge = rawName.isNotEmpty ? rawName : 'JW Mail';
        } else {
          if (rawName.isNotEmpty && rawName.toLowerCase() != 'jw mail') {
            accBadge = rawName;
          } else if (acc.isGmailApi) {
            accBadge = 'Gmail';
          } else if (acc.isMicrosoftGraph) {
            accBadge = 'Outlook';
          } else {
            accBadge = 'E-mail';
          }
        }
      }
    }

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onLongPress: onLongPress,
      onTap:
          onTap ??
          () => _openEmailAndMarkRead(
            msg,
            accounts ?? _cachedAccounts,
            isMasterDetail: false,
            openModalInstead: true,
            isHub: isHub,
          ),
      child: Container(
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark
                    ? const Color(0xFF1E3A8A).withValues(alpha: 0.35)
                    : const Color(0xFFDBEAFE))
              : (isDark ? const Color(0xFF1E293B) : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? AppTheme.primaryBlue
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Indicador não lido + Avatar (ou Checkbox em modo de seleção)
            if (isSelectionMode)
              SizedBox(
                width: 32,
                height: 32,
                child: Checkbox(
                  key: Key('chk_email_${msg.id}'),
                  value: isChecked,
                  visualDensity: VisualDensity.compact,
                  onChanged: (_) => onTap?.call(),
                ),
              )
            else
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: isHub
                        ? const Color(0xFF8B5CF6).withValues(alpha: 0.16)
                        : (msg.isDraft
                              ? Colors.amber.withValues(alpha: 0.16)
                              : AppTheme.primaryBlue.withValues(alpha: 0.12)),
                    child: Text(
                      initials,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: isHub
                            ? const Color(0xFF8B5CF6)
                            : (msg.isDraft
                                  ? Colors.amber.shade800
                                  : AppTheme.primaryBlue),
                      ),
                    ),
                  ),
                  if (isUnread)
                    Positioned(
                      top: -2,
                      left: -2,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: AppTheme.primaryBlue,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(width: 10),

            // Conteúdo principal
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Linha 1: Remetente + Anexo + Data + Menu
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          senderName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isUnread
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: isDark
                                ? (isUnread
                                      ? Colors.white
                                      : const Color(0xFFCBD5E1))
                                : (isUnread
                                      ? Colors.black87
                                      : const Color(0xFF334155)),
                          ),
                        ),
                      ),
                      if (msg.attachments.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.attach_file,
                          size: 14,
                          color: Colors.blueGrey,
                        ),
                      ],
                      const SizedBox(width: 6),
                      Text(
                        _formatDate(msg.date),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: isUnread
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: isUnread
                              ? (isDark
                                    ? Colors.blue.shade300
                                    : AppTheme.primaryBlue)
                              : Colors.grey,
                        ),
                      ),
                      SearchablePopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, size: 16),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        tooltip: 'Mais opções',
                        onSelected: (val) async {
                          if (val == 'toggle_read') {
                            await _markEmailsReadStatus([
                              msg,
                            ], isRead: !msg.isRead);
                          } else if (val == 'move_folder') {
                            await _showMoveToFolderDialog([msg]);
                          } else if (val == 'export') {
                            _showExportEmailModal(msg);
                          } else if (val == 'to_task') {
                            _convertEmailToTask(msg);
                          } else if (val == 'to_research') {
                            _convertEmailToResearch(msg);
                          } else if (val == 'delete') {
                            await _deleteEmailsWithConfirm([msg]);
                          }
                        },
                        itemBuilder: (ctx) => [
                          PopupMenuItem(
                            value: 'toggle_read',
                            child: Row(
                              children: [
                                Icon(
                                  msg.isRead
                                      ? Icons.mark_email_unread_outlined
                                      : Icons.mark_email_read_outlined,
                                  size: 18,
                                  color: AppTheme.primaryBlue,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  msg.isRead
                                      ? 'Marcar como não lida'
                                      : 'Marcar como lida',
                                ),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'move_folder',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.drive_file_move_outlined,
                                  size: 18,
                                  color: Colors.indigoAccent,
                                ),
                                SizedBox(width: 8),
                                Text('Mover para pasta...'),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'export',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.download_rounded,
                                  size: 18,
                                  color: Colors.blueAccent,
                                ),
                                SizedBox(width: 8),
                                Text('Exportar (.pdf / .md / .eml)'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'to_task',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.check_circle_outline,
                                  size: 18,
                                  color: Colors.green,
                                ),
                                SizedBox(width: 8),
                                Text('Virar Tarefa'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'to_research',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.menu_book,
                                  size: 18,
                                  color: Colors.purple,
                                ),
                                SizedBox(width: 8),
                                Text('Virar Artigo de Pesquisa'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                                SizedBox(width: 8),
                                Text('Excluir'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),

                  if (msg.isDraft ||
                      isHub ||
                      msg.isPendingRelay ||
                      (msg.relayError?.isNotEmpty ?? false) ||
                      (accBadge != null && accBadge.isNotEmpty)) ...[
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 4,
                      runSpacing: 2,
                      children: [
                        if (msg.isPendingRelay)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.indigo.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'Aguardando dispositivo',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Colors.indigo,
                              ),
                            ),
                          ),
                        if (msg.relayError?.isNotEmpty ?? false)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.red.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'Falha no servidor',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                          ),
                        if (msg.isDraft)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'Rascunho',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Colors.amber,
                              ),
                            ),
                          ),
                        if (isHub)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF8B5CF6)
                                  .withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              msg.hubType == 'form' ? 'Formulário' : 'Carta',
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF8B5CF6),
                              ),
                            ),
                          ),
                        if (accBadge != null && accBadge.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryBlue.withValues(
                                alpha: 0.14,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              accBadge,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 2),

                  // Linha 2: Assunto (destaque) + prévia
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          msg.subject.trim().isEmpty
                              ? '(Sem assunto)'
                              : msg.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isUnread
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: isDark
                                ? (isUnread
                                      ? const Color(0xFFF1F5F9)
                                      : const Color(0xFFCBD5E1))
                                : (isUnread
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFF334155)),
                          ),
                        ),
                      ),
                      if (cleanPreview.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '— $cleanPreview',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // MODAL DE DETALHES DE E-MAIL / CARTA
  // ==========================================

  String _resolveEmailEntryId(JwEmailMessage msg) =>
      msg.id.startsWith('email_') ? msg.id : 'email_${msg.id}';

  Future<({Uint8List? bytes, String? filePath, String? error})>
  _resolveAndCacheAttachmentBytes(
    JwEmailMessage msg,
    Map<String, dynamic> att,
    List<EmailAccount> accounts, {
    int index = 0,
  }) async {
    final db = ref.read(repositoryProvider).db;
    final entryId = _resolveEmailEntryId(msg);
    final name = att['name']?.toString() ?? 'anexo_$index';
    final mimeType =
        att['mimeType']?.toString() ??
        att['contentType']?.toString() ??
        'application/octet-stream';
    final rawPath = att['path']?.toString().trim();
    final hasPath = rawPath != null && rawPath.isNotEmpty;
    final attKey = EmailOfflineCacheService.buildAttachmentCacheKey(
      att,
      index: index,
    );

    Uint8List? rawBytes;
    final rawBytesVal = att['rawBytes'];
    if (rawBytesVal is Uint8List) {
      rawBytes = rawBytesVal;
    } else if (rawBytesVal is List) {
      rawBytes = Uint8List.fromList(rawBytesVal.whereType<int>().toList());
    }

    final base64Str = att['base64']?.toString();
    if (rawBytes == null && base64Str != null && base64Str.isNotEmpty) {
      try {
        var cleaned = base64Str.trim();
        final idx = cleaned.indexOf('base64,');
        if (cleaned.startsWith('data:') && idx != -1) {
          cleaned = cleaned.substring(idx + 7);
        }
        cleaned = cleaned.replaceAll(RegExp(r'\s+'), '');
        rawBytes = base64.decode(cleaned);
        att['rawBytes'] = rawBytes;
      } catch (e, st) {
        AppLogger.debug('Falha ao decodificar base64 do anexo ($name): $e', st);
      }
    }

    if (rawBytes != null && rawBytes.isNotEmpty) {
      try {
        await EmailOfflineCacheService.cacheAttachmentBytes(
          db: db,
          entryId: entryId,
          attachmentKey: attKey,
          fileName: name,
          mimeType: mimeType,
          bytes: rawBytes,
        );
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao gravar anexo em cache offline ($name)',
          e,
          st,
        );
      }
      return (bytes: rawBytes, filePath: null, error: null);
    }

    // Consulta cache offline antes de ir à rede.
    try {
      final cached = await EmailOfflineCacheService.readCachedAttachmentBytes(
        db: db,
        entryId: entryId,
        attachmentKey: attKey,
      );
      if (cached != null && cached.isNotEmpty) {
        att['rawBytes'] = cached;
        return (bytes: cached, filePath: null, error: null);
      }
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao consultar cache offline do anexo ($name)',
        e,
        st,
      );
    }

    // Só retorna filePath local se o arquivo físico realmente existir e tiver bytes.
    // Referências remotas do Exchange (ou nomes salvos em `path` na Web) nunca devem
    // bloquear o download sob demanda.
    if (hasPath && !kIsWeb) {
      try {
        final localBytes = await readMediaBytes(rawPath);
        if (localBytes != null && localBytes.isNotEmpty) {
          att['rawBytes'] = localBytes;
          return (bytes: localBytes, filePath: rawPath, error: null);
        }
      } catch (e, st) {
        AppLogger.debug(
          'Falha ao ler caminho local do anexo ($rawPath): $e',
          st,
        );
      }
    }

    String? lastError;

    // 1) Se o e-mail teve anexos grandes (>700 KiB) movidos para o Vault E2EE, tenta hidratar sob demanda.
    if (SupabaseSyncService.isInitialized) {
      try {
        final ok = await ref
            .read(supabaseSyncServiceProvider)
            .downloadEncryptedMediaOnDemand(
              tableName: 'inbox_entries',
              entityId: entryId,
              interactive: true,
            );
        if (ok) {
          final refreshed = await (db.select(
            db.inboxEntries,
          )..where((t) => t.id.equals(entryId))).getSingleOrNull();
          if (refreshed != null && refreshed.metadata.isNotEmpty) {
            final meta = jsonDecode(refreshed.metadata);
            if (meta is Map && meta['email'] is Map) {
              final emailMap = meta['email'] as Map;
              final refreshedAtts = emailMap['attachments'];
              if (refreshedAtts is List && index < refreshedAtts.length) {
                final refreshedAtt = refreshedAtts[index];
                final b64 = refreshedAtt is Map
                    ? refreshedAtt['base64']?.toString()
                    : null;
                if (b64 != null && b64.isNotEmpty) {
                  final decoded = base64.decode(
                    b64.trim().replaceAll(RegExp(r'\s+'), ''),
                  );
                  if (decoded.isNotEmpty) {
                    att['base64'] = b64;
                    att['rawBytes'] = decoded;
                    await EmailOfflineCacheService.cacheAttachmentBytes(
                      db: db,
                      entryId: entryId,
                      attachmentKey: attKey,
                      fileName: name,
                      mimeType: mimeType,
                      bytes: decoded,
                    );
                    return (bytes: decoded, filePath: null, error: null);
                  }
                }
              }
            }
          }
        }
      } catch (e, st) {
        lastError = 'Falha ao hidratar anexo da nuvem E2EE: $e';
        AppLogger.warning(
          'Falha ao baixar metadados E2EE do e-mail ($entryId) sob demanda',
          e,
          st,
        );
      }
    }

    // 2) Download direto sob demanda no provedor (Exchange, Gmail API ou Microsoft Graph).
    final attachmentId = att['attachmentId']?.toString().trim() ?? '';
    final rawFileRef = att['fileReference']?.toString().trim() ?? '';
    final targetEmail = (msg.accountEmail ?? '').trim().toLowerCase();
    final matchedAcc = targetEmail.isNotEmpty
        ? accounts.firstWhereOrNull(
            (a) => a.email.trim().toLowerCase() == targetEmail,
          )
        : null;
    final effectiveFileRef = rawFileRef.isNotEmpty
        ? rawFileRef
        : ((matchedAcc?.isExchange == true && hasPath && rawPath != name)
              ? rawPath
              : '');
    final effectiveMessageId =
        (msg.remoteId != null && msg.remoteId!.trim().isNotEmpty)
        ? msg.remoteId!.trim()
        : msg.id;

    if (matchedAcc != null &&
        (attachmentId.isNotEmpty || effectiveFileRef.isNotEmpty)) {
      try {
        Uint8List? downloaded;
        if (matchedAcc.isExchange && effectiveFileRef.isNotEmpty) {
          if (kIsWeb) {
            return (
              bytes: null,
              filePath: null,
              error: 'Anexos Exchange não podem ser baixados diretamente no navegador Web. Abra o app no iPhone/iPad/Desktop ou sincronize o anexo via E2EE.',
            );
          }
          final pass = await EmailAccountsManager.getAccountPassword(
            matchedAcc.id,
            db,
          );
          if (pass == null || pass.trim().isEmpty) {
            return (
              bytes: null,
              filePath: null,
              error:
                  'Senha da conta ${matchedAcc.name} não encontrada neste dispositivo.',
            );
          }
          const storage = FlutterSecureStorage();
          final deviceId =
              (await storage.read(key: 'jw_eas_device_id')) ??
              const Uuid().v4();
          final session = ExchangeProtocolSession(
            host: matchedAcc.incomingHost,
            username: matchedAcc.username,
            password: pass,
            deviceId: deviceId,
          );
          try {
            downloaded = await session.downloadAttachmentBytes(
              effectiveFileRef,
            );
          } finally {
            session.close();
          }
        } else if (matchedAcc.incomingProtocol == 'gmail_api' &&
            attachmentId.isNotEmpty) {
          downloaded = await GmailOAuthService().downloadAttachment(
            accountId: matchedAcc.id,
            messageId: effectiveMessageId,
            attachmentId: attachmentId,
            allowInteractiveRefresh: true,
          );
        } else if (matchedAcc.incomingProtocol == 'microsoft_graph' &&
            attachmentId.isNotEmpty) {
          downloaded = await MicrosoftOAuthService().downloadAttachment(
            accountId: matchedAcc.id,
            messageId: effectiveMessageId,
            attachmentId: attachmentId,
          );
        }

        if (downloaded != null && downloaded.isNotEmpty) {
          att['rawBytes'] = downloaded;
          try {
            await EmailOfflineCacheService.cacheAttachmentBytes(
              db: db,
              entryId: entryId,
              attachmentKey: attKey,
              fileName: name,
              mimeType: mimeType,
              bytes: downloaded,
            );
          } catch (e, st) {
            AppLogger.warning(
              'Anexo baixado, mas falha ao persistir cache offline ($name)',
              e,
              st,
            );
          }
          return (bytes: downloaded, filePath: null, error: null);
        }
      } catch (e, st) {
        AppLogger.warning('Falha ao baixar anexo sob demanda ($name)', e, st);
        return (bytes: null, filePath: null, error: e.toString());
      }
    } else if (matchedAcc == null &&
        (attachmentId.isNotEmpty || effectiveFileRef.isNotEmpty)) {
      return (
        bytes: null,
        filePath: null,
        error: targetEmail.isEmpty
            ? 'Conta de e-mail não identificada neste anexo.'
            : 'Conta "$targetEmail" não está configurada neste dispositivo para baixar o anexo.',
      );
    }

    return (bytes: null, filePath: null, error: lastError);
  }

  Future<void> _openAttachment(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att,
    List<EmailAccount> accounts, {
    int index = 0,
  }) async {
    final name = att['name']?.toString() ?? 'anexo';
    final rawType = att['type']?.toString().trim();
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final type = (rawType != null && rawType.isNotEmpty)
        ? rawType
        : (ext.isNotEmpty ? ext : 'file');

    final resolved = await _resolveAndCacheAttachmentBytes(
      msg,
      att,
      accounts,
      index: index,
    );

    if (!context.mounted) return;
    if ((resolved.bytes == null || resolved.bytes!.isEmpty) &&
        (resolved.filePath == null || resolved.filePath!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            resolved.error != null
                ? 'Erro ao baixar anexo ($name): ${resolved.error}'
                : 'Anexo indisponível para abrir offline.',
          ),
        ),
      );
      return;
    }
    showUniversalAttachmentViewer(
      context,
      filePath: resolved.filePath ?? name,
      title: name,
      fileType: type,
      bytes: resolved.bytes,
    );
  }

  Future<void> _saveEmailCompleteOffline(
    BuildContext context,
    JwEmailMessage msg,
  ) async {
    final db = ref.read(repositoryProvider).db;
    final entryId = _resolveEmailEntryId(msg);
    try {
      final accounts = await EmailAccountsManager.loadAccounts(db);
      var attFailures = 0;
      for (var i = 0; i < msg.attachments.length; i++) {
        final res = await _resolveAndCacheAttachmentBytes(
          msg,
          msg.attachments[i],
          accounts,
          index: i,
        );
        if ((res.bytes == null || res.bytes!.isEmpty) &&
            (res.filePath == null || res.filePath!.isEmpty)) {
          attFailures++;
        }
      }
      final imgStatus =
          await EmailOfflineCacheService.cacheRemoteImagesForEmail(
            db: db,
            entryId: entryId,
            html: msg.bodyHtml ?? '',
          );
      if (mounted) _updateState(() {});
      if (!context.mounted) return;

      final details = <String>[
        '${imgStatus.cachedAttachmentCount} anexo(s) e ${imgStatus.cachedImageCount} imagem(ns) disponíveis offline',
        if (attFailures > 0) '$attFailures anexo(s) não baixado(s)',
        if (imgStatus.failedImageUrls.isNotEmpty)
          imgStatus.hadWebCorsLimitation
              ? '${imgStatus.failedImageUrls.length} imagem(ns) externa(s) bloqueada(s) por CORS neste navegador'
              : '${imgStatus.failedImageUrls.length} imagem(ns) externa(s) indisponível(eis)',
      ];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(details.join(' • ')),
          backgroundColor:
              (attFailures == 0 && imgStatus.failedImageUrls.isEmpty)
              ? Colors.green.shade700
              : Colors.amber.shade800,
        ),
      );
    } catch (e, st) {
      AppLogger.error('Erro ao salvar e-mail offline ($entryId)', e, st);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao salvar e-mail offline: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  /// Exibe menu completo de ações para qualquer anexo de e-mail:
  /// abrir, salvar em Documentos, transformar em Tarefa/Ação, criar Nota,
  /// enviar para Pesquisa ou baixar arquivo.
  Future<void> _showEmailAttachmentActionsSheet(
    BuildContext hostContext,
    JwEmailMessage msg,
    Map<String, dynamic> att, {
    int index = 0,
    List<EmailAccount>? accounts,
  }) async {
    final name = att['name']?.toString().trim().isNotEmpty == true
        ? att['name'].toString().trim()
        : 'anexo_${index + 1}';
    final isPdf = name.toLowerCase().endsWith('.pdf');
    final sizeVal = att['size'];
    final sizeNum = sizeVal is num ? sizeVal : null;
    final sizeLabel = sizeNum != null && sizeNum > 0
        ? '${(sizeNum / 1024).toStringAsFixed(1)} KB'
        : null;

    await showModalBottomSheet<void>(
      context: hostContext,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                isPdf
                    ? Icons.picture_as_pdf_rounded
                    : Icons.attach_file_rounded,
                color: isPdf ? Colors.redAccent : AppTheme.primaryBlue,
              ),
              title: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                ['De: ${msg.from}', ?sizeLabel].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('att_action_open'),
              leading: const Icon(Icons.visibility_outlined),
              title: const Text('Abrir / Visualizar'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                final accs =
                    accounts ??
                    await EmailAccountsManager.loadAccounts(
                      ref.read(repositoryProvider).db,
                    );
                if (!hostContext.mounted) return;
                await _openAttachment(
                  hostContext,
                  msg,
                  att,
                  accs,
                  index: index,
                );
              },
            ),
            ListTile(
              key: const Key('att_action_save_accounts'),
              leading: const Icon(
                Icons.account_balance_outlined,
                color: AppTheme.primaryBlue,
              ),
              title: const Text('Salvar em Contas (S-27b)'),
              subtitle: const Text(
                'Arquiva direto no mês referente (padrão: mês anterior)',
                style: TextStyle(fontSize: 12),
              ),
              onTap: () {
                Navigator.pop(sheetCtx);
                _saveAttachmentToCongregationAccounts(
                  hostContext,
                  msg,
                  att,
                  index: index,
                );
              },
            ),
            ListTile(
              key: const Key('att_action_save_docs'),
              leading: const Icon(Icons.folder_copy_outlined),
              title: const Text('Salvar nos Documentos (Base / Drive)'),
              onTap: () {
                Navigator.pop(sheetCtx);
                _archiveAttachmentToKnowledgeAndDrive(
                  hostContext,
                  msg,
                  att,
                  index: index,
                );
              },
            ),
            ListTile(
              key: const Key('att_action_to_task'),
              leading: const Icon(Icons.task_alt_rounded),
              title: const Text('Transformar em Ação / Tarefa'),
              subtitle: const Text(
                'Cria uma tarefa vinculada a este e-mail e ao anexo',
                style: TextStyle(fontSize: 12),
              ),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _convertAttachmentToTask(
                  hostContext,
                  msg,
                  att,
                  index: index,
                );
              },
            ),
            ListTile(
              key: const Key('att_action_to_note'),
              leading: const Icon(Icons.note_add_outlined),
              title: const Text('Salvar como Nota de Conhecimento'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _convertAttachmentToNote(
                  hostContext,
                  msg,
                  att,
                  index: index,
                );
              },
            ),
            ListTile(
              key: const Key('att_action_to_research'),
              leading: const Icon(Icons.auto_stories_outlined),
              title: const Text('Enviar para Pesquisa'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _convertAttachmentToResearch(
                  hostContext,
                  msg,
                  att,
                  index: index,
                );
              },
            ),
            ListTile(
              key: const Key('att_action_download'),
              leading: const Icon(Icons.download_rounded),
              title: const Text('Baixar / Salvar Arquivo'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _downloadEmailAttachment(
                  hostContext,
                  msg,
                  att,
                  index: index,
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _convertAttachmentToTask(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att, {
    int index = 0,
  }) async {
    final name = att['name']?.toString().trim().isNotEmpty == true
        ? att['name'].toString().trim()
        : 'Anexo';
    final titleCtrl = TextEditingController(text: 'Revisar: $name');
    final descCtrl = TextEditingController(
      text: 'Anexo do e-mail "${msg.subject}" (de ${msg.from}).',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Transformar Anexo em Ação'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Título da Tarefa / Ação',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Descrição',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Criar Tarefa'),
          ),
        ],
      ),
    );
    final title = titleCtrl.text.trim();
    final desc = descCtrl.text.trim();
    titleCtrl.dispose();
    descCtrl.dispose();
    if (confirmed != true || title.isEmpty) return;

    try {
      final safeAtt = JwEmailMessage.sanitizeAttachmentsForPersistence([att]);
      await ref
          .read(taskManagerProvider)
          .createTask(
            title: title,
            description: desc,
            priority: 'normal',
            category: 'ministry',
            originInboxId: _resolveEmailEntryId(msg),
            tags: {...msg.tags, 'anexo'}.toList(),
            attachments: safeAtt,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Tarefa "$title" criada com o anexo!')),
        );
      }
    } catch (e, st) {
      AppLogger.error('Erro ao converter anexo em tarefa: $e', st);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao criar tarefa: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _convertAttachmentToNote(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att, {
    int index = 0,
  }) async {
    final name = att['name']?.toString().trim().isNotEmpty == true
        ? att['name'].toString().trim()
        : 'Anexo';
    try {
      final db = ref.read(repositoryProvider).db;
      final accounts = await EmailAccountsManager.loadAccounts(db);
      final resolved = await _resolveAndCacheAttachmentBytes(
        msg,
        att,
        accounts,
        index: index,
      );
      var extracted = '';
      if (name.toLowerCase().endsWith('.pdf') &&
          resolved.bytes != null &&
          resolved.bytes!.isNotEmpty) {
        extracted = PdfTextExtractor.extractText(resolved.bytes!);
      }
      final body = StringBuffer()
        ..writeln('Origem: E-mail "${msg.subject}" — de ${msg.from}')
        ..writeln('Arquivo: $name');
      if (extracted.trim().isNotEmpty) {
        body
          ..writeln()
          ..writeln(extracted.trim());
      }
      await ref
          .read(knowledgeManagerProvider)
          .createNote(
            title: name,
            content: body.toString().trim(),
            category: 'general',
            tags: {...msg.tags, 'anexo_email'}.toList(),
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nota criada a partir de "$name"!')),
        );
      }
    } catch (e, st) {
      AppLogger.error('Erro ao criar nota do anexo: $e', st);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao criar nota: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _convertAttachmentToResearch(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att, {
    int index = 0,
  }) async {
    final name = att['name']?.toString().trim().isNotEmpty == true
        ? att['name'].toString().trim()
        : 'Anexo';
    try {
      final db = ref.read(repositoryProvider).db;
      final accounts = await EmailAccountsManager.loadAccounts(db);
      final resolved = await _resolveAndCacheAttachmentBytes(
        msg,
        att,
        accounts,
        index: index,
      );
      var extracted = '';
      if (name.toLowerCase().endsWith('.pdf') &&
          resolved.bytes != null &&
          resolved.bytes!.isNotEmpty) {
        extracted = PdfTextExtractor.extractText(resolved.bytes!);
      }
      await ref
          .read(researchManagerProvider)
          .addArticle(
            title: name,
            summary: 'Anexo do e-mail "${msg.subject}" (de ${msg.from})',
            content: extracted.trim().isNotEmpty
                ? extracted.trim()
                : 'Anexo salvo a partir do e-mail "${msg.subject}".',
            tags: {...msg.tags, 'anexo_email'}.toList(),
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"$name" enviado para Pesquisa!')),
        );
      }
    } catch (e, st) {
      AppLogger.error('Erro ao enviar anexo para Pesquisa: $e', st);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao enviar para Pesquisa: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _downloadEmailAttachment(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att, {
    int index = 0,
  }) async {
    try {
      final db = ref.read(repositoryProvider).db;
      final accounts = await EmailAccountsManager.loadAccounts(db);
      final resolved = await _resolveAndCacheAttachmentBytes(
        msg,
        att,
        accounts,
        index: index,
      );
      var bytes = resolved.bytes;
      if ((bytes == null || bytes.isEmpty) &&
          resolved.filePath != null &&
          resolved.filePath!.isNotEmpty) {
        bytes = await readMediaBytes(resolved.filePath!);
      }
      if (bytes == null || bytes.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                resolved.error?.trim().isNotEmpty == true
                    ? 'Não foi possível obter este anexo: ${resolved.error}'
                    : 'Não foi possível obter os dados deste anexo.',
              ),
              duration: const Duration(seconds: 5),
            ),
          );
        }
        return;
      }
      final name = att['name']?.toString().trim().isNotEmpty == true
          ? att['name'].toString().trim()
          : 'anexo_${index + 1}';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType:
            att['mimeType']?.toString() ??
            att['contentType']?.toString() ??
            'application/octet-stream',
        dialogTitle: 'Salvar anexo',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Anexo "$name" salvo!')));
      }
    } catch (e, st) {
      AppLogger.error('Erro ao baixar anexo: $e', st);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao salvar anexo: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _saveAttachmentToCongregationAccounts(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att, {
    int index = 0,
  }) async {
    try {
      final db = ref.read(repositoryProvider).db;
      final accounts = await EmailAccountsManager.loadAccounts(db);
      final resolved = await _resolveAndCacheAttachmentBytes(
        msg,
        att,
        accounts,
        index: index,
      );
      var bytes = resolved.bytes;
      if ((bytes == null || bytes.isEmpty) &&
          resolved.filePath != null &&
          resolved.filePath!.isNotEmpty) {
        bytes = await readMediaBytes(resolved.filePath!);
      }
      if (bytes == null || bytes.isEmpty) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Baixe o anexo primeiro antes de salvar em Contas.'),
            persist: false,
          ),
        );
        return;
      }

      final fileName = att['name']?.toString().trim().isNotEmpty == true
          ? att['name'].toString().trim()
          : 'anexo_${index + 1}.pdf';
      final lowerName =
          '${fileName.toLowerCase()} ${msg.subject.toLowerCase()}';

      // Padrão no início do mês: os documentos do JW Hub referem-se ao MÊS ANTERIOR!
      final now = DateTime.now();
      final prevDate = DateTime(now.year, now.month - 1, 1);
      final prevMonthKey =
          '${prevDate.year}-${prevDate.month.toString().padLeft(2, '0')}';

      String suggestedSlot = 'correspondencia_betel';
      String suggestedMonth = prevMonthKey;
      if (lowerName.contains('extrato da conta') ||
          lowerName.contains('betel') ||
          lowerName.contains('agradec') ||
          lowerName.contains('atv') ||
          lowerName.contains('statement')) {
        suggestedSlot = 'correspondencia_betel';
      } else if (lowerName.contains('s-26') || lowerName.contains('s26')) {
        suggestedSlot = 's26';
      } else if (lowerName.contains('s-30') || lowerName.contains('s30')) {
        suggestedSlot = 's30';
      } else if (lowerName.contains('to-62') || lowerName.contains('to62')) {
        suggestedSlot = 'to62';
      } else if (lowerName.contains('extrato')) {
        suggestedSlot = 'extratos_bancarios';
      } else if (lowerName.contains('s-24') || lowerName.contains('s24')) {
        suggestedSlot = 's24_donativos';
      }

      // Tenta extrair mês automaticamente de PDF (sem bloquear em erro).
      if (fileName.toLowerCase().endsWith('.pdf')) {
        try {
          String? preText;
          if (kIsWeb && WebPdfRasterizer.isSupported) {
            final t = await WebPdfRasterizer.extractText(bytes)
                .timeout(const Duration(seconds: 6), onTimeout: () => '');
            if (t.trim().isNotEmpty) preText = t;
          }
          final parsed = acc_pdf.PdfTextExtractor.parseAccountPdf(
            bytes,
            fileName: fileName,
            preExtractedText: preText,
          );
          if (parsed.detectedMonthKey != null &&
              parsed.detectedMonthKey!.length == 7) {
            suggestedMonth = parsed.detectedMonthKey!;
          }
        } catch (e, st) {
          AppLogger.debug(
            'Auto-detecção de mês falhou para "$fileName": $e',
            st,
          );
        }
      }

      final repo = CongregationAccountsRepository(db: db);
      final state = await repo.loadState();
      final monthOptions = <String>{
        prevMonthKey,
        '${now.year}-${now.month.toString().padLeft(2, '0')}',
        suggestedMonth,
        ...state.last12Months,
        ...state.currentMonths,
      }.toList()..sort((a, b) => b.compareTo(a));

      if (!context.mounted) return;
      var chosenMonth = suggestedMonth;
      var chosenSlot = suggestedSlot;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (_, setDlg) => AlertDialog(
            title: const Row(
              children: [
                Icon(
                  Icons.account_balance_outlined,
                  color: AppTheme.primaryBlue,
                ),
                SizedBox(width: 8),
                Expanded(child: Text('Salvar em Contas (S-27b)')),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    fileName,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: chosenMonth,
                    decoration: const InputDecoration(
                      labelText: 'Mês referente (padrão: mês anterior)',
                      isDense: true,
                    ),
                    items: [
                      for (final m in monthOptions)
                        DropdownMenuItem(
                          value: m,
                          child: Text(CongregationAccountsState.monthLabel(m)),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlg(() => chosenMonth = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: chosenSlot,
                    decoration: const InputDecoration(
                      labelText: 'Pasta / Tipo de documento',
                      isDense: true,
                    ),
                    items: [
                      for (final spec in CongregationAccountsState.monthlySlots)
                        DropdownMenuItem(
                          value: spec.key,
                          child: Text(
                            spec.title,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlg(() => chosenSlot = v);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.save_outlined, size: 17),
                label: const Text('Salvar em Contas'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      );

      if (confirmed != true) return;
      final lower = fileName.toLowerCase();
      final mime = lower.endsWith('.pdf')
          ? 'application/pdf'
          : (lower.endsWith('.png')
                ? 'image/png'
                : (lower.endsWith('.jpg') || lower.endsWith('.jpeg')
                      ? 'image/jpeg'
                      : 'application/octet-stream'));

      final savedDoc = await repo.addDocument(
        scope: AccountFolderScope.currentMonth,
        periodKey: chosenMonth,
        slotKey: chosenSlot,
        fileName: fileName,
        mimeType: mime,
        bytes: bytes,
        notes: 'Importado da Caixa de Entrada (${msg.subject})',
        autoRename: true,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Salvo em Contas (${CongregationAccountsState.monthLabel(chosenMonth)}): "${savedDoc.fileName}"!',
          ),
          persist: false,
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar anexo em Contas (S-27b)', e, st);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao salvar em Contas: $e'),
          backgroundColor: Colors.redAccent,
          persist: false,
        ),
      );
    }
  }

  Future<void> _archiveAttachmentToKnowledgeAndDrive(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att, {
    int index = 0,
  }) async {
    try {
      final db = ref.read(repositoryProvider).db;
      final accounts = await EmailAccountsManager.loadAccounts(db);
      final resolved = await _resolveAndCacheAttachmentBytes(
        msg,
        att,
        accounts,
        index: index,
      );
      var bytes = resolved.bytes;
      if ((bytes == null || bytes.isEmpty) &&
          resolved.filePath != null &&
          resolved.filePath!.isNotEmpty) {
        bytes = await readMediaBytes(resolved.filePath!);
      }
      if (bytes == null || bytes.isEmpty) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Baixe o anexo primeiro antes de enviar para a Base / Drive Cifrado.',
            ),
          ),
        );
        return;
      }

      final fileName = att['name']?.toString().trim().isNotEmpty == true
          ? att['name'].toString().trim()
          : 'anexo_${DateTime.now().millisecondsSinceEpoch}.bin';
      final ext = fileName.contains('.')
          ? fileName.split('.').last.toLowerCase()
          : 'bin';
      String docsDir = '';
      if (!kIsWeb) {
        try {
          docsDir = await resolveDefaultDocumentsDir();
        } catch (e, st) {
          AppLogger.debug(
            'Diretório de documentos indisponível ao arquivar anexo; usando KV local: $e',
            st,
          );
        }
      }
      var targetPath = fileName;
      if (!kIsWeb && docsDir.isNotEmpty) {
        final saved = await saveMediaBytes(
          baseDir: docsDir,
          subDir: 'documents',
          fileName: '${DateTime.now().millisecondsSinceEpoch}_$fileName',
          bytes: bytes,
        );
        if (saved != null && saved.isNotEmpty) {
          targetPath = saved;
        }
      }

      final km = KnowledgeManager(db: db);
      final doc = await km.registerDocument(
        title: fileName,
        fileName: fileName,
        fileType: ext,
        fileSize: bytes.length,
        filePath: targetPath,
        originInboxId: _resolveEmailEntryId(msg),
        documentBytes: bytes,
        description: 'Salvo do e-mail: ${msg.subject}',
      );
      if ((kIsWeb || docsDir.isEmpty) && bytes.length <= 4 * 1024 * 1024) {
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: 'doc_bytes_${doc.id}',
                value: base64Encode(bytes),
                updatedAt: drift.Value(DateTime.now().toUtc()),
              ),
            );
      }

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '"$fileName" salvo na Base de Conhecimento (será cifrado no Google Drive na próxima sincronização).',
          ),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e, st) {
      AppLogger.error('Erro ao salvar anexo na Base / Drive Cifrado', e, st);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao salvar anexo na Base: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _openEmailReaderScreen(
    BuildContext context,
    JwEmailMessage msg,
    List<EmailAccount> accounts,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(
            title: Text(
              msg.subject.trim().isEmpty ? '(Sem assunto)' : msg.subject,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          body: SafeArea(
            child: _buildOutlookDetailPane(
              msg,
              isDark,
              accounts,
              isFullScreen: true,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmailReferencesBar(JwEmailMessage msg, bool isDark) {
    final sources = '${msg.bodyText}\n${msg.bodyHtml ?? ''}';
    final refs = <({String label, String url})>[];
    final seen = <String>{};

    for (final m in RegExp(
      r'\[([^\]]+)\]\((app://ref/[^\)]+)\)',
    ).allMatches(sources)) {
      final url = m.group(2)?.trim() ?? '';
      final label = m.group(1)?.trim() ?? 'Referência';
      if (url.isNotEmpty && seen.add(url)) {
        refs.add((label: label, url: url));
      }
    }
    for (final m in RegExp(
      r'href=["\x27](app://ref/[^"\x27]+)["\x27][^>]*>([^<]+)<',
      caseSensitive: false,
    ).allMatches(sources)) {
      final url = m.group(1)?.trim() ?? '';
      final label = m.group(2)?.trim() ?? 'Referência';
      if (url.isNotEmpty && seen.add(url)) {
        refs.add((label: label, url: url));
      }
    }

    if (refs.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.accentTeal.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.bookmark_outline,
                size: 15,
                color: AppTheme.accentTeal,
              ),
              SizedBox(width: 6),
              Text(
                'Referências do App neste E-mail:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: refs.map((r) {
              return ActionChip(
                avatar: const Icon(
                  Icons.open_in_new,
                  size: 14,
                  color: AppTheme.accentTeal,
                ),
                label: Text(r.label, style: const TextStyle(fontSize: 12)),
                onPressed: () => AppReferenceViewer.openUrl(context, r.url),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
