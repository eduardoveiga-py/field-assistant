import 'dart:async' show StreamSubscription, unawaited;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../database/app_database.dart';
import '../../knowledge/knowledge_backlink_indexer.dart';
import '../../knowledge/reading_bookmark_service.dart';
import '../../references/app_reference.dart';
import '../../reports/knowledge_and_email_pdf_service.dart';
import '../providers.dart';
import 'app_inline_image_view.dart';
import 'app_reference_viewer.dart';
import 'highlight_text_helper.dart';
import 'jw_highlight_floating_toolbar.dart';
import 'knowledge/rich_block_markdown_view.dart';
import 'universal_attachment_viewer.dart';

/// Snapshot reativo usado para atualizar o leitor aberto quando uma nota/dúvida
/// é editada sem fechar o leitor nem perder a posição de rolagem.
class KnowledgeReaderItemSnapshot {
  final String title;
  final String content;
  final String category;
  final DateTime? updatedAt;
  final List<String> tags;
  final String? subtitle;

  const KnowledgeReaderItemSnapshot({
    required this.title,
    required this.content,
    required this.category,
    this.updatedAt,
    this.tags = const [],
    this.subtitle,
  });
}

/// Abre a janela dedicada para leitura completa e imersiva de itens do aplicativo,
/// com suporte a links/referências cruzadas e sublinhado colorido estilo JW Library.
Future<void> showKnowledgeItemReader(
  BuildContext context, {
  required String title,
  required String content,
  required String category,
  required String itemType, // 'Nota', 'Dúvida', 'Documento', 'Recurso', ...
  DateTime? updatedAt,
  List<String> tags = const [],
  List<Map<String, dynamic>> attachments = const [],
  String? url,
  String? subtitle,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
  VoidCallback? onExport,
  Future<void> Function()? onExportPdf,
  bool allowHighlights = false,
  Future<void> Function(String updatedContent)? onContentUpdated,
  VoidCallback? onJumpToTab,
  String jumpToTabLabel = 'Ir para a aba',
  String? backlinkTargetType,
  String? backlinkTargetId,
  String? bookmarkItemId,
  bool initialFullScreen = false,
  bool keepOpenOnEdit = false,
  Stream<KnowledgeReaderItemSnapshot?>? itemStream,
  double initialScrollOffset = 0.0,
}) async {
  await showDialog(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => KnowledgeItemReaderDialog(
      title: title,
      content: content,
      category: category,
      itemType: itemType,
      updatedAt: updatedAt,
      tags: tags,
      attachments: attachments,
      url: url,
      subtitle: subtitle,
      onEdit: onEdit,
      onDelete: onDelete,
      onExport: onExport,
      onExportPdf: onExportPdf,
      allowHighlights: allowHighlights,
      onContentUpdated: onContentUpdated,
      onJumpToTab: onJumpToTab,
      jumpToTabLabel: jumpToTabLabel,
      backlinkTargetType: backlinkTargetType,
      backlinkTargetId: backlinkTargetId,
      bookmarkItemId: bookmarkItemId,
      initialFullScreen: initialFullScreen,
      keepOpenOnEdit: keepOpenOnEdit,
      itemStream: itemStream,
      initialScrollOffset: initialScrollOffset,
    ),
  );
}

class _ContentSegment {
  final bool isImage;
  final int rawStart;
  final int rawEnd;
  final String text;
  final String? imageAlt;
  final String? imageSrc;

  const _ContentSegment.text({
    required this.rawStart,
    required this.rawEnd,
    required this.text,
  }) : isImage = false,
       imageAlt = null,
       imageSrc = null;

  const _ContentSegment.image({
    required this.rawStart,
    required this.rawEnd,
    required this.imageAlt,
    required this.imageSrc,
  }) : isImage = true,
       text = '';
}

/// Diálogo imersivo com leitor rico em Markdown, imagens inline, referências cruzadas,
/// textos bíblicos TNM e sublinhado direto em seleção no estilo JW Library.
class KnowledgeItemReaderDialog extends StatefulWidget {
  final String title;
  final String content;
  final String category;
  final String itemType;
  final DateTime? updatedAt;
  final List<String> tags;
  final List<Map<String, dynamic>> attachments;
  final String? url;
  final String? subtitle;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onExport;
  final Future<void> Function()? onExportPdf;
  final bool allowHighlights;
  final Future<void> Function(String updatedContent)? onContentUpdated;
  final VoidCallback? onJumpToTab;
  final String jumpToTabLabel;
  final String? backlinkTargetType;
  final String? backlinkTargetId;
  final String? bookmarkItemId;
  final bool initialFullScreen;
  final bool keepOpenOnEdit;
  final Stream<KnowledgeReaderItemSnapshot?>? itemStream;
  final double initialScrollOffset;

