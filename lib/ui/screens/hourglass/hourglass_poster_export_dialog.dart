import 'package:flutter/material.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_poster_pdf_service.dart';
import '../../../official_docs/official_doc_fonts.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';

/// Diálogo interativo para exportar um **Mapa Poster PDF em Alta Definição (50m padrão)**:
/// - Tamanho da página dinâmico para caber 100% do território / localidade / base sem cortar nada;
/// - Zoom travado em 50m (ou outro preset escolhido) preservando nomes de ruas e detalhes;
/// - Funciona tanto para 1 cartão individual quanto para Cidade, Betânia, Lago Grande ou Todos.
Future<void> showPosterPdfExportDialog(
  BuildContext context, {
  required HourglassWorkspace ws,
  List<HourglassTerritory>? initialTargets,
  String? initialScopeLabel,
  MapLayerStyle initialLayerStyle = MapLayerStyle.standard,
  PosterColorMode initialColorMode = PosterColorMode.distinct,
}) async {
  // Constrói escopos disponíveis (Cartão/Filtro atual + localidades + Todos), sem duplicar!
  final scopes =
      <({String key, String label, List<HourglassTerritory> list})>[];
  final seenSignatures = <String>{};
  String signatureOf(List<HourglassTerritory> list) {
    final ids = list.map((t) => t.id).toList()..sort();
    return ids.join(',');
  }

  void addScope(String key, String label, List<HourglassTerritory> list) {
    if (list.isEmpty) return;
    final sig = signatureOf(list);
    if (!seenSignatures.add(sig)) return;
    scopes.add((key: key, label: label, list: list));
  }

  if (initialTargets != null && initialTargets.isNotEmpty) {
    addScope(
      'initial',
      initialScopeLabel ??
          (initialTargets.length == 1
              ? 'Cartão ${initialTargets.first.number}'
              : 'Filtro atual (${initialTargets.length})'),
      initialTargets,
    );
  }
  final regions = <String>{
    for (final t in ws.territories)
      if (t.primaryRegionTagName.trim().isNotEmpty)
        t.primaryRegionTagName.trim(),
  }.toList()..sort();
  if (initialTargets == null || initialTargets.length != 1) {
    for (final reg in regions) {
      final list = ws.territories
          .where(
            (t) =>
                t.hasTag(reg) ||
                t.primaryRegionTagName.toLowerCase() == reg.toLowerCase(),
          )
          .toList();
      addScope('region_$reg', '$reg (${list.length})', list);
    }
    if (ws.territories.isNotEmpty) {
      addScope(
        'all',
        'Todos os territórios (${ws.territories.length})',
        ws.territories,
      );
    }
  }
  if (scopes.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Nenhum território disponível para exportar.'),
      ),
    );
    return;
  }

  var selectedScopeKey = scopes.first.key;
  var distanceMeters = 50;
  var layerStyle = initialLayerStyle;
  var colorMode = initialColorMode;
  var includeTiles = true;
  var includeLabels = true;
  var includeAddresses = true;
  var includeAnnotations = true;
  final titleCtrl = TextEditingController();
  var titleConfig = const PosterCustomTitleConfig();
  const titlePalette = <int>[
    0xFF0F172A,
    0xFF1D4ED8,
    0xFF15803D,
    0xFFB91C1C,
    0xFF7C3AED,
    0xFFD97706,
    0xFFFFFFFF,
  ];

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) {
        final activeScope = scopes.firstWhere(
          (s) => s.key == selectedScopeKey,
          orElse: () => scopes.first,
        );
        final est = HourglassPosterPdfService.estimatePoster(
          ws,
          activeScope.list,
          distanceMeters: distanceMeters,
          includeAddresses: includeAddresses,
          includeAnnotations: includeAnnotations,
        );

        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.map_rounded, color: AppTheme.primaryBlue),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Exportar Mapa Poster PDF (50m)',
                  style: TextStyle(fontSize: 16.5),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'A página do PDF é ajustada automaticamente ao tamanho real do mapa selecionado, mantendo nomes de ruas e detalhes sem cortar nada.',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  if (scopes.length > 1) ...[
                    DropdownButtonFormField<String>(
                      initialValue: selectedScopeKey,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'O que exportar',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final sc in scopes)
                          DropdownMenuItem(
                            value: sc.key,
                            child: Text(sc.label),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setD(() => selectedScopeKey = v);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: distanceMeters,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Zoom de detalhe',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 50,
                              child: Text('50m (Máximo detalhe)'),
                            ),
                            DropdownMenuItem(value: 100, child: Text('100m')),
                            DropdownMenuItem(value: 150, child: Text('150m')),
                            DropdownMenuItem(value: 200, child: Text('200m')),
                            DropdownMenuItem(value: 400, child: Text('400m')),
                          ],
                          onChanged: (v) {
                            if (v != null) setD(() => distanceMeters = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<MapLayerStyle>(
                          initialValue: layerStyle,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Camada base',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (final st in MapLayerStyle.values)
                              DropdownMenuItem(
                                value: st,
                                child: Text(st.label.split(' ').first),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) setD(() => layerStyle = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<PosterColorMode>(
                    initialValue: colorMode,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Cores dos polígonos',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: PosterColorMode.distinct,
                        child: Text('Cores distintas (padrão)'),
                      ),
                      DropdownMenuItem(
                        value: PosterColorMode.health,
                        child: Text('Status S-13'),
                      ),
                      DropdownMenuItem(
                        value: PosterColorMode.region,
                        child: Text('Por região / etiqueta'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setD(() => colorMode = v);
                    },
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 4,
                    children: [
                      FilterChip(
                        label: const Text('Ruas / Tiles'),
                        selected: includeTiles,
                        onSelected: (v) => setD(() => includeTiles = v),
                      ),
                      FilterChip(
                        label: const Text('Rótulos'),
                        selected: includeLabels,
                        onSelected: (v) => setD(() => includeLabels = v),
                      ),
                      FilterChip(
                        label: const Text('Endereços / DNC'),
                        selected: includeAddresses,
                        onSelected: (v) => setD(() => includeAddresses = v),
                      ),
                      FilterChip(
                        label: const Text('Referências'),
                        selected: includeAnnotations,
                        onSelected: (v) => setD(() => includeAnnotations = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Título grande opcional e posicionável no poster
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    initiallyExpanded: titleCtrl.text.trim().isNotEmpty,
                    leading: const Icon(Icons.title_rounded, size: 19),
                    title: const Text(
                      'Título grande no poster (opcional)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      titleConfig.isVisible
                          ? '"${titleConfig.text.trim()}" · ${titleConfig.fontSizePt.round()} pt'
                          : 'Digite um título, escolha fonte/estilo e arraste para posicionar',
                      style: const TextStyle(fontSize: 11),
                    ),
                    children: [
                      TextField(
                        key: const Key('field_poster_custom_title'),
                        controller: titleCtrl,
                        decoration: const InputDecoration(
                          labelText:
                              'Texto do título (ex.: Betânia — Setor Sul)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setD(
                          () => titleConfig = titleConfig.copyWith(text: v),
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: titleConfig.fontId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Fonte do título',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final f in OfficialDocFonts.allFonts)
                            DropdownMenuItem(
                              value: f.id,
                              child: Text(
                                f.displayName,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setD(
                              () =>
                                  titleConfig = titleConfig.copyWith(fontId: v),
                            );
                          }
                        },
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Text(
                            'Tamanho:',
                            style: TextStyle(fontSize: 12),
                          ),
                          Expanded(
                            child: Slider(
                              value: titleConfig.fontSizePt.clamp(18, 180),
                              min: 18,
                              max: 180,
                              divisions: 27,
                              label: '${titleConfig.fontSizePt.round()} pt',
                              onChanged: (v) => setD(
                                () => titleConfig = titleConfig.copyWith(
                                  fontSizePt: v,
                                ),
                              ),
                            ),
                          ),
                          Text(
                            '${titleConfig.fontSizePt.round()} pt',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilterChip(
                            label: const Text('Negrito'),
                            selected: titleConfig.bold,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) => setD(
                              () => titleConfig = titleConfig.copyWith(bold: v),
                            ),
                          ),
                          FilterChip(
                            label: const Text('Itálico'),
                            selected: titleConfig.italic,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) => setD(
                              () =>
                                  titleConfig = titleConfig.copyWith(italic: v),
                            ),
                          ),
                          FilterChip(
                            label: const Text('Fundo branco'),
                            selected: titleConfig.withBackgroundBox,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) => setD(
                              () => titleConfig = titleConfig.copyWith(
                                withBackgroundBox: v,
                              ),
                            ),
                          ),
                          for (final cInt in titlePalette)
                            GestureDetector(
                              onTap: () => setD(
                                () => titleConfig = titleConfig.copyWith(
                                  colorInt: cInt,
                                ),
                              ),
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: Color(cInt),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: titleConfig.colorInt == cInt
                                        ? AppTheme.primaryBlue
                                        : Colors.grey,
                                    width: titleConfig.colorInt == cInt
                                        ? 2.6
                                        : 1,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Arraste o título abaixo para escolher a posição exata no mapa:',
                        style: TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                      const SizedBox(height: 4),
                      LayoutBuilder(
                        builder: (_, cons) {
                          final pw = cons.maxWidth.clamp(220.0, 460.0);
                          final aspect = (est.mapWidthPt / est.mapHeightPt)
                              .clamp(0.55, 2.4);
                          final ph = (pw / aspect).clamp(110.0, 190.0);
                          final cx = (titleConfig.posX * pw).clamp(
                            30.0,
                            pw - 30.0,
                          );
                          final cy = (titleConfig.posY * ph).clamp(
                            16.0,
                            ph - 16.0,
                          );
                          return Container(
                            width: pw,
                            height: ph,
                            decoration: BoxDecoration(
                              color: Colors.blueGrey.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: AppTheme.primaryBlue.withValues(
                                  alpha: 0.45,
                                ),
                              ),
                            ),
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTapDown: (d) => setD(() {
                                      titleConfig = titleConfig.copyWith(
                                        posX: d.localPosition.dx / pw,
                                        posY: d.localPosition.dy / ph,
                                      );
                                    }),
                                    onPanUpdate: (d) => setD(() {
                                      titleConfig = titleConfig.copyWith(
                                        posX: d.localPosition.dx / pw,
                                        posY: d.localPosition.dy / ph,
                                      );
                                    }),
                                    child: Center(
                                      child: Icon(
                                        Icons.grid_on_rounded,
                                        size: 36,
                                        color: Colors.grey.withValues(
                                          alpha: 0.35,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: (cx - 65).clamp(4.0, pw - 134.0),
                                  top: (cy - 14).clamp(4.0, ph - 32.0),
                                  child: IgnorePointer(
                                    child: Container(
                                      width: 130,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: titleConfig.withBackgroundBox
                                            ? Colors.white.withValues(
                                                alpha: 0.92,
                                              )
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(
                                          color: Color(titleConfig.colorInt),
                                          width: 1.4,
                                        ),
                                      ),
                                      child: Text(
                                        titleConfig.isVisible
                                            ? titleConfig.text.trim()
                                            : 'TÍTULO AQUI',
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: titleConfig.bold
                                              ? FontWeight.bold
                                              : FontWeight.normal,
                                          fontStyle: titleConfig.italic
                                              ? FontStyle.italic
                                              : FontStyle.normal,
                                          color: Color(titleConfig.colorInt),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: est.hasGeometry
                          ? (est.exceedsHardTileCap
                                ? Colors.amber.withValues(alpha: 0.16)
                                : AppTheme.primaryBlue.withValues(alpha: 0.08))
                          : Colors.red.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: est.hasGeometry
                            ? (est.exceedsHardTileCap
                                  ? Colors.amber.shade700
                                  : AppTheme.primaryBlue.withValues(alpha: 0.3))
                            : Colors.redAccent,
                      ),
                    ),
                    child: est.hasGeometry
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Folha estimada: ${est.widthCm.toStringAsFixed(0)} × ${est.heightCm.toStringAsFixed(0)} cm · Zoom Z${est.tileZoom} (${est.distanceMeters}m)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${est.territoryCount} cartão(ões) · ${est.polygonCount} polígono(s) · ${est.addressCount} end. (${est.dncCount} DNC) · ${est.tileCount} azulejos',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              if (est.exceedsHardTileCap) ...[
                                const SizedBox(height: 4),
                                const Text(
                                  'Área muito extensa: para evitar falta de memória, o nível de azulejo será ajustado automaticamente mantendo polígonos, rótulos e pinos em vetor nítido.',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ] else if (est.isLargeTileGrid) ...[
                                const SizedBox(height: 4),
                                const Text(
                                  'Mapa grande — o download dos azulejos pode levar alguns segundos.',
                                  style: TextStyle(fontSize: 11),
                                ),
                              ],
                              if (est.pageScaledToPdfLimit) ...[
                                const SizedBox(height: 4),
                                const Text(
                                  'Dimensão física limitada a ~500 cm (teto oficial PDF) preservando 100% do mapa sem cortes.',
                                  style: TextStyle(fontSize: 11),
                                ),
                              ],
                            ],
                          )
                        : const Text(
                            'Nenhum território deste escopo possui polígonos ou GPS válidos.',
                            style: TextStyle(fontSize: 12),
                          ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
              label: const Text('Gerar Poster PDF'),
              onPressed: est.hasGeometry
                  ? () => Navigator.pop(ctx, true)
                  : null,
            ),
          ],
        );
      },
    ),
  );

  titleCtrl.dispose();
  if (confirmed != true || !context.mounted) return;

  final activeScope = scopes.firstWhere(
    (s) => s.key == selectedScopeKey,
    orElse: () => scopes.first,
  );
  final progressNotifier = ValueNotifier<({int done, int total, String stage})>(
    (done: 0, total: 1, stage: 'Preparando azulejos...'),
  );

  var dialogOpen = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (pCtx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Gerando Mapa Poster PDF...'),
        content: ValueListenableBuilder<({int done, int total, String stage})>(
          valueListenable: progressNotifier,
          builder: (_, p, _) {
            final ratio = p.total > 0
                ? (p.done / p.total).clamp(0.0, 1.0)
                : 0.0;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.stage, style: const TextStyle(fontSize: 12.5)),
                const SizedBox(height: 10),
                LinearProgressIndicator(value: p.done > 0 ? ratio : null),
              ],
            );
          },
        ),
      ),
    ),
  ).then((_) => dialogOpen = false);

  try {
    final safeName = activeScope.label
        .replaceAll(RegExp(r'\s*\([^)]*\)'), '')
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final bytes = await HourglassPosterPdfService.generatePosterPdfBytes(
      ws,
      activeScope.list,
      documentTitle: 'Mapa Poster ${distanceMeters}m — ${activeScope.label}',
      distanceMeters: distanceMeters,
      tileStyle: layerStyle,
      colorMode: colorMode,
      includeTiles: includeTiles,
      includeTerritoryLabels: includeLabels,
      includeAddresses: includeAddresses,
      includeAnnotations: includeAnnotations,
      customTitle: titleConfig.isVisible ? titleConfig : null,
      onProgress: (done, total, stage) {
        progressNotifier.value = (done: done, total: total, stage: stage);
      },
    );
    if (dialogOpen && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      dialogOpen = false;
    }
    final fileName = 'mapa_poster_${distanceMeters}m_$safeName.pdf';
    await BinaryFileSaver.saveBytes(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Salvar Mapa Poster PDF',
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Poster PDF "$fileName" gerado com sucesso!')),
      );
    }
  } catch (e, st) {
    AppLogger.warning('Falha ao gerar Mapa Poster PDF', e, st);
    if (dialogOpen && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      dialogOpen = false;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao gerar Poster PDF: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  } finally {
    progressNotifier.dispose();
  }
}
