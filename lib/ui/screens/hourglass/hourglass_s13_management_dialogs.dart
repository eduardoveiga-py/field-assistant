import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_s13_tools.dart';
import '../../../hourglass/hourglass_territory_kml_exporter.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';

/// Paleta visual de cores distintas para alterar a cor de qualquer polígono.
Future<void> showTerritoryColorPickerDialog(
  BuildContext context,
  WidgetRef ref, {
  required HourglassTerritory territory,
}) async {
  final currentHex = territory.resolvedPolygonColorHex().toUpperCase();
  final picked = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Cor do polígono · ${territory.number}'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Escolha uma cor exclusiva para destacar este território no Mapa Geral:',
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final hex in HourglassTerritory.distinctColorPalette)
                  () {
                    final color = Color(
                      int.parse('FF${hex.replaceAll('#', '')}', radix: 16),
                    );
                    final isSelected = currentHex == hex.toUpperCase();
                    return InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: () => Navigator.pop(ctx, hex),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected ? Colors.white : Colors.black12,
                            width: isSelected ? 3 : 1,
                          ),
                          boxShadow: isSelected
                              ? [
                                  BoxShadow(
                                    color: color.withValues(alpha: 0.65),
                                    blurRadius: 8,
                                  ),
                                ]
                              : null,
                        ),
                        child: isSelected
                            ? const Icon(
                                Icons.check,
                                color: Colors.white,
                                size: 20,
                              )
                            : null,
                      ),
                    );
                  }(),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, '__auto__'),
          child: const Text('Cor automática única'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );
  if (picked == null) return;
  final repo = ref.read(hourglassRepositoryProvider);
  final updated = picked == '__auto__'
      ? territory.copyWith(clearPolygonColor: true)
      : territory.copyWith(polygonColorHex: picked);
  await repo.upsertTerritory(updated);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          picked == '__auto__'
              ? 'Cor automática restaurada para ${territory.number}.'
              : 'Cor do polígono ${territory.number} atualizada!',
        ),
      ),
    );
  }
}

