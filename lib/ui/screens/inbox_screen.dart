import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import 'package:file_picker/file_picker.dart';

import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../core/google_master_account_service.dart';
import '../../core/sync_timestamp.dart';
import '../../database/app_database.dart';
import '../../inbox/delegated_email_relay_service.dart';
import '../../inbox/email_account_model.dart';
import '../../inbox/email_contacts_manager.dart';
import '../../inbox/email_html_sanitizer.dart';
import '../../inbox/email_offline_cache_service.dart';
import '../../inbox/email_sync_coordinator.dart';
import '../../inbox/exchange_service.dart';
import '../../inbox/inbox_manager.dart';
import '../../inbox/jw_email_service.dart';
import '../../inbox/gmail_oauth_service.dart';
import '../../inbox/microsoft_oauth_service.dart';
import '../../inbox/oauth_token_store.dart';
import '../../hourglass/congregation_accounts_models.dart';
import '../../hourglass/congregation_accounts_repository.dart';
import '../../hourglass/pdf_text_extractor.dart' as acc_pdf;
import '../../knowledge/knowledge_manager.dart';
import '../../knowledge/pdf_text_extractor.dart';
import '../../pdf/web_pdf_rasterizer.dart';
import '../../references/app_reference.dart';
import '../../reports/binary_file_saver.dart';
import '../../research/research_manager.dart';
import '../../sync/media_bytes.dart';
import '../../sync/supabase_sync_service.dart';
import '../../voice_notes/audio_recording_service.dart';
import '../providers.dart';
import 'email_contacts_screen.dart';
import 'settings_screen.dart';
import '../widgets/adaptive_ministry_sheet.dart';
import '../widgets/collapsible_filter_header.dart';
import '../widgets/app_inline_image_view.dart';
import '../widgets/app_reference_viewer.dart';
import '../widgets/emoji_picker_sheet.dart';
import '../widgets/email_html_frame.dart';
import '../widgets/knowledge_item_reader_dialog.dart';
import '../widgets/managed_text_controllers.dart';
import '../widgets/markdown_preview_text.dart';
import '../widgets/microsoft_oauth_connect_dialog.dart';
import '../widgets/notion/notion_collection_views.dart';
import '../widgets/quick_capture_sheet.dart';
import '../widgets/rich_formatted_editing_controller.dart';
import '../widgets/rich_markdown_toolbar.dart';
import '../widgets/searchable_select.dart';
import '../widgets/universal_attachment_viewer.dart';

part 'inbox/inbox_sync_and_accounts.dart';
part 'inbox/inbox_captures_tab.dart';
part 'inbox/inbox_capture_cards.dart';
part 'inbox/inbox_conversion_dialogs.dart';
part 'inbox/inbox_export_and_helpers.dart';
part 'inbox/inbox_jw_mail_tab.dart';
part 'inbox/inbox_email_card.dart';
part 'inbox/inbox_email_detail_pane.dart';
part 'inbox/inbox_compose_sheet.dart';
part 'inbox/inbox_compose_account_send.dart';
part 'inbox/inbox_compose_legacy_send.dart';
part 'inbox/inbox_email_mutations.dart';
part 'inbox/inbox_email_body_view.dart';

/// Tela do Módulo A — Inbox Universal do Field Assistant.
/// Centraliza itens capturados com visualização em lista, reprodução de áudio,
/// visualização de anexos, e-mail teocrático JW.org (retenção permanente imune à purga de 90 dias),
/// correspondências restritas do Hub (com biometria) e pipeline de triagem/conversão sem perda de dados.
class InboxScreen extends ConsumerStatefulWidget {
  final int? initialTabIndex;
  final int navigationEpoch;

  const InboxScreen({
    super.key,
    this.initialTabIndex,
    this.navigationEpoch = 0,
  });

