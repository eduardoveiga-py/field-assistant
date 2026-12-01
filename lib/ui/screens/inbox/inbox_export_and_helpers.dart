part of '../inbox_screen.dart';

extension _InboxExportAndHelpers on _InboxScreenState {
  List<Map<String, dynamic>> _parseJsonList(String jsonString) {
    try {
      final decoded = jsonDecode(jsonString);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (e, st) {
      AppLogger.debug('Falha ao parsear lista JSON no Inbox: $e', st);
    }
    return [];
  }

  String _resolveCategoryLabel(InboxEntry entry) {
    var cat = entry.suggestedCategory ?? '';
    if (cat == 'email_jw') {
      final accEmail = _extractCaptureAccountEmail(entry);
      bool isExchange = false;

      if (entry.metadata.isNotEmpty) {
        try {
          final decoded = jsonDecode(entry.metadata);
          if (decoded is Map) {
            final proto = decoded['protocol']?.toString().toLowerCase();
            final isExchangeMail = decoded['exchangeMail'] as bool?;
            if (proto == 'exchange' || isExchangeMail == true) {
              isExchange = true;
            } else if (proto == 'gmail_api' ||
                proto == 'microsoft_graph' ||
                proto == 'imap' ||
                isExchangeMail == false) {
              isExchange = false;
            }
          }
        } catch (_) {}
      }

      if (!isExchange && accEmail != null && accEmail.isNotEmpty) {
        final acc = _cachedAccounts.firstWhereOrNull(
          (a) => a.email.toLowerCase() == accEmail.toLowerCase(),
        );
        if (acc != null) {
          isExchange = acc.incomingProtocol == 'exchange';
        }
      }

      if (!isExchange) {
        cat = 'email';
      }
    }
    return _categoryLabel(cat);
  }

  String _categoryLabel(String cat) {
    switch (cat) {
      case 'ministry':
        return 'Ministério';
      case 'personal':
        return 'Pessoal';
      case 'study':
        return 'Estudo';
      case 'question':
        return 'Dúvida';
      case 'idea':
        return 'Ideia';
      case 'email_jw':
        return 'JW Mail';
      case 'email':
        return 'E-mail';
      case 'hub_comms':
        return 'Comunicação Hub';
      case 'hub_letter':
        return 'Carta Hub';
      case 'hub_form':
        return 'Formulário Hub';
      default:
        return cat;
    }
  }

  String _entityTypeLabel(String entity) {
    switch (entity) {
      case 'task':
        return 'Tarefa';
      case 'project':
        return 'Projeto';
      case 'note':
        return 'Nota';
      case 'question':
        return 'Dúvida Teocrática';
      default:
        return entity;
    }
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);

    if (diff.inMinutes < 1) return 'Agora';
    if (diff.inMinutes < 60) return 'há ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'há ${diff.inHours}h';
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  // ==========================================
  // EXPORTAÇÃO DINÂMICA
  // ==========================================

  void _showExportInboxModal(InboxEntry entry) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.download_rounded, color: AppTheme.primaryBlue),
                  SizedBox(width: 8),
                  Text(
                    'Exportar Item do Inbox',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Escolha o formato para exportar e baixar ou copiar o conteúdo:',
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(height: 16),
              ListTile(
                key: const Key('btn_export_inbox_pdf'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFEE2E2),
                  child: Icon(
                    Icons.picture_as_pdf_outlined,
                    color: Color(0xFFDC2626),
                  ),
                ),
                title: const Text('Documento PDF (.pdf)'),
                subtitle: const Text(
                  'Gera documento formatado offline pronto para impressão',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await ref
                        .read(jwEmailServiceProvider)
                        .exportInboxEntry(entry, format: 'pdf');
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('PDF da anotação gerado com sucesso!'),
                        ),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Falha ao gerar PDF: $e'),
                          backgroundColor: Colors.redAccent,
                        ),
                      );
                    }
                  }
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEFF6FF),
                  child: Icon(Icons.code, color: Color(0xFF3B82F6)),
                ),
                title: const Text('Markdown (.md)'),
                subtitle: const Text(
                  'Formatado com cabeçalho, pronto para documentação',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(jwEmailServiceProvider)
                      .exportInboxEntry(entry, format: 'markdown');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Nota copiada e arquivo Markdown gerado!',
                        ),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFF0FDF4),
                  child: Icon(Icons.text_snippet, color: Color(0xFF10B981)),
                ),
                title: const Text('Texto Simples (.txt)'),
                subtitle: const Text('Copia texto puro e baixa arquivo .txt'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(jwEmailServiceProvider)
                      .exportInboxEntry(entry, format: 'text');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Nota copiada em texto puro!'),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showExportEmailModal(JwEmailMessage msg) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.forward_to_inbox, color: AppTheme.primaryBlue),
                  SizedBox(width: 8),
                  Text(
                    'Exportar Correspondência / E-mail',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Escolha o formato desejado para salvar no disco ou copiar:',
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(height: 16),
              ListTile(
                key: const Key('btn_export_email_pdf'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFEE2E2),
                  child: Icon(
                    Icons.picture_as_pdf_outlined,
                    color: Color(0xFFDC2626),
                  ),
                ),
                title: const Text('Documento PDF (.pdf)'),
                subtitle: const Text(
                  'Exporta remetente, data e corpo formatado em PDF offline',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await ref
                        .read(jwEmailServiceProvider)
                        .exportEmail(msg, format: 'pdf');
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('PDF do e-mail gerado com sucesso!'),
                        ),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Falha ao gerar PDF do e-mail: $e'),
                          backgroundColor: Colors.redAccent,
                        ),
                      );
                    }
                  }
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEFF6FF),
                  child: Icon(Icons.code, color: Color(0xFF3B82F6)),
                ),
                title: const Text('Markdown (.md)'),
                subtitle: const Text(
                  'Metadados teocráticos e corpo formatado em Markdown',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(jwEmailServiceProvider)
                      .exportEmail(msg, format: 'markdown');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'E-mail copiado e arquivo Markdown baixado!',
                        ),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFEF3C7),
                  child: Icon(Icons.mail_outline, color: Color(0xFFD97706)),
                ),
                title: const Text('Formato Padrão RFC822 / E-mail (.eml)'),
                subtitle: const Text(
                  'Compatível com clientes de e-mail e arquivos oficiais',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(jwEmailServiceProvider)
                      .exportEmail(msg, format: 'eml');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Arquivo .eml gerado com sucesso!'),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFF0FDF4),
                  child: Icon(Icons.text_snippet, color: Color(0xFF10B981)),
                ),
                title: const Text('Texto Puro (.txt)'),
                subtitle: const Text(
                  'Copia para a área de transferência e baixa .txt',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(jwEmailServiceProvider)
                      .exportEmail(msg, format: 'text');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Conteúdo copiado em texto puro!'),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // ABA: JW MAIL (RETENÇÃO PERMANENTE)
  // ==========================================

  Widget _buildHubRestrictedTab(bool isDark) {
    final biometric = ref.watch(biometricAuthServiceProvider);
    final isUnlocked = biometric.isSessionUnlocked;

    if (!isUnlocked) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.fingerprint_rounded,
                  size: 56,
                  color: Color(0xFF6366F1),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Área Restrita — Hub JW.org',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Cartas ao Corpo de Anciãos, comunicados confidenciais e formulários teocráticos são protegidos por criptografia e biometria.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                ),
                icon: const Icon(Icons.lock_open, size: 18),
                label: const Text(
                  'Autenticar com Biometria / PIN',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                onPressed: () async {
                  final authenticated = await biometric.authenticate(
                    context: context,
                    localizedReason: 'Confirme sua identidade para acessar as cartas e formulários do Hub.',
                  );
                  if (authenticated && mounted) {
                    _updateState(() {});
                  }
                },
              ),
            ],
          ),
        ),
      );
    }

    final emailService = ref.watch(jwEmailServiceProvider);

    return Column(
      children: [
        // Status da Sessão Desbloqueada
        Container(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF10B981).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: const Color(0xFF10B981).withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.verified_user,
                size: 20,
                color: Color(0xFF10B981),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Sessão Desbloqueada (Hub.jw.org)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF047857),
                  ),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.lock, size: 16),
                label: const Text('Bloquear', style: TextStyle(fontSize: 12)),
                onPressed: () {
                  biometric.lockSession();
                  _updateState(() {});
                },
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // Lista de Cartas e Formulários do Hub
        Expanded(
          child: StreamBuilder<List<JwEmailMessage>>(
            stream: emailService.watchRetainedEmails(
              hubOnly: true,
              searchQuery: _emailSearchController.text,
            ),
            builder: (ctx, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final letters = snapshot.data ?? [];
              if (letters.isEmpty) {
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 48,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Nenhuma correspondência restrita do Hub',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Cartas do corpo de anciãos e formulários oficiais sincronizados pelo IMAP serão armazenados aqui sob proteção biométrica.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                itemCount: letters.length,
                separatorBuilder: (c, i) => const SizedBox(height: 4),
                itemBuilder: (c, i) {
                  final letter = letters[i];
                  return _buildEmailCard(
                    letter,
                    isDark,
                    isHub: true,
                    onTap: () => _openEmailAndMarkRead(
                      letter,
                      _cachedAccounts,
                      isMasterDetail: false,
                      openModalInstead: true,
                      isHub: true,
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // ==========================================
  // CARD DE E-MAIL / CARTA
  // ==========================================
}