/// Editor completo dos metadados de um território (nome/número, localidade, etiquetas,
/// pontos de encontro, notas, comercial, desativado e cor) sem sair do Mapa Geral.
Future<HourglassTerritory?> showTerritoryDetailsEditorDialog(
  BuildContext context,
  WidgetRef ref, {
  required HourglassTerritory territory,
}) async {
  final numCtrl = TextEditingController(text: territory.number);
  final locCtrl = TextEditingController(text: territory.locality);
  final tagsCtrl = TextEditingController(text: territory.tags.join(', '));
  final notesCtrl = TextEditingController(text: territory.notes);
  final meetPtCtrl = TextEditingController(text: territory.meetingPointPt);
  final meetTicCtrl = TextEditingController(text: territory.meetingPointTicuna);
  final urlCtrl = TextEditingController(text: territory.url);
  var isBusiness = territory.business;
  var isDisabled = territory.disabled;
  var colorHex = territory.resolvedPolygonColorHex();

  final saved = await showDialog<HourglassTerritory>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text('Editar Território · ${territory.number}'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: numCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome / Número do território *',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: locCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Localidade / Bairro',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: tagsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Etiquetas (separadas por vírgula)',
                    hintText: 'Ex: Cidade, Norte, Fácil',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Cor do polígono no Mapa Geral:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final hex in HourglassTerritory.distinctColorPalette)
                      () {
                        final c = Color(
                          int.parse('FF${hex.replaceAll('#', '')}', radix: 16),
                        );
                        final selected =
                            colorHex.toUpperCase() == hex.toUpperCase();
                        return GestureDetector(
                          onTap: () => setD(() => colorHex = hex),
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected ? Colors.white : Colors.black26,
                                width: selected ? 2.5 : 1,
                              ),
                            ),
                            child: selected
                                ? const Icon(
                                    Icons.check,
                                    size: 14,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        );
                      }(),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: meetPtCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Ponto de encontro (PT)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: meetTicCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Ponto de encontro (Ticuna)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('field_territory_map_url'),
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Link online do mapa (Google Maps / My Maps)',
                    hintText: 'Deixe vazio para link GPS automático no PDF',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.my_location_rounded, size: 15),
                      label: const Text(
                        'Gerar link GPS',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () {
                        final ws =
                            ref.read(hourglassWorkspaceStreamProvider).value ??
                            const HourglassWorkspace();
                        final addrs = ws.territoryAddresses
                            .where((a) => a.territoryId == territory.id)
                            .toList();
                        final autoUrl =
                            HourglassTerritoryKmlExporter.buildAutoGoogleMapsUrl(
                              territory: territory,
                              addresses: addrs,
                            );
                        if (autoUrl.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Desenhe um polígono ou adicione GPS antes de gerar o link.',
                              ),
                            ),
                          );
                          return;
                        }
                        urlCtrl.text = autoUrl;
                      },
                    ),
                    TextButton.icon(
                      key: const Key('btn_export_territory_kml'),
                      icon: const Icon(Icons.download_rounded, size: 15),
                      label: const Text(
                        'Exportar KML (Google My Maps)',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () async {
                        final ws =
                            ref.read(hourglassWorkspaceStreamProvider).value ??
                            const HourglassWorkspace();
                        final addrs = ws.territoryAddresses
                            .where((a) => a.territoryId == territory.id)
                            .toList();
                        final bytes =
                            HourglassTerritoryKmlExporter.buildKmlBytes(
                              territory: territory,
                              addresses: addrs,
                            );
                        final safe = territory.number.trim().replaceAll(
                          RegExp(r'[^A-Za-z0-9_-]'),
                          '_',
                        );
                        await BinaryFileSaver.saveBytes(
                          fileName: 'territorio_$safe.kml',
                          bytes: bytes,
                          mimeType: 'application/vnd.google-earth.kml+xml',
                          dialogTitle: 'Exportar KML para Google My Maps',
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'KML "territorio_$safe.kml" exportado! Importe no Google My Maps para atualizar a camada.',
                              ),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Observações do cartão',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Território Comercial'),
                  value: isBusiness,
                  onChanged: (v) => setD(() => isBusiness = v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Desativado / Arquivado'),
                  value: isDisabled,
                  onChanged: (v) => setD(() => isDisabled = v),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.save_rounded, size: 17),
            label: const Text('Salvar alterações'),
            onPressed: () async {
              final cleanNum = numCtrl.text.trim();
              if (cleanNum.isEmpty) return;
              final tagNames = tagsCtrl.text
                  .split(',')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList();
              final updated = territory.copyWith(
                number: cleanNum,
                locality: locCtrl.text.trim(),
                tags: tagNames,
                notes: notesCtrl.text.trim(),
                meetingPointPt: meetPtCtrl.text.trim(),
                meetingPointTicuna: meetTicCtrl.text.trim(),
                url: urlCtrl.text.trim(),
                business: isBusiness,
                disabled: isDisabled,
                polygonColorHex: colorHex,
              );
              final repo = ref.read(hourglassRepositoryProvider);
              final res = await repo.upsertTerritory(updated);
              if (ctx.mounted) Navigator.pop(ctx, res);
            },
          ),
        ],
      ),
    ),
  );
  numCtrl.dispose();
  locCtrl.dispose();
  tagsCtrl.dispose();
  notesCtrl.dispose();
  meetPtCtrl.dispose();
  meetTicCtrl.dispose();
  urlCtrl.dispose();
  return saved;
}

