import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../database/app_database.dart';
import '../../../sync/supabase_sync_service.dart';
import '../../../sync/sync_engine.dart';
import '../../providers.dart';
import '../searchable_select.dart';

/// Modal avançado para gestão da fila de sincronização (pendentes, falhas e conflitos).
class SyncQueueManagementSheet extends ConsumerStatefulWidget {
  const SyncQueueManagementSheet({super.key});

  @override
  ConsumerState<SyncQueueManagementSheet> createState() =>
      _SyncQueueManagementSheetState();
}

class _SyncQueueManagementSheetState
    extends ConsumerState<SyncQueueManagementSheet> {
  List<SyncQueueEntry> _items = const [];
  String _filter = 'all';
  bool _loading = true;
  bool _busy = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _loadQueue();
  }

  static String _formatSyncFeedback(SyncProcessResult res) {
    if (res.errors.isEmpty) return res.message;
    final firstErr = res.errors.first.trim();
    if (firstErr.isEmpty || res.message.contains(firstErr)) return res.message;
    return '${res.message}\nDetalhe: $firstErr';
  }

  static String _friendlyEntityLabel(String entityType) {
    return switch (entityType) {
      'inbox_entries' => 'Inbox / E-mail',
      'email_accounts' => 'Conta de E-mail',
      'knowledge_notes' => 'Nota',
      'knowledge_areas' => 'Área (Conhecimento)',
      'knowledge_questions' => 'Pergunta / Dúvida',
      'knowledge_documents' => 'Documento',
      'knowledge_resources' => 'Recurso',
      'knowledge_links' => 'Backlink',
      'projects' => 'Projeto',
      'tasks' => 'Tarefa',
      'people' => 'Pessoa',
      'bible_studies' => 'Estudo Bíblico',
      'visits' => 'Visita / Revisita',
      'appointments' => 'Agenda / Compromisso',
      _ => entityType,
    };
  }

  Future<void> _loadQueue({bool silent = false}) async {
    if (!mounted) return;
    if (!silent) {
      setState(() => _loading = true);
    }
    try {
      final list = await ref
          .read(repositoryProvider)
          .getUnresolvedSyncOperations();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (e, st) {
      AppLogger.error('Erro ao carregar fila de sincronização', e, st);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statusMessage = 'Erro ao carregar fila: $e';
      });
    }
  }

  bool get _canRunSync =>
      SupabaseSyncService.isInitialized ||
      ref.read(supabaseSyncServiceProvider).clientOverride != null;

  Future<void> _retryOne(SyncQueueEntry op) async {
    setState(() => _busy = true);
    try {
      final repo = ref.read(repositoryProvider);
      await repo.retrySyncOperation(op.id);
      if (_canRunSync) {
        final res = await ref.read(supabaseSyncServiceProvider).sync();
        _statusMessage = _formatSyncFeedback(res);
      } else {
        _statusMessage = 'Operação marcada como pendente para reenvio.';
      }
      await _loadQueue();
    } catch (e, st) {
      AppLogger.error('Erro ao reprocessar operação ${op.id}', e, st);
      if (mounted) {
        setState(() => _statusMessage = 'Falha ao reprocessar: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unblockAndResyncAll({bool includeLocalBackfill = true}) async {
    setState(() => _busy = true);
    try {
      if (!_canRunSync) {
        _statusMessage = 'Supabase não inicializado nesta sessão; mantendo alterações locais seguras.';
        await _loadQueue();
        return;
      }
      final result = await ref
          .read(supabaseSyncServiceProvider)
          .unblockAndResyncPendingQueue(
            includeLocalBackfill: includeLocalBackfill,
          );
      _statusMessage = _formatSyncFeedback(result.syncResult);
      await _loadQueue();
    } catch (e, st) {
      AppLogger.error('Erro ao desbloquear e reenviar fila', e, st);
      if (mounted) {
        setState(() => _statusMessage = 'Falha ao desbloquear fila: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retryAllFailed() async {
    setState(() => _busy = true);
    try {
      final repo = ref.read(repositoryProvider);
      final count = await repo.retryAllFailedOperations();
      if (_canRunSync) {
        final res = await ref.read(supabaseSyncServiceProvider).sync();
        _statusMessage = '$count reativada(s). ${_formatSyncFeedback(res)}';
      } else {
        _statusMessage = '$count operação(ões) marcada(s) como pendente(s).';
      }
      await _loadQueue();
    } catch (e, st) {
      AppLogger.error('Erro ao reprocessar falhas em lote', e, st);
      if (mounted) {
        setState(() => _statusMessage = 'Falha ao reprocessar: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resolveKeepLocal(SyncQueueEntry op) async {
    setState(() => _busy = true);
    try {
      await ref.read(repositoryProvider).resolveSyncConflictKeepLocal(op.id);
      if (_canRunSync) {
        final res = await ref.read(supabaseSyncServiceProvider).sync();
        _statusMessage = 'Versão local mantida. ${_formatSyncFeedback(res)}';
      } else {
        _statusMessage = 'Versão local selecionada e enfileirada para envio.';
      }
      await _loadQueue();
    } catch (e, st) {
      AppLogger.error(
        'Erro ao resolver conflito mantendo local ${op.id}',
        e,
        st,
      );
      if (mounted) {
        setState(() => _statusMessage = 'Erro ao resolver conflito: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resolveAcceptRemote(SyncQueueEntry op) async {
    setState(() => _busy = true);
    try {
      final ok = await ref
          .read(supabaseSyncServiceProvider)
          .resolveConflictAcceptRemote(op.id);
      _statusMessage = ok
          ? 'Versão remota aplicada localmente com sucesso.'
          : 'Não foi possível obter os dados remotos deste registro.';
      await _loadQueue();
    } catch (e, st) {
      AppLogger.error('Erro ao aceitar versão remota ${op.id}', e, st);
      if (mounted) {
        setState(() => _statusMessage = 'Erro ao aplicar versão remota: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _autoReconcileConflicts() async {
    setState(() => _busy = true);
    try {
      final service = ref.read(supabaseSyncServiceProvider);
      final healed = await service.reconcileResolvableConflicts();
      if (_canRunSync) {
        final res = await service.sync();
        _statusMessage =
            '$healed conflito(s) mesclado(s)/resolvido(s) automaticamente. ${_formatSyncFeedback(res)}';
      } else {
        _statusMessage =
            '$healed conflito(s) reconciliado(s) localmente com segurança.';
      }
      await _loadQueue();
    } catch (e, st) {
      AppLogger.error('Erro ao auto-reconciliar conflitos', e, st);
      if (mounted) {
        setState(() => _statusMessage = 'Erro ao auto-resolver conflitos: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _batchResolveConflicts({required bool keepLocal}) async {
    final conflictCount = _items.where((i) => i.status == 'conflict').length;
    if (conflictCount == 0) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          keepLocal
              ? 'Manter Versão Local em Todos ($conflictCount)?'
              : 'Usar Versão da Nuvem em Todos ($conflictCount)?',
        ),
        content: Text(
          keepLocal
              ? 'Todos os $conflictCount conflitos serão marcados com a versão deste aparelho e reenviados ao Supabase.'
              : 'Todos os $conflictCount conflitos adotarão a versão mais recente da nuvem com segurança.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final service = ref.read(supabaseSyncServiceProvider);
      if (keepLocal) {
        final count = await service.resolveAllConflictsKeepLocal();
        if (_canRunSync) {
          final res = await service.sync();
          _statusMessage =
              '$count conflito(s) marcado(s) para manter local. ${_formatSyncFeedback(res)}';
        } else {
          _statusMessage =
              '$count conflito(s) preparado(s) com versão local para envio.';
        }
      } else {
        final res = await service.resolveAllConflictsAcceptRemote();
        _statusMessage =
            '${res.resolved} conflito(s) resolvido(s) com a nuvem'
            '${res.failed > 0 ? ' (${res.failed} falha(s))' : ''}.';
      }
      await _loadQueue();
    } catch (e, st) {
      AppLogger.error('Erro na resolução em lote de conflitos', e, st);
      if (mounted) {
        setState(() => _statusMessage = 'Erro na resolução em lote: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Map<String, String>> _extractConflictFields(SyncQueueEntry op) {
    final diffs = <Map<String, String>>[];
    try {
      final raw = jsonDecode(op.payload);
      if (raw is! Map<String, dynamic>) return diffs;
      final explicit = raw['_conflicts'];
      if (explicit is List) {
        for (final item in explicit) {
          if (item is Map) {
            diffs.add({
              'field': '${item['fieldName'] ?? item['field'] ?? 'campo'}',
              'local': '${item['local'] ?? item['localValue'] ?? ''}',
              'remote': '${item['remote'] ?? item['remoteValue'] ?? ''}',
            });
          }
        }
      }
      if (diffs.isEmpty && raw['_remote'] is Map) {
        final remote = Map<String, dynamic>.from(raw['_remote'] as Map);
        const ignored = {
          '_remote',
          '_conflicts',
          '_base',
          'id',
          'user_id',
          'userId',
        };
        for (final key in remote.keys) {
          if (ignored.contains(key)) continue;
          final rVal = remote[key]?.toString() ?? '';
          final lVal = (raw[key] ?? '')?.toString() ?? '';
          if (lVal != rVal) {
            diffs.add({'field': key, 'local': lVal, 'remote': rVal});
          }
        }
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao extrair diff de conflito de ${op.id}', e, st);
    }
    return diffs;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<SyncStatus>>(syncStatusStreamProvider, (prev, next) {
      final wasSyncing = prev?.value == SyncStatus.syncing;
      final cur = next.value;
      if (wasSyncing && cur != null && cur != SyncStatus.syncing && !_busy) {
        _loadQueue(silent: true);
      }
    });

    final pendingCount = _items
        .where((i) => i.status == 'pending' || i.status == 'in_progress')
        .length;
    final failedCount = _items.where((i) => i.status == 'failed').length;
    final conflictCount = _items.where((i) => i.status == 'conflict').length;
    final filtered = _items.where((i) {
      if (_filter == 'all') return true;
      if (_filter == 'pending') {
        return i.status == 'pending' || i.status == 'in_progress';
      }
      return i.status == _filter;
    }).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade400,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: const Text(
                        'Fila de Sincronização (Sync Queue)',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: 'Atualizar fila de sincronização',
                    child: IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Atualizar',
                      onPressed: _busy ? null : _loadQueue,
                    ),
                  ),
                ],
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 4),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _statusMessage!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text('Todos (${_items.length})'),
                    selected: _filter == 'all',
                    onSelected: (_) => setState(() => _filter = 'all'),
                  ),
                  ChoiceChip(
                    label: Text('Pendentes ($pendingCount)'),
                    selected: _filter == 'pending',
                    onSelected: (_) => setState(() => _filter = 'pending'),
                  ),
                  ChoiceChip(
                    label: Text('Falhas ($failedCount)'),
                    selected: _filter == 'failed',
                    onSelected: (_) => setState(() => _filter = 'failed'),
                  ),
                  ChoiceChip(
                    label: Text('Conflitos ($conflictCount)'),
                    selected: _filter == 'conflict',
                    onSelected: (_) => setState(() => _filter = 'conflict'),
                  ),
                ],
              ),
              if (failedCount > 0 || conflictCount > 0 || _canRunSync) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (conflictCount > 0) ...[
                      FilledButton.tonalIcon(
                        key: const Key('btn_auto_resolve_conflicts'),
                        onPressed: _busy ? null : _autoReconcileConflicts,
                        icon: const Icon(Icons.auto_fix_high, size: 16),
                        label: Text('Auto-Resolver ($conflictCount)'),
                      ),
                      SearchablePopupMenuButton<String>(
                        key: const Key('btn_batch_conflict_actions'),
                        enabled: !_busy,
                        tooltip: 'Resolver conflitos em lote',
                        onSelected: (action) {
                          if (action == 'keep_local') {
                            _batchResolveConflicts(keepLocal: true);
                          } else if (action == 'accept_remote') {
                            _batchResolveConflicts(keepLocal: false);
                          }
                        },
                        itemBuilder: (ctx) => const [
                          PopupMenuItem<String>(
                            value: 'keep_local',
                            child: Text('Manter Locais para Todos'),
                          ),
                          PopupMenuItem<String>(
                            value: 'accept_remote',
                            child: Text('Usar Nuvem para Todos'),
                          ),
                        ],
                        child: Chip(
                          avatar: const Icon(Icons.layers_outlined, size: 16),
                          label: const Text('Em Lote'),
                        ),
                      ),
                    ],
                    if (failedCount > 0)
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.alertAmber,
                          foregroundColor: Colors.black87,
                        ),
                        onPressed: _busy ? null : _retryAllFailed,
                        icon: const Icon(Icons.replay, size: 16),
                        label: Text('Reprocessar $failedCount Falha(s)'),
                      ),
                    if (_canRunSync) ...[
                      if (_items.isNotEmpty)
                        OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () async {
                                  setState(() => _busy = true);
                                  try {
                                    final res = await ref
                                        .read(supabaseSyncServiceProvider)
                                        .sync();
                                    _statusMessage = _formatSyncFeedback(res);
                                    await _loadQueue();
                                  } finally {
                                    if (mounted) setState(() => _busy = false);
                                  }
                                },
                          icon: const Icon(Icons.sync, size: 16),
                          label: const Text('Sincronizar Agora'),
                        ),
                      FilledButton.icon(
                        onPressed: _busy ? null : _unblockAndResyncAll,
                        icon: const Icon(Icons.bolt_rounded, size: 16),
                        label: Text(
                          pendingCount > 0
                              ? 'Desbloquear & Reenviar'
                              : 'Sincronizar Base Completa',
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              const Divider(height: 16),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'Nenhum item pendente, com falha ou conflito neste filtro.',
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final op = filtered[index];
                          final isConflict = op.status == 'conflict';
                          final isFailed = op.status == 'failed';
                          final badgeColor = isConflict
                              ? AppTheme.alertAmber
                              : isFailed
                              ? AppTheme.alertRed
                              : AppTheme.primaryBlue;
                          final badgeLabel = isConflict
                              ? 'CONFLITO'
                              : isFailed
                              ? 'FALHA'
                              : 'PENDENTE';
                          final diffs = isConflict
                              ? _extractConflictFields(op)
                              : const <Map<String, String>>[];

                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: badgeColor.withValues(
                                            alpha: 0.16,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: Text(
                                          badgeLabel,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: isConflict
                                                ? Colors.orange.shade900
                                                : badgeColor,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '${_friendlyEntityLabel(op.entityType)} (${op.entityType}) • ${op.operation}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        'Tentativas: ${op.attempts}',
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'ID: ${op.entityId}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey,
                                    ),
                                  ),
                                  if (op.lastError != null &&
                                      op.lastError!.trim().isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      op.lastError!,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isConflict
                                            ? Colors.orange.shade900
                                            : AppTheme.alertRed,
                                      ),
                                    ),
                                  ],
                                  if (diffs.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.amber.withValues(
                                          alpha: 0.1,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'Campos divergentes:',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          for (final d in diffs.take(6))
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                bottom: 2,
                                              ),
                                              child: Text(
                                                '• ${d['field']}: Local="${d['local']}" vs Remoto="${d['remote']}"',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      if (isConflict) ...[
                                        ElevatedButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () => _resolveKeepLocal(op),
                                          icon: const Icon(
                                            Icons.upload,
                                            size: 16,
                                          ),
                                          label: const Text('Manter Local'),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () => _resolveAcceptRemote(op),
                                          icon: const Icon(
                                            Icons.download,
                                            size: 16,
                                          ),
                                          label: const Text('Aceitar Remoto'),
                                        ),
                                      ] else
                                        OutlinedButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () => _retryOne(op),
                                          icon: const Icon(
                                            Icons.refresh,
                                            size: 16,
                                          ),
                                          label: Text(
                                            isFailed
                                                ? 'Reprocessar'
                                                : 'Tentar Enviar Agora',
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