  const KnowledgeItemReaderDialog({
    super.key,
    required this.title,
    required this.content,
    required this.category,
    required this.itemType,
    this.updatedAt,
    this.tags = const [],
    this.attachments = const [],
    this.url,
    this.subtitle,
    this.onEdit,
    this.onDelete,
    this.onExport,
    this.onExportPdf,
    this.allowHighlights = false,
    this.onContentUpdated,
    this.onJumpToTab,
    this.jumpToTabLabel = 'Ir para a aba',
    this.backlinkTargetType,
    this.backlinkTargetId,
    this.bookmarkItemId,
    this.initialFullScreen = false,
    this.keepOpenOnEdit = false,
    this.itemStream,
    this.initialScrollOffset = 0.0,
  });

  @override
  State<KnowledgeItemReaderDialog> createState() =>
      _KnowledgeItemReaderDialogState();
}

class _KnowledgeItemReaderDialogState extends State<KnowledgeItemReaderDialog> {
  late String _title;
  late String _content;
  late String _category;
  DateTime? _updatedAt;
  late List<String> _tags;
  String? _subtitle;
  late bool _isFullScreen;
  final List<GestureRecognizer> _recognizers = [];
  final JwHighlightFloatingController _hlFloating =
      JwHighlightFloatingController();
  final ScrollController _scrollCtrl = ScrollController();
  StreamSubscription<KnowledgeReaderItemSnapshot?>? _itemSub;
  ReadingBookmarkEntry? _bookmark;

  String get _effectiveBookmarkId =>
      widget.bookmarkItemId ??
      ReadingBookmarkService.makeItemId(
        backlinkTargetType: widget.backlinkTargetType,
        backlinkTargetId: widget.backlinkTargetId,
        itemType: widget.itemType,
        title: _title,
      );