/// Diálogo para clonar um território escolhendo exatamente o que copiar.
Future<HourglassTerritory?> showCloneTerritoryDialog(
  BuildContext context,
  WidgetRef ref, {
  required HourglassTerritory source,
}) async {
  final numCtrl = TextEditingController(text: '${source.number}-COPIA');
  var clonePolygon = source.extractPolygons().isNotEmpty;
  var cloneAnnotations = source.extractAnnotations().isNotEmpty;
  var cloneAddresses = true;
  var cloneTags = source.tags.isNotEmpty;
  var cloneRecords = false;

  final created = await showDialog<HourglassTerritory>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text('Clonar Território · ${source.number}'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: numCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome / Número do novo cartão',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Copiar polígono (limites)'),
                  value: clonePolygon,
                  onChanged: (v) => setD(() => clonePolygon = v ?? false),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Copiar pontos de referência'),
                  value: cloneAnnotations,
                  onChanged: (v) => setD(() => cloneAnnotations = v ?? false),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Copiar endereços (sem status trabalhado)'),
                  value: cloneAddresses,
                  onChanged: (v) => setD(() => cloneAddresses = v ?? false),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Copiar etiquetas'),
                  value: cloneTags,
                  onChanged: (v) => setD(() => cloneTags = v ?? false),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Copiar histórico S-13'),
                  value: cloneRecords,
                  onChanged: (v) => setD(() => cloneRecords = v ?? false),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.copy_all_rounded, size: 17),
            label: const Text('Clonar'),
            onPressed: () async {
              final res = await ref
                  .read(hourglassRepositoryProvider)
                  .cloneTerritory(
                    sourceTerritoryId: source.id,
                    newNumber: numCtrl.text.trim(),
                    clonePolygon: clonePolygon,
                    cloneAnnotations: cloneAnnotations,
                    cloneAddresses: cloneAddresses,
                    cloneTags: cloneTags,
                    cloneRecords: cloneRecords,
                  );
              if (ctx.mounted) Navigator.pop(ctx, res);
            },
          ),
        ],
      ),
    ),
  );
  numCtrl.dispose();
  if (created != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Território "${created.number}" clonado com cor exclusiva!',
        ),
      ),
    );
  }
  return created;
}

/// Folha para copiar todas as datas S-13 (JSON completo, Planilha TSV ou Resumo de territórios).
Future<void> showS13CopySheet(
  BuildContext context, {
  required HourglassWorkspace ws,
  Set<int>? filteredTerritoryIds,
  int? serviceYear,
  HourglassTerritory? singleTerritory,
}) async {
  final effectiveIds = singleTerritory != null
      ? {singleTerritory.id}
      : filteredTerritoryIds;
  final titleLabel = singleTerritory != null
      ? 'Copiar Entradas e Saídas · ${singleTerritory.number}'
      : 'Copiar Dados do S-13 & Territórios';
  await showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              titleLabel,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: const Text(
              'Inclui datas (DD/MM/AAAA), responsáveis, nomes e etiquetas.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.data_object_rounded),
            title: Text(
              singleTerritory != null
                  ? 'Copiar Histórico JSON (${singleTerritory.number})'
                  : 'Copiar S-13 Completo (JSON)',
            ),
            subtitle: const Text(
              'Ideal para backup ou colar novamente no app sem perder nada',
            ),
            onTap: () async {
              final txt = HourglassS13Tools.exportS13ToJson(
                ws,
                territoryIds: effectiveIds,
                serviceYear: singleTerritory != null ? null : serviceYear,
              );
              await Clipboard.setData(ClipboardData(text: txt));
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      singleTerritory != null
                          ? 'Histórico de ${singleTerritory.number} copiado em JSON!'
                          : 'S-13 completo copiado em JSON!',
                    ),
                  ),
                );
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.table_chart_outlined),
            title: Text(
              singleTerritory != null
                  ? 'Copiar Planilha (${singleTerritory.number} · Excel / Sheets)'
                  : 'Copiar Planilha S-13 (Excel / Google Sheets)',
            ),
            subtitle: const Text(
              'Colunas separadas por Tab: Território, Local, Etiquetas, Publicador, Retirada, Finalização',
            ),
            onTap: () async {
              final txt = HourglassS13Tools.exportS13ToTsv(
                ws,
                territoryIds: effectiveIds,
                serviceYear: singleTerritory != null ? null : serviceYear,
              );
              await Clipboard.setData(ClipboardData(text: txt));
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Planilha S-13 copiada (cole no Excel/Sheets ou de volta no app)!',
                    ),
                  ),
                );
              }
            },
          ),
          if (singleTerritory == null)
            ListTile(
              leading: const Icon(Icons.summarize_outlined),
              title: const Text('Copiar Resumo Geral de Territórios'),
              subtitle: const Text(
                'Inclui cor, status, dirigente atual, últimas datas, ciclos, endereços e polígono',
              ),
              onTap: () async {
                final txt = HourglassS13Tools.exportTerritoriesSummaryTsv(ws);
                await Clipboard.setData(ClipboardData(text: txt));
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Resumo geral dos territórios copiado!'),
                    ),
                  );
                }
              },
            ),
        ],
      ),
    ),
  );
}

