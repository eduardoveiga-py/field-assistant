part of '../inbox_screen.dart';

/// Visualizador profissional de corpo de e-mail com tipografia limpa,
/// blocos estilizados de respostas (> citação) e limpeza garantida de tags de markdown.
class _ProfessionalEmailBodyView extends StatefulWidget {
  final String text;
  final String? html;
  final bool isDark;
  final List<Map<String, dynamic>> attachments;
  final AppDatabase? db;
  final String? offlineEntryId;

  const _ProfessionalEmailBodyView({
    required this.text,
    this.html,
    required this.isDark,
    this.attachments = const [],
    this.db,
    this.offlineEntryId,
  });

  @override
  State<_ProfessionalEmailBodyView> createState() =>
      _ProfessionalEmailBodyViewState();
}

class _ProfessionalEmailBodyViewState
    extends State<_ProfessionalEmailBodyView> {
  final List<GestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  static String _cleanHtmlAndEntities(String raw) {
    return EmailHtmlSanitizer.extractPlainText(raw);
  }

  List<InlineSpan> _parseSpans(String rawText, TextStyle baseStyle) {
    final cleaned = _cleanHtmlAndEntities(rawText);
    final spans = <InlineSpan>[];
    final tokenRegex = RegExp(
      r'(\*\*\*([^\*]+?)\*\*\*)'
      r'|(\*\*([^\*]+?)\*\*)'
      r'|((?<!\*)\*([^\*\s\n](?:[^\*\n]*?[^\*\s\n])?)\*(?!\*))'
      r'|((?<!\w)___([^_]+?)___(?!\w))'
      r'|((?<!\w)__([^_]+?)__(?!\w))'
      r'|((?<!\w)_([^_ \n\t]+(?:\s+[^_ \n\t]+)*)_(?!\w))'
      r'|(`([^`]+?)`)'
      r'|(\[([^\]]+)\]\(([^\)]+)\))',
    );

    int lastEnd = 0;
    for (final m in tokenRegex.allMatches(cleaned)) {
      if (m.start > lastEnd) {
        final plain = cleaned.substring(lastEnd, m.start).replaceAll('**', '');
        if (plain.isNotEmpty) {
          spans.add(TextSpan(text: plain, style: baseStyle));
        }
      }
      if (m.group(2) != null) {
        spans.add(
          TextSpan(
            text: m.group(2)!,
            style: baseStyle.copyWith(
              fontWeight: FontWeight.bold,
              fontStyle: FontStyle.italic,
            ),
          ),
        );
      } else if (m.group(4) != null) {
        spans.add(
          TextSpan(
            text: m.group(4)!,
            style: baseStyle.copyWith(fontWeight: FontWeight.bold),
          ),
        );
      } else if (m.group(6) != null) {
        spans.add(
          TextSpan(
            text: m.group(6)!,
            style: baseStyle.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      } else if (m.group(8) != null) {
        spans.add(
          TextSpan(
            text: m.group(8)!,
            style: baseStyle.copyWith(
              fontWeight: FontWeight.bold,
              fontStyle: FontStyle.italic,
            ),
          ),
        );
      } else if (m.group(10) != null) {
        spans.add(
          TextSpan(
            text: m.group(10)!,
            style: baseStyle.copyWith(fontWeight: FontWeight.bold),
          ),
        );
      } else if (m.group(12) != null) {
        spans.add(
          TextSpan(
            text: m.group(12)!,
            style: baseStyle.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      } else if (m.group(14) != null) {
        spans.add(
          TextSpan(
            text: m.group(14)!,
            style: baseStyle.copyWith(
              fontFamily: 'monospace',
              backgroundColor: baseStyle.color?.withValues(alpha: 0.08),
            ),
          ),
        );
      } else if (m.group(16) != null) {
        final url = m.group(17) ?? '';
        TapGestureRecognizer? rec;
        if (url.isNotEmpty) {
          rec = TapGestureRecognizer()
            ..onTap = () => AppReferenceViewer.openUrl(context, url);
          _recognizers.add(rec);
        }
        spans.add(
          TextSpan(
            text: m.group(16)!,
            recognizer: rec,
            style: baseStyle.copyWith(
              color: AppTheme.primaryBlue,
              decoration: TextDecoration.underline,
            ),
          ),
        );
      }
      lastEnd = m.end;
    }

    if (lastEnd < cleaned.length) {
      final plain = cleaned.substring(lastEnd).replaceAll('**', '');
      if (plain.isNotEmpty) {
        spans.add(TextSpan(text: plain, style: baseStyle));
      }
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final isDark = widget.isDark;
    final html = widget.html;
    final text = widget.text;
    final attachments = widget.attachments;
    final baseStyle = TextStyle(
      fontSize: 14.5,
      height: 1.55,
      letterSpacing: 0.15,
      color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B),
    );

    final effectiveHtml = (html != null && html.trim().isNotEmpty)
        ? html
        : (EmailHtmlSanitizer.looksLikeHtml(text) ? text : null);

    if (effectiveHtml != null && effectiveHtml.trim().isNotEmpty) {
      final cleanHtml = EmailHtmlSanitizer.sanitizeHtmlForDisplay(
        effectiveHtml,
      );
      if (cleanHtml.isNotEmpty) {
        final db = widget.db;
        final offlineId = widget.offlineEntryId;
        if (db != null && offlineId != null && offlineId.isNotEmpty) {
          return FutureBuilder<String>(
            future: EmailOfflineCacheService.resolveOfflineHtmlWithCachedImages(
              db: db,
              entryId: offlineId,
              html: effectiveHtml,
            ),
            initialData: effectiveHtml,
            builder: (context, snapshot) {
              return EmailHtmlFrame(
                html: snapshot.data ?? effectiveHtml,
                attachments: attachments,
              );
            },
          );
        }
        return EmailHtmlFrame(html: effectiveHtml, attachments: attachments);
      }
    }

    final cleanFull = _cleanHtmlAndEntities(text).trim();
    if (cleanFull.isEmpty) {
      return Text(
        '(Mensagem sem conteúdo textual)',
        style: TextStyle(
          fontStyle: FontStyle.italic,
          color: Colors.grey.shade500,
        ),
      );
    }

    final paragraphs = cleanFull.split(RegExp(r'\n{2,}'));

    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final p in paragraphs) ...[
            if (p.trim().startsWith('>'))
              Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E293B).withValues(alpha: 0.7)
                      : const Color(0xFFF1F5F9),
                  border: const Border(
                    left: BorderSide(color: Color(0xFF94A3B8), width: 3.5),
                  ),
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(6),
                  ),
                ),
                child: Text.rich(
                  TextSpan(
                    children: _parseSpans(
                      p
                          .replaceAll(RegExp(r'^>\s*', multiLine: true), '')
                          .trim(),
                      baseStyle.copyWith(
                        fontStyle: FontStyle.italic,
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B),
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text.rich(
                  TextSpan(children: _parseSpans(p.trim(), baseStyle)),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
