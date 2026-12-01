part of '../inbox_screen.dart';

extension _InboxCapturesTab on _InboxScreenState {
  Widget _buildCapturesTab(InboxManager inboxMgr, bool isDark) {
    return Column(
      children: [
        // Filtros de Status
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildFilterChip(
                  'unprocessed',
                  'Pendentes',
                  Icons.hourglass_top,
                ),
                const SizedBox(width: 8),
                _buildFilterChip('in_review', 'Em Análise', Icons.rate_review),
                const SizedBox(width: 8),
                _buildFilterChip('converted', 'Processadas', Icons.task_alt),
                const SizedBox(width: 8),
                _buildFilterChip('all', 'Todas', Icons.list_alt),
              ],
            ),
          ),
        ),
        _buildCaptureAccountFilterBar(isDark),
        NotionViewModeBar(
          mode: _capturesViewMode,
          availableModes: const [
            NotionViewMode.list,
            NotionViewMode.table,
            NotionViewMode.kanban,
          ],
          onChanged: (m) => _updateState(() => _capturesViewMode = m),
          isDark: isDark,
          keyPrefix: 'inbox_view',
        ),

        // Lista de Entradas Reativa
        Expanded(
          child: StreamBuilder<List<InboxEntry>>(
            stream: inboxMgr.watchEntries(
              statusFilter: _capturesViewMode == NotionViewMode.kanban
                  ? null
                  : (_selectedFilter == 'all' ? null : _selectedFilter),
            ),
            builder: (context, snapshot) {
              if (snapshot.hasData) {
                _cachedCaptures = snapshot.data!;
              }
              if (snapshot.connectionState == ConnectionState.waiting &&
                  _cachedCaptures.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }

              final allEntries = snapshot.data ?? _cachedCaptures;
              final entries = _filterCapturesByAccount(allEntries);
              if (entries.isEmpty &&
                  _capturesViewMode != NotionViewMode.kanban) {
                return _buildEmptyState(isDark);
              }

              void openCaptureReader(InboxEntry entry) {
                final attList = _parseJsonList(entry.attachments);
                showKnowledgeItemReader(
                  context,
                  title: _resolveCategoryLabel(entry),
                  content: entry.content,
                  category: entry.suggestedCategory ?? 'Captura',
                  itemType: 'Captura Inbox',
                  subtitle: _formatDate(entry.capturedAt),
                  attachments: attList,
                  updatedAt: entry.updatedAt,
                  allowHighlights: true,
                  onContentUpdated: (updated) async {
                    await inboxMgr.updateEntry(entry.id, content: updated);
                  },
                  onDelete: () => inboxMgr.softDeleteEntry(entry.id),
                );
              }

              if (_capturesViewMode == NotionViewMode.table) {
                return NotionResponsiveTable(
                  isDark: isDark,
                  columns: const [
                    NotionTableColumnDef(label: 'Captura', width: 300),
                    NotionTableColumnDef(label: 'Origem', width: 120),
                    NotionTableColumnDef(label: 'Status', width: 130),
                    NotionTableColumnDef(label: 'Data', width: 120),
                  ],
                  rows: [
                    for (final entry in entries)
                      NotionTableRowItem(
                        onTap: () => openCaptureReader(entry),
                        cells: [
                          Text(
                            MarkdownPreviewText.cleanMarkdown(entry.content),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                          Text(
                            entry.sourceType,
                            style: const TextStyle(fontSize: 12),
                          ),
                          Text(
                            entry.status == 'converted'
                                ? 'Processada'
                                : (entry.status == 'in_review'
                                      ? 'Em Análise'
                                      : 'Pendente'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: entry.status == 'converted'
                                  ? const Color(0xFF10B981)
                                  : (entry.status == 'in_review'
                                        ? const Color(0xFFF59E0B)
                                        : AppTheme.primaryBlue),
                            ),
                          ),
                          Text(
                            '${entry.capturedAt.day.toString().padLeft(2, '0')}/${entry.capturedAt.month.toString().padLeft(2, '0')}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                  ],
                );
              }

              if (_capturesViewMode == NotionViewMode.kanban) {
                return NotionKanbanBoard<InboxEntry>(
                  isDark: isDark,
                  keyPrefix: 'inbox_kanban',
                  columns: const [
                    NotionKanbanColumnSpec(
                      statusKey: 'unprocessed',
                      label: 'Pendentes',
                      accentColor: AppTheme.primaryBlue,
                    ),
                    NotionKanbanColumnSpec(
                      statusKey: 'in_review',
                      label: 'Em Análise',
                      accentColor: Color(0xFFF59E0B),
                    ),
                    NotionKanbanColumnSpec(
                      statusKey: 'converted',
                      label: 'Processadas',
                      accentColor: Color(0xFF10B981),
                    ),
                  ],
                  itemsByColumn: {
                    'unprocessed': entries
                        .where(
                          (e) =>
                              e.status != 'in_review' &&
                              e.status != 'converted',
                        )
                        .toList(),
                    'in_review': entries
                        .where((e) => e.status == 'in_review')
                        .toList(),
                    'converted': entries
                        .where((e) => e.status == 'converted')
                        .toList(),
                  },
                  itemId: (e) => e.id,
                  onMoveToColumn: (e, targetCol) async {
                    await inboxMgr.updateEntry(e.id, status: targetCol);
                  },
                  cardBuilder: (ctx, entry, colKey, {required bool isFeedback}) {
                    final preview = MarkdownPreviewText.cleanMarkdown(
                      entry.content,
                    );
                    return Card(
                      elevation: isFeedback ? 8 : 0,
                      margin: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: isFeedback
                              ? AppTheme.primaryBlue
                              : (isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : const Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: isFeedback
                            ? null
                            : () => openCaptureReader(entry),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                preview.isEmpty ? '(Sem texto)' : preview,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Text(
                                    entry.sourceType,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.primaryBlue,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    '${entry.capturedAt.day.toString().padLeft(2, '0')}/${entry.capturedAt.month.toString().padLeft(2, '0')}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : AppTheme.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              }

              return LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 900;
                  InboxEntry? selectedEntry;
                  if (_selectedEntryId != null) {
                    for (final item in entries) {
                      if (item.id == _selectedEntryId) {
                        selectedEntry = item;
                        break;
                      }
                    }
                  }

                  final listWidget = ListView.separated(
                    key: const PageStorageKey<String>('inbox_captures_list'),
                    controller: _capturesScrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    itemCount: entries.length,
                    separatorBuilder: (ctx, i) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final entry = entries[i];
                      final card = _buildEntryCard(entry, isDark);
                      if (!isWide) return card;
                      final isSelected = _selectedEntryId == entry.id;
                      return Semantics(
                        selected: isSelected,
                        label:
                            'Captura rápida: ${MarkdownPreviewText.cleanMarkdown(entry.content)}',
                        child: GestureDetector(
                          onTap: () =>
                              _updateState(() => _selectedEntryId = entry.id),
                          child: Container(
                            decoration: isSelected
                                ? BoxDecoration(
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: AppTheme.primaryBlue,
                                      width: 2,
                                    ),
                                  )
                                : null,
                            child: card,
                          ),
                        ),
                      );
                    },
                  );

                  if (!isWide) return listWidget;

                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: 420, child: listWidget),
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: selectedEntry == null
                            ? Center(
                                child: Semantics(
                                  label: 'Selecione uma captura para visualizar detalhes',
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.inbox_outlined,
                                        size: 52,
                                        color: Colors.grey.shade400,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        'Selecione uma captura para visualizar detalhes',
                                        style: TextStyle(
                                          color: isDark
                                              ? const Color(0xFF94A3B8)
                                              : AppTheme.textMuted,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : SingleChildScrollView(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Semantics(
                                      header: true,
                                      child: Text(
                                        'Detalhe da Captura (${selectedEntry.status})',
                                        style: const TextStyle(
                                          fontSize: 19,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Origem: ${selectedEntry.sourceType}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textMuted,
                                      ),
                                    ),
                                    const Divider(height: 24),
                                    _buildCaptureDetailContent(
                                      selectedEntry,
                                      isDark,
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCaptureDetailContent(InboxEntry entry, bool isDark) {
    Map<String, dynamic>? emailMetadata;
    List<Map<String, dynamic>> attachments = [];
    if (entry.metadata.isNotEmpty) {
      try {
        final decoded = jsonDecode(entry.metadata);
        if (decoded is Map<String, dynamic> && decoded['email'] is Map) {
          emailMetadata = Map<String, dynamic>.from(decoded['email'] as Map);
        }
      } catch (_) {}
    }

    if (entry.attachments.isNotEmpty) {
      try {
        final decoded = jsonDecode(entry.attachments);
        if (decoded is List) {
          attachments = decoded
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      } catch (_) {}
    }

    final isEmailSource = entry.sourceType == 'email' || emailMetadata != null;
    final lowerContent = entry.content.toLowerCase();
    final hasHtmlTags =
        lowerContent.contains('<html') ||
        lowerContent.contains('<div') ||
        lowerContent.contains('<p') ||
        lowerContent.contains('<table') ||
        lowerContent.contains('<span') ||
        lowerContent.contains('<br');

    if (isEmailSource || hasHtmlTags) {
      final htmlBody =
          emailMetadata?['bodyHtml'] as String? ??
          (hasHtmlTags ? entry.content : null);
      final textBody = emailMetadata?['bodyText'] as String? ?? entry.content;

      return _ProfessionalEmailBodyView(
        text: textBody,
        html: htmlBody,
        isDark: isDark,
        attachments: attachments,
      );
    }

    return MarkdownPreviewText(
      text: entry.content,
      selectable: true,
      allowHighlights: true,
      maxLines: 120,
      onContentUpdated: (updated) async {
        await ref
            .read(inboxManagerProvider)
            .updateEntry(entry.id, content: updated);
      },
      style: TextStyle(
        fontSize: 15,
        height: 1.55,
        color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF1E293B),
      ),
    );
  }

  Widget _buildFilterChip(String key, String label, IconData icon) {
    final isSelected = _selectedFilter == key;
    return ChoiceChip(
      avatar: Icon(
        icon,
        size: 14,
        color: isSelected ? Colors.white : AppTheme.primaryBlue,
      ),
      label: Text(label),
      selected: isSelected,
      onSelected: (val) {
        if (val) _updateState(() => _selectedFilter = key);
      },
      selectedColor: AppTheme.primaryBlue,
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : null,
        fontSize: 13,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
      ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 64,
              color: isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1),
            ),
            const SizedBox(height: 16),
            Text(
              _selectedFilter == 'unprocessed'
                  ? 'Nenhum item pendente no Inbox!'
                  : 'Nenhum registro encontrado neste filtro.',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: isDark
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF64748B),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Use a Captura Rápida a qualquer momento para guardar ideias sem interromper o que estiver fazendo.',
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? const Color(0xFF64748B)
                    : const Color(0xFF94A3B8),
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