/// Diálogo inteligente para colar novas marcações S-13 com prévia e validação antes de aplicar.
Future<void> showS13PasteDialog(
  BuildContext context,
  WidgetRef ref, {
  required HourglassWorkspace ws,
  HourglassTerritory? singleTerritory,
}) async {
  final textCtrl = TextEditingController();
  var replaceExisting = false;
  S13PastePreview? preview;

  void runParse() {
    preview = singleTerritory != null
        ? HourglassS13Tools.parseS13PasteTextForCard(
            ws,
            singleTerritory,
            textCtrl.text,
          )
        : HourglassS13Tools.parseS13PasteText(ws, textCtrl.text);
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text(
          singleTerritory != null
              ? 'Colar Entradas e Saídas · ${singleTerritory.number}'
              : 'Colar Marcações S-13',
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  singleTerritory != null
                      ? 'Cole JSON, Excel/Sheets (Tab) ou texto simples para ${singleTerritory.number}:\n'
                            'João Silva | 01/12/2026 | 20/12/2026 | Campanha\n'
                            'ou apenas: 01/12/2026 | 20/12/2026'
                      : 'Cole JSON do próprio app, linhas do Excel/Google Sheets (Tab) ou texto simples:\n'
                            'T-01 | João Silva | 01/12/2026 | 20/12/2026 | Campanha',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.content_paste_rounded, size: 16),
                      label: const Text('Colar da área de transferência'),
                      onPressed: () async {
                        final data = await Clipboard.getData('text/plain');
                        if (data?.text != null && data!.text!.isNotEmpty) {
                          setD(() {
                            textCtrl.text = data.text!;
                            runParse();
                          });
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => setD(runParse),
                      child: const Text('Analisar'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: textCtrl,
                  maxLines: 7,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                  decoration: const InputDecoration(
                    hintText: 'Cole aqui...',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setD(runParse),
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    singleTerritory != null
                        ? 'Substituir todo o histórico de ${singleTerritory.number}'
                        : 'Substituir todo o histórico S-13 atual',
                  ),
                  subtitle: const Text(
                    'Desativado = adiciona às marcações existentes. Backup automático é salvo antes!',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: replaceExisting,
                  onChanged: (v) => setD(() => replaceExisting = v),
                ),
                if (preview != null) ...[
                  const Divider(),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.check_circle, size: 16),
                        label: Text(
                          '${preview!.matchedEntries.length} reconhecido(s) (${preview!.detectedFormat.toUpperCase()})',
                        ),
                      ),
                      if (preview!.unmatchedTerritories.isNotEmpty)
                        Chip(
                          backgroundColor: Colors.amber.withValues(alpha: 0.2),
                          label: Text(
                            'Não encontrados: ${preview!.unmatchedTerritories.join(', ')}',
                          ),
                        ),
                      if (preview!.newPublisherNames.isNotEmpty)
                        Chip(
                          backgroundColor: Colors.blue.withValues(alpha: 0.16),
                          label: Text(
                            'Dirigentes sem vínculo: ${preview!.newPublisherNames.length}',
                          ),
                        ),
                    ],
                  ),
                  if (preview!.warnings.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        preview!.warnings.take(4).join('\n'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.orangeAccent,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
            label: Text(
              replaceExisting ? 'Substituir S-13' : 'Importar marcações',
            ),
            onPressed: (preview == null || preview!.matchedEntries.isEmpty)
                ? null
                : () async {
                    final records = [
                      for (final e in preview!.matchedEntries)
                        HourglassTerritoryRecord(
                          id: 0,
                          territoryId: e.territoryId,
                          userId: e.publisherId ?? 0,
                          start: e.startIso,
                          end: e.endIso,
                          tags: e.tags,
                        ),
                    ];
                    if (singleTerritory != null) {
                      await ref
                          .read(hourglassRepositoryProvider)
                          .applyImportedRecordsForCard(
                            territoryId: singleTerritory.id,
                            records: records,
                            replaceExisting: replaceExisting,
                          );
                    } else {
                      await ref
                          .read(hourglassRepositoryProvider)
                          .applyImportedTerritoryRecords(
                            records: records,
                            replaceExisting: replaceExisting,
                          );
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '${records.length} marcação(ões) S-13 aplicada(s)! (Backup anterior salvo para Desfazer)',
                          ),
                        ),
                      );
                    }
                  },
          ),
        ],
      ),
    ),
  );
  textCtrl.dispose();
}