  /// Abre o compositor de e-mail completo (Gmail REST, Microsoft Graph, Exchange e SMTP)
  /// com suporte opcional a corpo e anexos pré-carregados (ex.: Documentos Oficiais em PDF/PNG/DOCX).
  static Future<void> showComposeSheet(
    BuildContext context,
    WidgetRef ref, {
    JwEmailMessage? existingDraft,
    String? initialTo,
    String? initialSubject,
    String? initialBody,
    String? initialAccountEmail,
    List<Map<String, dynamic>>? initialAttachments,
    String composeActionType = 'email_send',
    String? replyToEntryId,
    String? forwardFromEntryId,
  }) async {
    final db = ref.read(repositoryProvider).db;
    final accounts = await EmailAccountsManager.loadAccounts(db);

    EmailAccount? selectedAccount;
    if (existingDraft?.accountEmail != null &&
        existingDraft!.accountEmail!.isNotEmpty) {
      selectedAccount = accounts.firstWhereOrNull(
        (a) =>
            a.email.toLowerCase() == existingDraft.accountEmail!.toLowerCase(),
      );
    } else if (initialAccountEmail != null && initialAccountEmail.isNotEmpty) {
      selectedAccount = accounts.firstWhereOrNull(
        (a) => a.email.toLowerCase() == initialAccountEmail.toLowerCase(),
      );
    }
    selectedAccount ??=
        accounts.where((a) => a.isActive).firstOrNull ?? accounts.firstOrNull;

    if (!context.mounted) return;

    final initTo = existingDraft?.to ?? initialTo ?? '';
    final initCc = existingDraft?.cc.join(', ') ?? '';
    final initBcc = existingDraft?.bcc.join(', ') ?? '';
    final initSubject = existingDraft?.subject ?? initialSubject ?? '';
    final draftHtml = existingDraft?.bodyHtml?.trim() ?? '';
    final initBody = draftHtml.isNotEmpty
        ? draftHtml
        : (existingDraft?.bodyText ?? initialBody ?? '');
    final initTags = existingDraft?.tags.join(', ') ?? '';

    await _runInboxComposeModalSheet(
      context: context,
      ref: ref,
      accounts: accounts,
      initialSelectedAccount: selectedAccount,
      existingDraft: existingDraft,
      initTo: initTo,
      initCc: initCc,
      initBcc: initBcc,
      initSubject: initSubject,
      initBody: initBody,
      initTags: initTags,
      initialAttachments: initialAttachments,
      composeActionType: composeActionType,
      replyToEntryId: replyToEntryId,
      forwardFromEntryId: forwardFromEntryId,
    );
  }

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen>
    with SingleTickerProviderStateMixin {
  void _updateState(VoidCallback fn) => setState(fn);
  String _selectedFilter =
      'unprocessed'; // unprocessed, in_review, converted, all
  NotionViewMode _capturesViewMode = NotionViewMode.list;
  String? _selectedEntryId;
  late final AudioPlayerService _playerService;
  String? _currentlyPlayingPath;
  bool _isPlaying = false;

  late final TabController _tabController;
  final TextEditingController _emailSearchController = TextEditingController();
  String? _selectedEmailTag;
  String? _selectedEmailFolder;
  bool _unreadOnly = false;
  String? _selectedEmailAccount;
  String? _selectedEmailId;
  String? _stickyOpenedEmailId;
  bool _isEmailSelectionMode = false;
  final Set<String> _selectedEmailIds = <String>{};
  bool _isSyncingEmails = false;
  final ScrollController _emailsScrollController = ScrollController();
  final ScrollController _capturesScrollController = ScrollController();
  List<InboxEntry> _cachedCaptures = const [];
  List<JwEmailMessage> _cachedEmails = const [];
  String _selectedCaptureAccount = '__all__';
  List<EmailAccount> _cachedAccounts = const [];
  Future<List<EmailAccount>>? _accountsFuture;
  final Map<String, DateTime> _lastAuthWarnAt = {};

  Future<List<EmailAccount>> _getAccountsFuture() {
    final db = ref.read(repositoryProvider).db;
    return _accountsFuture ??= EmailAccountsManager.loadAccounts(db);
  }

  Future<void> _loadCachedAccounts() async {
    try {
      final db = ref.read(repositoryProvider).db;
      final future = EmailAccountsManager.loadAccounts(db);
      _accountsFuture = future;
      final accs = await future;
      if (mounted) setState(() => _cachedAccounts = accs);
    } catch (e, st) {
      AppLogger.warning('Falha ao carregar contas de e-mail em cache', e, st);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadCachedAccounts();
    final safeIdx = (widget.initialTabIndex ?? 0).clamp(0, 2);
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: safeIdx,
    );
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _playerService = RealAudioPlayerService();
    _playerService.playingStateStream.listen((isPlaying) {
      if (mounted) {
        setState(() {
          _isPlaying = isPlaying;
        });
      }
    });
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(() async {
          try {
            await ref.read(supabaseSyncServiceProvider).sync();
          } catch (e, st) {
            AppLogger.warning(
              'Falha na sincronização inicial do Supabase na Web',
              e,
              st,
            );
          }
        }());
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_syncEmailsSilently());
    });
  }

  Future<void> _syncEmailsSilently() async {
    if (_isSyncingEmails) return;
    try {
      final db = ref.read(repositoryProvider).db;
      final coordinator = EmailSyncCoordinator(
        db,
        jwEmailService: ref.read(jwEmailServiceProvider),
      );
      await coordinator.syncAll(interactive: false);
      if (mounted) setState(() {});
    } catch (e, st) {
      AppLogger.debug(
        'Sincronização silenciosa de e-mail encerrada com aviso: $e',
        st,
      );
    }
  }

  @override
  void didUpdateWidget(covariant InboxScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTabIndex != null &&
        (widget.initialTabIndex != oldWidget.initialTabIndex ||
            widget.navigationEpoch != oldWidget.navigationEpoch)) {
      final safeIdx = widget.initialTabIndex!.clamp(0, 2);
      if (_tabController.index != safeIdx) {
        _tabController.animateTo(safeIdx);
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _emailSearchController.dispose();
    _emailsScrollController.dispose();
    _capturesScrollController.dispose();
    _playerService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inboxMgr = ref.watch(inboxManagerProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final biometric = ref.watch(biometricAuthServiceProvider);
    final isUnlocked = biometric.isSessionUnlocked;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(
              Icons.all_inbox_rounded,
              color: AppTheme.primaryBlue,
              size: 24,
            ),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Inbox & JW Mail',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        actions: [
          if (isUnlocked) ...[
            IconButton(
              key: const Key('btn_email_contacts'),
              tooltip: 'Gerenciar Contatos de E-mail',
              icon: const Icon(
                Icons.contacts_outlined,
                color: AppTheme.primaryBlue,
              ),
              onPressed: _openEmailContactsManager,
            ),
            IconButton(
              tooltip: 'Bloquear Sessão da Inbox',
              icon: const Icon(Icons.lock, color: Colors.orangeAccent),
              onPressed: () {
                biometric.lockSession();
                setState(() {});
              },
            ),
            IconButton(
              tooltip: 'Sincronizar E-mails / Hub',
              icon: _isSyncingEmails
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_alt, color: AppTheme.primaryBlue),
              onPressed: _isSyncingEmails ? null : _syncEmails,
            ),
            IconButton(
              tooltip: 'Nova Captura',
              icon: const Icon(
                Icons.add_circle_outline,
                color: AppTheme.primaryBlue,
              ),
              onPressed: () => QuickCaptureSheet.show(context),
            ),
          ],
        ],
        bottom: isUnlocked
            ? PreferredSize(
                preferredSize: const Size.fromHeight(42),
                child: TabBar(
                  controller: _tabController,
                  tabs: const [
                    Tab(
                      height: 38,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.inbox, size: 18),
                            SizedBox(width: 4),
                            Text('Capturas'),
                          ],
                        ),
                      ),
                    ),
                    Tab(
                      height: 38,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.mark_email_unread_outlined, size: 18),
                            SizedBox(width: 4),
                            Text('JW Mail'),
                          ],
                        ),
                      ),
                    ),
                    Tab(
                      height: 38,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.shield_outlined, size: 18),
                            SizedBox(width: 4),
                            Text('Hub Restrito'),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : null,
      ),
      floatingActionButton: isUnlocked ? _buildFab() : null,
      body: isUnlocked
          ? TabBarView(
              controller: _tabController,
              children: [
                _buildCapturesTab(inboxMgr, isDark),
                _buildJwMailTab(isDark),
                _buildHubRestrictedTab(isDark),
              ],
            )
          : _buildLockedInboxScreen(isDark, biometric),
    );
  }

  Widget? _buildFab() {
    final isLargeScreen = MediaQuery.sizeOf(context).width >= 700;
    if (_tabController.index == 1 && isLargeScreen) {
      return null;
    }
    return FloatingActionButton.extended(
      onPressed: () {
        if (_tabController.index == 1) {
          _showNewDraftDialog();
        } else {
          QuickCaptureSheet.show(context);
        }
      },
      backgroundColor: AppTheme.primaryBlue,
      foregroundColor: Colors.white,
      icon: Icon(
        _tabController.index == 1 ? Icons.edit_note : Icons.bolt_rounded,
      ),
      label: Text(
        _tabController.index == 1 ? 'Novo Rascunho' : 'Captura Rápida',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
    );
  }
}