  @override
  void initState() {
    super.initState();
    _title = widget.title;
    _content = widget.content;
    _category = widget.category;
    _updatedAt = widget.updatedAt;
    _tags = widget.tags;
    _subtitle = widget.subtitle;
    _isFullScreen = widget.initialFullScreen;
    _subscribeItemStream();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialScrollOffset > 0 && _scrollCtrl.hasClients) {
        final maxExt = _scrollCtrl.position.maxScrollExtent;
        _scrollCtrl.jumpTo(widget.initialScrollOffset.clamp(0.0, maxExt));
      }
      unawaited(_loadBookmark());
    });
  }

  void _subscribeItemStream() {
    _itemSub?.cancel();
    _itemSub = null;
    final stream = widget.itemStream;
    if (stream == null) return;
    _itemSub = stream.listen((snap) {
      if (!mounted || snap == null) return;
      final savedOffset = _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
      setState(() {
        _title = snap.title;
        _content = snap.content;
        _category = snap.category;
        _updatedAt = snap.updatedAt ?? _updatedAt;
        _tags = snap.tags;
        _subtitle = snap.subtitle;
      });
      if (savedOffset > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollCtrl.hasClients) return;
          final maxExt = _scrollCtrl.position.maxScrollExtent;
          final target = savedOffset.clamp(0.0, maxExt);
          if ((_scrollCtrl.offset - target).abs() > 1.0) {
            _scrollCtrl.jumpTo(target);
          }
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant KnowledgeItemReaderDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemStream != widget.itemStream) {
      _subscribeItemStream();
    }
    if (oldWidget.content != widget.content) {
      _content = widget.content;
    }
    if (oldWidget.title != widget.title) {
      _title = widget.title;
    }
    if (oldWidget.category != widget.category) {
      _category = widget.category;
    }
    if (oldWidget.tags != widget.tags) {
      _tags = widget.tags;
    }
    if (oldWidget.subtitle != widget.subtitle) {
      _subtitle = widget.subtitle;
    }
    if (oldWidget.updatedAt != widget.updatedAt) {
      _updatedAt = widget.updatedAt;
    }
  }

  @override
  void dispose() {
    _itemSub?.cancel();
    _scrollCtrl.dispose();
    _hlFloating.dispose();
    _disposeRecognizers();
    super.dispose();
  }

  AppDatabase? _tryReadDatabase() {
    if (!mounted) return null;
    try {
      return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(databaseProvider);
    } on StateError {
      // Widget aberto em contexto standalone sem ProviderScope ancestral.
      return null;
    } catch (e, st) {
      AppLogger.debug('Leitor sem Database disponível para marcador: $e', st);
      return null;
    }
  }

  Future<void> _loadBookmark() async {
    final db = _tryReadDatabase();
    if (db == null) return;
    try {
      final loaded = await ReadingBookmarkService.getBookmark(
        db,
        _effectiveBookmarkId,
      );
      if (mounted && loaded != null) {
        setState(() => _bookmark = loaded);
      }
    } catch (e, st) {
      AppLogger.debug('Falha ao carregar marcador de leitura: $e', st);
    }
  }

  Future<void> _saveReadingBookmark() async {
    final db = _tryReadDatabase();
    final offset = _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
    final maxExt = _scrollCtrl.hasClients
        ? _scrollCtrl.position.maxScrollExtent
        : 0.0;
    final progress = maxExt > 0 ? (offset / maxExt).clamp(0.0, 1.0) : 0.0;
    final entry = ReadingBookmarkEntry(
      itemId: _effectiveBookmarkId,
      title: _title,
      itemType: widget.itemType,
      scrollOffset: offset,
      maxScrollExtent: maxExt,
      progress: progress,
      updatedAt: DateTime.now().toUtc(),
    );
    if (db != null) {
      await ReadingBookmarkService.saveBookmark(db, entry: entry);
    }
    if (!mounted) return;
    setState(() => _bookmark = entry);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Marcador de página salvo em ${entry.percent}% da leitura!',
        ),
      ),
    );
  }

  Future<void> _jumpToBookmark() async {
    final bm = _bookmark;
    if (bm == null || !_scrollCtrl.hasClients) return;
    final maxExt = _scrollCtrl.position.maxScrollExtent;
    final desired = (bm.maxScrollExtent > 0 && maxExt > 0)
        ? (bm.progress * maxExt)
        : bm.scrollOffset;
    final target = desired.clamp(0.0, maxExt);
    await _scrollCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _clearReadingBookmark() async {
    final db = _tryReadDatabase();
    if (db != null) {
      await ReadingBookmarkService.clearBookmark(db, _effectiveBookmarkId);
    }
    if (!mounted) return;
    setState(() => _bookmark = null);
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  bool get _canInteractiveHighlight =>
      widget.allowHighlights && widget.onContentUpdated != null;

  IconData _getTypeIcon() {
    switch (widget.itemType.toLowerCase()) {
      case 'nota':
        return Icons.note_outlined;
      case 'dúvida':
      case 'duvida':
      case 'pergunta':
        return Icons.help_outline_rounded;
      case 'documento':
        return Icons.description_outlined;
      case 'recurso':
        return Icons.link_rounded;
      case 'tarefa':
        return Icons.task_alt_outlined;
      case 'projeto':
        return Icons.folder_special_outlined;
      case 'captura':
        return Icons.inbox_outlined;
      case 'pesquisa':
        return Icons.auto_stories_outlined;
      case 'experiência':
      case 'experiencia':
        return Icons.auto_awesome_outlined;
      default:
        return Icons.menu_book_rounded;
    }
  }

  Color _getTypeColor() {
    switch (widget.itemType.toLowerCase()) {
      case 'nota':
        return const Color(0xFF8B5CF6);
      case 'dúvida':
      case 'duvida':
      case 'pergunta':
        return const Color(0xFFF59E0B);
      case 'documento':
        return AppTheme.primaryBlue;
      case 'recurso':
        return Colors.teal;
      case 'tarefa':
      case 'projeto':
        return const Color(0xFF10B981);
      default:
        return AppTheme.primaryBlue;
    }
  }

  Future<void> _openUrlOrReference(BuildContext context, String urlStr) async {
    if (AppReferenceHelper.isAppReferenceUrl(urlStr)) {
      await AppReferenceViewer.openUrl(context, urlStr);
      return;
    }
    try {
      final uri = Uri.parse(urlStr);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível abrir o link: $urlStr')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao abrir link: $e')));
      }
    }
  }

  List<_ContentSegment> _splitSegments(String rawText) {
    // Extrai tanto ![alt](src) quanto referências do Banco de Gravuras
    // [🖼️ legenda](app://ref/picture/<id>) (mesmo com <u> legado) para exibir a imagem em si.
    final mediaRegex = RegExp(
      r'!\[([^\]]*)\]\(([^\)]+)\)|(?:<u\b[^>]*>)?\[([^\]]*)\]\((app://ref/picture/[^)\s]+)\)(?:</u>)?',
      multiLine: true,
      caseSensitive: false,
    );
    final matches = mediaRegex.allMatches(rawText).toList();
    if (matches.isEmpty) {
      return [
        _ContentSegment.text(
          rawStart: 0,
          rawEnd: rawText.length,
          text: rawText,
        ),
      ];
    }

    final segments = <_ContentSegment>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        final slice = rawText.substring(cursor, m.start);
        if (slice.trim().isNotEmpty) {
          segments.add(
            _ContentSegment.text(
              rawStart: cursor,
              rawEnd: m.start,
              text: slice,
            ),
          );
        }
      }
      final rawAlt = m.group(1) ?? m.group(3) ?? 'Imagem';
      final cleanAlt = HighlightTextHelper.stripHighlightTags(rawAlt)
          .replaceFirst(RegExp(r'^🖼️\s*'), '')
          .trim();
      final src = m.group(2) ?? m.group(4) ?? '';
      segments.add(
        _ContentSegment.image(
          rawStart: m.start,
          rawEnd: m.end,
          imageAlt: cleanAlt.isEmpty ? 'Imagem' : cleanAlt,
          imageSrc: src,
        ),
      );
      cursor = m.end;
      while (cursor < rawText.length &&
          (rawText[cursor] == '\n' || rawText[cursor] == '\r')) {
        cursor++;
      }
    }
    if (cursor < rawText.length) {
      final tail = rawText.substring(cursor);
      if (tail.trim().isNotEmpty) {
        segments.add(
          _ContentSegment.text(
            rawStart: cursor,
            rawEnd: rawText.length,
            text: tail,
          ),
        );
      }
    }
    return segments;
  }

  Future<void> _applyColorToSelection({
    required _ContentSegment segment,
    required MappedRichTextResult mapped,
    required int selStart,
    required int selEnd,
    required String? colorHex,
  }) async {
    final updatedSegText = HighlightTextHelper.applyUnderlineWithMap(
      rawText: segment.text,
      map: mapped,
      selectionStart: selStart,
      selectionEnd: selEnd,
      colorHex: colorHex,
    );
    if (updatedSegText == segment.text) return;

    final updatedFull = _content.replaceRange(
      segment.rawStart,
      segment.rawEnd,
      updatedSegText,
    );

    _hlFloating.hide();
    setState(() {
      _content = updatedFull;
    });

    if (widget.onContentUpdated != null) {
      await widget.onContentUpdated!(updatedFull);
    }
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final typeColor = _getTypeColor();

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF111827) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFE2E8F0),
        ),
      ),
      insetPadding: _isFullScreen
          ? const EdgeInsets.all(8)
          : const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(
          width: _isFullScreen ? double.infinity : 800,
          height: _isFullScreen ? double.infinity : 690,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Barra Superior / Cabeçalho
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      typeColor.withValues(alpha: isDark ? 0.16 : 0.08),
                      isDark
                          ? const Color(0xFF172033)
                          : const Color(0xFFF8FAFC),
                    ],
                  ),
                  border: Border(
                    bottom: BorderSide(
                      color: isDark ? Colors.white10 : Colors.black12,
                    ),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: typeColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(_getTypeIcon(), color: typeColor, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: typeColor.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  widget.itemType.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: typeColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? Colors.white10
                                        : Colors.black.withValues(alpha: 0.05),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    _category,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? const Color(0xFFCBD5E1)
                                          : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                              if (_updatedAt != null) ...[
                                const SizedBox(width: 8),
                                Text(
                                  '${_updatedAt!.day.toString().padLeft(2, '0')}/${_updatedAt!.month.toString().padLeft(2, '0')}/${_updatedAt!.year}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _title,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              height: 1.25,
                            ),
                          ),
                          if (_subtitle != null && _subtitle!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              _subtitle!,
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (widget.onJumpToTab != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: TextButton.icon(
                          key: const Key('btn_reader_jump_to_tab'),
                          icon: const Icon(Icons.open_in_browser, size: 17),
                          label: Text(
                            widget.jumpToTabLabel,
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            widget.onJumpToTab!();
                          },
                        ),
                      ),
                    IconButton(
                      key: const Key('btn_reader_bookmark_page'),
                      icon: Icon(
                        _bookmark != null
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        size: 20,
                        color: _bookmark != null
                            ? const Color(0xFFF59E0B)
                            : null,
                      ),
                      tooltip: _bookmark != null
                          ? 'Atualizar marcador onde parei'
                          : 'Marcar página (onde parei)',
                      onPressed: _saveReadingBookmark,
                    ),
                    IconButton(
                      icon: Icon(
                        _isFullScreen
                            ? Icons.close_fullscreen
                            : Icons.open_in_full,
                      ),
                      tooltip: _isFullScreen
                          ? 'Sair da tela cheia'
                          : 'Tela cheia',
                      onPressed: () =>
                          setState(() => _isFullScreen = !_isFullScreen),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Fechar Leitor',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              // Barra de Tags e Ações Rápidas
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                color: isDark
                    ? const Color(0xFF131D31)
                    : const Color(0xFFF1F5F9),
                child: Row(
                  children: [
                    Expanded(
                      child: _tags.isNotEmpty
                          ? SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: _tags.map((t) {
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Chip(
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      avatar: const Icon(
                                        Icons.tag,
                                        size: 12,
                                        color: AppTheme.primaryBlue,
                                      ),
                                      label: Text(
                                        t,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      backgroundColor: AppTheme.primaryBlue
                                          .withValues(alpha: 0.1),
                                      side: BorderSide.none,
                                    ),
                                  );
                                }).toList(),
                              ),
                            )
                          : Text(
                              'Sem tags vinculadas',
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark
                                    ? const Color(0xFF64748B)
                                    : const Color(0xFF94A3B8),
                              ),
                            ),
                    ),
                    if (widget.url != null && widget.url!.isNotEmpty)
                      IconButton(
                        icon: const Icon(
                          Icons.open_in_new,
                          size: 18,
                          color: Colors.teal,
                        ),
                        tooltip: 'Abrir link original',
                        onPressed: () =>
                            _openUrlOrReference(context, widget.url!),
                      ),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 18),
                      tooltip: 'Copiar conteúdo',
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: '$_title\n\n$_content'),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Conteúdo copiado para a área de transferência!',
                            ),
                          ),
                        );
                      },
                    ),
                    IconButton(
                      key: const Key('btn_reader_export_pdf'),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      tooltip: 'Exportar PDF',
                      onPressed: () async {
                        try {
                          if (widget.onExportPdf != null) {
                            await widget.onExportPdf!();
                          } else {
                            await KnowledgeAndEmailPdfService.exportSingleItemPdf(
                              title: _title,
                              content: _content,
                              itemType: widget.itemType,
                              category: _category,
                              subtitle: _subtitle,
                              url: widget.url,
                              tags: _tags,
                              updatedAt: _updatedAt,
                            );
                          }
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('PDF gerado com sucesso!'),
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Erro ao gerar PDF: $e'),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      },
                    ),
                    if (widget.onExport != null)
                      IconButton(
                        icon: const Icon(Icons.share_outlined, size: 18),
                        tooltip: 'Exportar',
                        onPressed: widget.onExport,
                      ),
                    if (widget.onEdit != null)
                      IconButton(
                        key: const Key('btn_reader_edit'),
                        icon: const Icon(
                          Icons.edit_outlined,
                          size: 18,
                          color: AppTheme.primaryBlue,
                        ),
                        tooltip: 'Editar',
                        onPressed: () {
                          if (!widget.keepOpenOnEdit) {
                            Navigator.of(context).pop();
                          }
                          widget.onEdit!();
                        },
                      ),
                    if (widget.onDelete != null)
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: Colors.redAccent,
                        ),
                        tooltip: 'Excluir',
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onDelete!();
                        },
                      ),
                  ],
                ),
              ),

              // Barra de marcador de página ("onde parei")
              if (_bookmark != null)
                Container(
                  key: const Key('banner_reader_bookmark'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B)
                        .withValues(alpha: isDark ? 0.16 : 0.11),
                    border: Border(
                      bottom: BorderSide(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.30),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.bookmark_rounded,
                        size: 16,
                        color: Color(0xFFD97706),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Marcador salvo em ${_bookmark!.percent}% da leitura',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? const Color(0xFFFDE68A)
                                : const Color(0xFF92400E),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('btn_reader_jump_bookmark'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: _jumpToBookmark,
                        icon: const Icon(Icons.my_location_rounded, size: 15),
                        label: const Text(
                          'Voltar onde parei',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      IconButton(
                        key: const Key('btn_reader_clear_bookmark'),
                        tooltip: 'Remover marcador',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: _clearReadingBookmark,
                      ),
                    ],
                  ),
                ),

              // Conteúdo Formatado em Markdown com Referências Clicáveis e Sublinhado Direto
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: (_) {
                    _hlFloating.hide();
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildRichMarkdownBody(context, _content, isDark),
                        if (widget.attachments.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          const Divider(),
                          const Text(
                            'Anexos & Documentos:',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: widget.attachments.map((att) {
                              final name = att['name']?.toString() ?? 'anexo';
                              final path =
                                  att['path']?.toString() ??
                                  att['filePath']?.toString() ??
                                  '';
                              final type = att['type']?.toString() ?? 'file';

                              return ActionChip(
                                avatar: const Icon(
                                  Icons.attachment,
                                  size: 16,
                                  color: AppTheme.primaryBlue,
                                ),
                                label: Text(name),
                                onPressed: () {
                                  if (path.isNotEmpty) {
                                    showUniversalAttachmentViewer(
                                      context,
                                      filePath: path,
                                      title: name,
                                      fileType: type,
                                    );
                                  }
                                },
                              );
                            }).toList(),
                          ),
                        ],
                        if (widget.backlinkTargetType != null &&
                            widget.backlinkTargetId != null)
                          _ReaderBacklinksSection(
                            targetType: widget.backlinkTargetType!,
                            targetId: widget.backlinkTargetId!,
                            isDark: isDark,
                            onOpenUri: (uri) =>
                                _openUrlOrReference(context, uri),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRichMarkdownBody(
    BuildContext context,
    String rawText,
    bool isDark,
  ) {
    if (rawText.trim().isEmpty) {
      return Text(
        'Nenhum conteúdo adicional registrado.',
        style: TextStyle(
          color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
          fontStyle: FontStyle.italic,
        ),
      );
    }

    final baseStyle = TextStyle(
      fontSize: 15.2,
      height: 1.65,
      color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B),
    );

    if (SecondBrainBlockParser.containsRichBlocks(rawText) ||
        rawText.contains('"imgcfg:') ||
        RegExp(
          r'<(?:p|span)\b[^>]*style\s*=',
          caseSensitive: false,
        ).hasMatch(rawText)) {
      return RichBlockMarkdownView(
        text: rawText,
        style: baseStyle,
        isDark: isDark,
        allowHighlights: _canInteractiveHighlight,
        onLinkTap: (url) => _openUrlOrReference(context, url),
        onContentUpdated: widget.onContentUpdated != null
            ? (updated) async {
                if (mounted) {
                  setState(() => _content = updated);
                }
                await widget.onContentUpdated!(updated);
              }
            : null,
      );
    }

    final segments = _splitSegments(rawText);
    final widgets = <Widget>[];

    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      if (seg.isImage) {
        widgets.add(
          _buildInlineImage(
            context,
            seg.imageSrc ?? '',
            seg.imageAlt ?? 'Imagem',
            isDark,
          ),
        );
        widgets.add(const SizedBox(height: 12));
        continue;
      }

      final mapped = HighlightTextHelper.buildMappedSpans(
        seg.text,
        baseStyle,
        onLinkTap: (url) => _openUrlOrReference(context, url),
        disposables: _recognizers,
        isDark: isDark,
      );
      if (mapped.spans.isEmpty) continue;

      final anchorKey = GlobalKey();
      widgets.add(
        Listener(
          key: anchorKey,
          onPointerDown: (e) => _hlFloating.recordPointerDown(e.position),
          onPointerUp: (e) => _hlFloating.recordPointerUp(e.position),
          child: SelectableText.rich(
            TextSpan(children: mapped.spans),
            onSelectionChanged: _canInteractiveHighlight
                ? (sel, cause) {
                    if (sel.isValid &&
                        !sel.isCollapsed &&
                        sel.end > sel.start) {
                      final safeStart = sel.start.clamp(
                        0,
                        mapped.plainDisplayText.length,
                      );
                      final safeEnd = sel.end.clamp(
                        safeStart,
                        mapped.plainDisplayText.length,
                      );
                      _hlFloating.show(
                        context: context,
                        keyPrefix: 'reader',
                        anchorKey: anchorKey,
                        selectedText: mapped.plainDisplayText.substring(
                          safeStart,
                          safeEnd,
                        ),
                        onPickColor: (hex) => _applyColorToSelection(
                          segment: seg,
                          mapped: mapped,
                          selStart: sel.start,
                          selEnd: sel.end,
                          colorHex: hex,
                        ),
                      );
                    } else {
                      _hlFloating.hide();
                    }
                  }
                : null,
            contextMenuBuilder: (ctx, editableTextState) {
              final sel = editableTextState.textEditingValue.selection;
              final canHighlight =
                  _canInteractiveHighlight && sel.isValid && !sel.isCollapsed;
              final items = <ContextMenuButtonItem>[
                ...editableTextState.contextMenuButtonItems,
                if (canHighlight) ...[
                  for (final c in HighlightTextHelper.colors)
                    ContextMenuButtonItem(
                      label: 'Marcar (${c.label})',
                      onPressed: () {
                        ContextMenuController.removeAny();
                        _hlFloating.hide();
                        _applyColorToSelection(
                          segment: seg,
                          mapped: mapped,
                          selStart: sel.start,
                          selEnd: sel.end,
                          colorHex: c.hex,
                        );
                      },
                    ),
                  ContextMenuButtonItem(
                    label: 'Remover marcação',
                    onPressed: () {
                      ContextMenuController.removeAny();
                      _hlFloating.hide();
                      _applyColorToSelection(
                        segment: seg,
                        mapped: mapped,
                        selStart: sel.start,
                        selEnd: sel.end,
                        colorHex: null,
                      );
                    },
                  ),
                ],
              ];
              return AdaptiveTextSelectionToolbar.buttonItems(
                anchors: editableTextState.contextMenuAnchors,
                buttonItems: items,
              );
            },
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
  }

  Widget _buildInlineImage(
    BuildContext context,
    String src,
    String alt,
    bool isDark,
  ) {
    return AppInlineImageView(src: src, alt: alt, maxHeight: 280);
  }
}

class _ReaderBacklinksSection extends ConsumerWidget {
  final String targetType;
  final String targetId;
  final bool isDark;
  final ValueChanged<String> onOpenUri;

  const _ReaderBacklinksSection({
    required this.targetType,
    required this.targetId,
    required this.isDark,
    required this.onOpenUri,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(databaseProvider);
    return StreamBuilder<List<ResolvedBacklink>>(
      stream: KnowledgeBacklinkIndexer.watchBacklinksFor(
        db,
        targetType: targetType,
        targetId: targetId,
      ),
      builder: (context, snap) {
        final links = snap.data ?? const <ResolvedBacklink>[];
        if (links.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Divider(),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(
                    Icons.call_received_rounded,
                    size: 16,
                    color: Color(0xFF10B981),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Mencionado em (${links.length}):',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final link in links)
                    Builder(
                      builder: (_) {
                        final cat = AppRefCategory.fromTypeId(link.sourceType);
                        return ActionChip(
                          avatar: Icon(
                            Icons.link_rounded,
                            size: 15,
                            color: isDark
                                ? const Color(0xFF6EE7B7)
                                : const Color(0xFF047857),
                          ),
                          label: Text(
                            '${link.sourceTitle} • ${link.sourceSubtitle}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: cat == null
                              ? null
                              : () => onOpenUri(
                                  AppReferenceHelper.buildUri(
                                    cat,
                                    link.sourceId,
                                  ),
                                ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