/// Apagar tudo (S-13 global ou de um cartão específico) com confirmação e undo.
Future<void> showS13ClearConfirmDialog(
  BuildContext context,
  WidgetRef ref, {
  required HourglassWorkspace ws,
  HourglassTerritory? singleTerritory,
}) async {
  final count = singleTerritory != null
      ? ws.territoryRecords
            .where((r) => r.territoryId == singleTerritory.id)
            .length
      : ws.territoryRecords.length;
  if (count == 0) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          singleTerritory != null
              ? 'Não há registros S-13 em ${singleTerritory.number} para apagar.'
              : 'Não há registros S-13 para apagar.',
        ),
      ),
    );
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        singleTerritory != null
            ? 'Apagar histórico S-13 de ${singleTerritory.number}?'
            : 'Apagar TODO o histórico S-13?',
      ),
      content: Text(
        singleTerritory != null
            ? 'Isso removerá as $count marcações de retirada e finalização de ${singleTerritory.number} (o cartão, polígonos e endereços NÃO serão apagados).\n\n'
                  'Um backup automático será salvo para você poder restaurar com 1 toque se mudar de ideia.'
            : 'Isso removerá todas as $count marcações de retirada e finalização (os cartões, polígonos e endereços NÃO serão apagados).\n\n'
                  'Um backup automático será salvo para você poder restaurar com 1 toque se mudar de ideia.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Apagar $count registros'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final repo = ref.read(hourglassRepositoryProvider);
  final removed = singleTerritory != null
      ? await repo.clearTerritoryRecordsForCard(singleTerritory.id)
      : await repo.clearAllTerritoryRecords();
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          singleTerritory != null
              ? '$removed registros de ${singleTerritory.number} apagados. Backup salvo para restaurar.'
              : '$removed registros S-13 apagados. Backup salvo para restaurar.',
        ),
        action: SnackBarAction(
          label: 'DESFAZER',
          onPressed: () async {
            await ref.read(hourglassRepositoryProvider).restoreLastS13Backup();
          },
        ),
        duration: const Duration(seconds: 7),
      ),
    );
  }
}

/// Central de Gestão Avançada de Territórios:
/// Auditoria de cobertura/anomalias + Ações em lote (etiquetas, cores distintas,
/// mesclar, devolução em lote, excluir) + Restauração S-13.
Future<void> showTerritoryManagementCenterSheet(
  BuildContext context,
  WidgetRef ref, {
  required HourglassWorkspace ws,
  ValueChanged<int>? onJumpToTerritory,
}) async {
  final selectedIds = <int>{};
  var activeTab = 'audit'; // 'audit' | 'bulk'
  final audit = HourglassS13Tools.buildTerritoryAudit(ws);
  final hasUndo = await ref
      .read(hourglassRepositoryProvider)
      .hasLastS13Backup();
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          maxChildSize: 0.94,
          builder: (ctx, sc) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.auto_awesome_rounded,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Central Avançada de Territórios',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'audit',
                      icon: const Icon(
                        Icons.health_and_safety_outlined,
                        size: 17,
                      ),
                      label: Text('Auditoria (${audit.issueCount})'),
                    ),
                    ButtonSegment(
                      value: 'bulk',
                      icon: const Icon(Icons.checklist_rounded, size: 17),
                      label: Text('Ações em Lote (${selectedIds.length})'),
                    ),
                  ],
                  selected: {activeTab},
                  onSelectionChanged: (s) => setS(() => activeTab = s.first),
                ),
              ),
              const Divider(height: 16),
              Expanded(
                child: activeTab == 'audit'
                    ? ListView(
                        controller: sc,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _statPill(
                                'Territórios',
                                '${audit.activeTerritories}/${audit.totalTerritories}',
                                AppTheme.primaryBlue,
                              ),
                              _statPill(
                                'Ciclos S-13',
                                '${audit.totalRecords}',
                                Colors.indigo,
                              ),
                              _statPill(
                                'Média conclusão',
                                audit.averageCycleDays != null
                                    ? '${audit.averageCycleDays!.toStringAsFixed(0)} dias'
                                    : '—',
                                AppTheme.accentTeal,
                              ),
                              _statPill(
                                'Endereços / DNC',
                                '${audit.totalAddresses} / ${audit.totalDncAddresses}',
                                AppTheme.successGreen,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                icon: const Icon(
                                  Icons.palette_outlined,
                                  size: 17,
                                ),
                                label: const Text(
                                  'Gerar cores distintas p/ todos',
                                ),
                                onPressed: () async {
                                  final n = await ref
                                      .read(hourglassRepositoryProvider)
                                      .assignDistinctColorsToAllTerritories();
                                  if (ctx.mounted) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Cores distintas aplicadas a $n territórios!',
                                        ),
                                      ),
                                    );
                                  }
                                },
                              ),
                              if (hasUndo)
                                OutlinedButton.icon(
                                  icon: const Icon(
                                    Icons.restore_rounded,
                                    size: 17,
                                  ),
                                  label: const Text(
                                    'Restaurar último backup S-13',
                                  ),
                                  onPressed: () async {
                                    final n = await ref
                                        .read(hourglassRepositoryProvider)
                                        .restoreLastS13Backup();
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            '$n registros S-13 restaurados!',
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          _auditSection(
                            'Em campo há +90 dias (${audit.assignedOver90Days.length})',
                            Colors.orange,
                            [
                              for (final h in audit.assignedOver90Days)
                                (
                                  '${h.territory.number} · ${h.currentHolderName ?? "-"}',
                                  'Retirado em ${HourglassS13Tools.formatDateBr(h.activeCheckout?.start)}',
                                  h.territory.id,
                                ),
                            ],
                            onTap: (tid) {
                              Navigator.pop(ctx);
                              onJumpToTerritory?.call(tid);
                            },
                          ),
                          _auditSection(
                            'Atrasados +180 dias (${audit.overdueOver180Days.length})',
                            AppTheme.alertRed,
                            [
                              for (final h in audit.overdueOver180Days)
                                (
                                  '${h.territory.number} · ${h.territory.locality}',
                                  h.healthStatus.label,
                                  h.territory.id,
                                ),
                            ],
                            onTap: (tid) {
                              Navigator.pop(ctx);
                              onJumpToTerritory?.call(tid);
                            },
                          ),
                          _auditSection(
                            'Sem polígono desenhado (${audit.missingPolygon.length})',
                            Colors.deepPurple,
                            [
                              for (final t in audit.missingPolygon)
                                (
                                  '${t.number} · ${t.locality}',
                                  'Toque para abrir e desenhar limites',
                                  t.id,
                                ),
                            ],
                            onTap: (tid) {
                              Navigator.pop(ctx);
                              onJumpToTerritory?.call(tid);
                            },
                          ),
                          _auditSection(
                            'Sem endereços cadastrados (${audit.missingAddresses.length})',
                            Colors.blueGrey,
                            [
                              for (final t in audit.missingAddresses)
                                (
                                  '${t.number} · ${t.locality}',
                                  'Nenhum endereço vinculado',
                                  t.id,
                                ),
                            ],
                            onTap: (tid) {
                              Navigator.pop(ctx);
                              onJumpToTerritory?.call(tid);
                            },
                          ),
                          _auditSection(
                            'Possíveis endereços duplicados (${audit.duplicateAddressGroups.length})',
                            Colors.amber.shade800,
                            [
                              for (final a in audit.duplicateAddressGroups)
                                (
                                  a.line1,
                                  'Território #${a.territoryId}',
                                  a.territoryId,
                                ),
                            ],
                            onTap: (tid) {
                              Navigator.pop(ctx);
                              onJumpToTerritory?.call(tid);
                            },
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                ActionChip(
                                  label: Text(
                                    selectedIds.length == ws.territories.length
                                        ? 'Limpar seleção'
                                        : 'Selecionar todos',
                                  ),
                                  onPressed: () => setS(() {
                                    if (selectedIds.length ==
                                        ws.territories.length) {
                                      selectedIds.clear();
                                    } else {
                                      selectedIds.addAll(
                                        ws.territories.map((t) => t.id),
                                      );
                                    }
                                  }),
                                ),
                                if (selectedIds.isNotEmpty) ...[
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.label_outline,
                                      size: 16,
                                    ),
                                    label: const Text('Adicionar Tag'),
                                    onPressed: () async {
                                      final ctrl = TextEditingController();
                                      final tag = await showDialog<String>(
                                        context: ctx,
                                        builder: (dCtx) => AlertDialog(
                                          title: const Text(
                                            'Adicionar etiqueta em lote',
                                          ),
                                          content: TextField(
                                            controller: ctrl,
                                            autofocus: true,
                                            decoration: const InputDecoration(
                                              labelText: 'Nome da etiqueta',
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(dCtx),
                                              child: const Text('Cancelar'),
                                            ),
                                            FilledButton(
                                              onPressed: () => Navigator.pop(
                                                dCtx,
                                                ctrl.text.trim(),
                                              ),
                                              child: const Text('Aplicar'),
                                            ),
                                          ],
                                        ),
                                      );
                                      ctrl.dispose();
                                      if (tag != null && tag.isNotEmpty) {
                                        await ref
                                            .read(hourglassRepositoryProvider)
                                            .bulkUpdateTerritoryTags(
                                              territoryIds: selectedIds
                                                  .toList(),
                                              addTag: tag,
                                            );
                                        if (ctx.mounted) {
                                          ScaffoldMessenger.of(
                                            ctx,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Tag "$tag" adicionada a ${selectedIds.length} territórios!',
                                              ),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                  ),
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.assignment_return,
                                      size: 16,
                                    ),
                                    label: const Text('Devolver S-13'),
                                    onPressed: () async {
                                      final n = await ref
                                          .read(hourglassRepositoryProvider)
                                          .bulkReturnActiveTerritories(
                                            territoryIds: selectedIds.toList(),
                                            endDate: DateTime.now(),
                                          );
                                      if (ctx.mounted) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              '$n território(s) em campo devolvido(s) hoje!',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                  if (selectedIds.length >= 2)
                                    ActionChip(
                                      avatar: const Icon(
                                        Icons.merge_type,
                                        size: 16,
                                      ),
                                      label: const Text('Mesclar em 1'),
                                      onPressed: () async {
                                        final ids = selectedIds.toList()
                                          ..sort();
                                        final primaryId = ids.first;
                                        final primaryNum = ws.territories
                                            .firstWhere(
                                              (t) => t.id == primaryId,
                                            )
                                            .number;
                                        final confirm = await showDialog<bool>(
                                          context: ctx,
                                          builder: (dCtx) => AlertDialog(
                                            title: Text(
                                              'Mesclar ${ids.length} territórios em $primaryNum?',
                                            ),
                                            content: const Text(
                                              'Polígonos, referências, endereços, etiquetas e histórico S-13 serão unidos no primeiro cartão selecionado.',
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(dCtx, false),
                                                child: const Text('Cancelar'),
                                              ),
                                              FilledButton(
                                                onPressed: () =>
                                                    Navigator.pop(dCtx, true),
                                                child: const Text('Mesclar'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (confirm == true) {
                                          await ref
                                              .read(hourglassRepositoryProvider)
                                              .mergeTerritories(
                                                primaryTerritoryId: primaryId,
                                                secondaryTerritoryIds: ids
                                                    .sublist(1),
                                              );
                                          if (ctx.mounted) Navigator.pop(ctx);
                                        }
                                      },
                                    ),
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.delete_outline,
                                      size: 16,
                                      color: Colors.redAccent,
                                    ),
                                    label: const Text(
                                      'Excluir',
                                      style: TextStyle(color: Colors.redAccent),
                                    ),
                                    onPressed: () async {
                                      final confirm = await showDialog<bool>(
                                        context: ctx,
                                        builder: (dCtx) => AlertDialog(
                                          title: Text(
                                            'Excluir ${selectedIds.length} territórios?',
                                          ),
                                          content: const Text(
                                            'Os cartões, endereços e registros S-13 vinculados serão removidos.',
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(dCtx, false),
                                              child: const Text('Cancelar'),
                                            ),
                                            FilledButton(
                                              style: FilledButton.styleFrom(
                                                backgroundColor:
                                                    Colors.redAccent,
                                              ),
                                              onPressed: () =>
                                                  Navigator.pop(dCtx, true),
                                              child: const Text('Excluir'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirm == true) {
                                        await ref
                                            .read(hourglassRepositoryProvider)
                                            .bulkDeleteTerritories(
                                              selectedIds.toList(),
                                            );
                                        if (ctx.mounted) Navigator.pop(ctx);
                                      }
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: ListView(
                              controller: sc,
                              children: [
                                for (final t in ws.territories)
                                  CheckboxListTile(
                                    dense: true,
                                    secondary: CircleAvatar(
                                      radius: 10,
                                      backgroundColor: Color(
                                        t.resolvedPolygonColorInt(),
                                      ),
                                    ),
                                    title: Text('${t.number} — ${t.locality}'),
                                    subtitle: Text(
                                      t.tags.isEmpty
                                          ? 'Sem tags'
                                          : t.tags.join(', '),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    value: selectedIds.contains(t.id),
                                    onChanged: (v) => setS(() {
                                      if (v == true) {
                                        selectedIds.add(t.id);
                                      } else {
                                        selectedIds.remove(t.id);
                                      }
                                    }),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _statPill(String label, String val, Color color) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  decoration: BoxDecoration(
    color: color.withValues(alpha: 0.14),
    borderRadius: BorderRadius.circular(12),
    border: Border.all(color: color.withValues(alpha: 0.4)),
  ),
  child: Text(
    '$label: $val',
    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
  ),
);

Widget _auditSection(
  String title,
  Color color,
  List<(String, String, int)> items, {
  required ValueChanged<int> onTap,
}) {
  if (items.isEmpty) return const SizedBox.shrink();
  return ExpansionTile(
    initiallyExpanded: items.length <= 5,
    leading: CircleAvatar(radius: 6, backgroundColor: color),
    title: Text(
      title,
      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
    ),
    children: [
      for (final item in items.take(25))
        ListTile(
          dense: true,
          title: Text(item.$1),
          subtitle: Text(item.$2, style: const TextStyle(fontSize: 11.5)),
          trailing: const Icon(Icons.chevron_right_rounded, size: 18),
          onTap: () => onTap(item.$3),
        ),
    ],
  );
}
