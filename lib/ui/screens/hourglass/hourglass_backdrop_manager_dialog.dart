import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_theme.dart';
import '../../../finance/finance_attachment_store.dart';
import '../../../hourglass/hourglass_backdrop_importer.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';

/// Gerenciador da **Camada de Bairros (Fundo do Mapa)**:
/// - Importa `.kmz`, `.kml` ou `.geojson` com todos os bairros de uma vez;
/// - Exibe os polígonos atrás de TODOS os cartões (Mapa Geral, cartões individuais e PDFs),
///   sem criar cartões falsos nem alterar o S-13;
/// - Permite ligar/desligar a camada, ajustar opacidade, mostrar/ocultar nomes,
///   **criar novos bairros**, **alterar limites no mapa**, **copiar/duplicar**,
///   trocar cores, renomear ou excluir individualmente.
Future<void> showBackdropManagerDialog(
  BuildContext context, {
  VoidCallback? onCreateNewOnMap,
  ValueChanged<HourglassBackdropPolygon>? onEditBoundaryOnMap,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _BackdropManagerDialog(
      onCreateNewOnMap: onCreateNewOnMap,
      onEditBoundaryOnMap: onEditBoundaryOnMap,
    ),
  );
}

class _BackdropManagerDialog extends ConsumerStatefulWidget {
  final VoidCallback? onCreateNewOnMap;
  final ValueChanged<HourglassBackdropPolygon>? onEditBoundaryOnMap;

  const _BackdropManagerDialog({
    this.onCreateNewOnMap,
    this.onEditBoundaryOnMap,
  });

  @override
  ConsumerState<_BackdropManagerDialog> createState() =>
      _BackdropManagerDialogState();
}

class _BackdropManagerDialogState
    extends ConsumerState<_BackdropManagerDialog> {
  bool _importing = false;
  String? _statusMessage;
  bool _statusIsError = false;

  void _setStatus(String msg, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = msg;
      _statusIsError = isError;
    });
  }

  Future<void> _importFile(HourglassWorkspace ws) async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['kmz', 'kml', 'geojson', 'json'],
      );
      final file = files.firstOrNull;
      if (file == null) return;
      final bytes = await FinanceAttachmentStore.readPickedFileBytes(file);
      if (bytes == null || bytes.isEmpty) {
        _setStatus(
          'Não foi possível ler os bytes de "${file.name}". Tente novamente.',
          isError: true,
        );
        return;
      }

      setState(() => _importing = true);
      final parsed = HourglassBackdropImporter.importBytes(
        bytes: bytes,
        fileName: file.name,
      );

      var replaceAll = true;
      if (ws.backdropPolygons.isNotEmpty && mounted) {
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              'Importar ${parsed.polygons.length} bairro(s) (${parsed.sourceFormat})',
            ),
            content: Text(
              'Já existem ${ws.backdropPolygons.length} área(s) de fundo cadastradas. Deseja substituir ou adicionar?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx, 'append'),
                child: const Text('Adicionar aos atuais'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, 'replace'),
                child: const Text('Substituir todos'),
              ),
            ],
          ),
        );
        if (choice == null) {
          setState(() => _importing = false);
          return;
        }
        replaceAll = choice == 'replace';
      }

      final nextList = replaceAll
          ? parsed.polygons
          : [...ws.backdropPolygons, ...parsed.polygons];
      final repo = ref.read(hourglassRepositoryProvider);
      await repo.saveBackdropPolygons(
        nextList,
        settings: ws.backdropSettings.copyWith(enabled: true),
      );
      _setStatus(
        '${parsed.polygons.length} bairro(s) importado(s) de ${file.name} (${parsed.sourceFormat})! Já aparecem atrás de todos os cartões.',
      );
    } on FormatException catch (e) {
      _setStatus(e.message, isError: true);
    } catch (e) {
      _setStatus('Erro ao importar arquivo: $e', isError: true);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _editPolygon(
    HourglassWorkspace ws,
    HourglassBackdropPolygon bg,
  ) async {
    final nameCtrl = TextEditingController(text: bg.name);
    var colorHex = bg.colorHex;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Editar Bairro / Área de Fundo'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome do bairro',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Cor de fundo',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < 20; i++)
                      () {
                        final hex = HourglassTerritory.defaultDistinctColorHex(
                          i,
                        );
                        final selected =
                            hex.toUpperCase() == colorHex.toUpperCase();
                        final col = Color(
                          int.parse(
                            'FF${hex.replaceFirst('#', '')}',
                            radix: 16,
                          ),
                        );
                        return InkWell(
                          onTap: () => setD(() => colorHex = hex),
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: col,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected ? Colors.white : Colors.black26,
                                width: selected ? 2.5 : 1,
                              ),
                              boxShadow: selected
                                  ? [
                                      BoxShadow(
                                        color: col.withValues(alpha: 0.6),
                                        blurRadius: 5,
                                      ),
                                    ]
                                  : null,
                            ),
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
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    final newName = nameCtrl.text.trim();
    nameCtrl.dispose();
    if (ok != true) return;
    final nextList = [
      for (final item in ws.backdropPolygons)
        if (item.id == bg.id)
          item.copyWith(
            name: newName.isEmpty ? item.name : newName,
            colorHex: colorHex,
          )
        else
          item,
    ];
    await ref.read(hourglassRepositoryProvider).saveBackdropPolygons(nextList);
  }

  Future<void> _confirmClearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remover todos os bairros?'),
        content: const Text(
          'Isso remove apenas a camada visual de fundo. Seus cartões de território e histórico S-13 não serão alterados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remover tudo'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(hourglassRepositoryProvider).clearBackdropPolygons();
    _setStatus('Camada de bairros limpa.');
  }

  @override
  Widget build(BuildContext context) {
    final ws =
        ref.watch(hourglassWorkspaceStreamProvider).value ??
        const HourglassWorkspace();
    final repo = ref.read(hourglassRepositoryProvider);
    final settings = ws.backdropSettings;
    final items = ws.backdropPolygons;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.layers_outlined, color: AppTheme.primaryBlue),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Bairros / Camada de Fundo',
              style: TextStyle(fontSize: 16.5),
            ),
          ),
          FilledButton.icon(
            key: const Key('btn_backdrop_import'),
            icon: _importing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.upload_file_rounded, size: 17),
            label: const Text('Importar KMZ/KML'),
            onPressed: _importing ? null : () => _importFile(ws),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: (MediaQuery.sizeOf(context).height * 0.65).clamp(280.0, 520.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Os polígonos ficam atrás de TODOS os cartões (Mapa Geral, cartões individuais e PDFs) sem criar cartões extras no S-13.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 8),
            if (_statusMessage != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: (_statusIsError ? Colors.redAccent : Colors.green)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _statusIsError ? Colors.redAccent : Colors.green,
                  ),
                ),
                child: Text(
                  _statusMessage!,
                  style: TextStyle(
                    fontSize: 12,
                    color: _statusIsError ? Colors.redAccent : Colors.green,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Exibir bairros no fundo'),
                    value: settings.enabled,
                    onChanged: (v) => repo.saveBackdropSettings(
                      settings.copyWith(enabled: v),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mostrar nomes'),
                    value: settings.showLabels,
                    onChanged: settings.enabled
                        ? (v) => repo.saveBackdropSettings(
                            settings.copyWith(showLabels: v),
                          )
                        : null,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                const Text('Opacidade:', style: TextStyle(fontSize: 12)),
                Expanded(
                  child: Slider(
                    value: settings.fillOpacity.clamp(0.05, 0.50),
                    min: 0.05,
                    max: 0.50,
                    divisions: 9,
                    label: '${(settings.fillOpacity * 100).round()}%',
                    onChanged: settings.enabled
                        ? (v) => repo.saveBackdropSettings(
                            settings.copyWith(fillOpacity: v),
                          )
                        : null,
                  ),
                ),
                Text(
                  '${(settings.fillOpacity * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const Divider(height: 12),
            Row(
              children: [
                Text(
                  '${items.length} área(s) carregada(s)',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                if (widget.onCreateNewOnMap != null)
                  TextButton.icon(
                    key: const Key('btn_backdrop_create_new'),
                    icon: const Icon(Icons.add_location_alt_outlined, size: 16),
                    label: const Text(
                      'Novo no mapa',
                      style: TextStyle(fontSize: 12),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onCreateNewOnMap?.call();
                    },
                  ),
                if (items.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(
                      Icons.delete_sweep_outlined,
                      size: 16,
                      color: Colors.redAccent,
                    ),
                    label: const Text(
                      'Limpar todos',
                      style: TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                    onPressed: _confirmClearAll,
                  ),
              ],
            ),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.map_outlined,
                            size: 40,
                            color: Colors.grey.withValues(alpha: 0.6),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Nenhum bairro carregado ainda.',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Toque em "Importar KMZ/KML" acima e selecione seu arquivo\nBairros.kmz, .kml ou .geojson.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final bg = items[i];
                        final col = Color(bg.colorValue);
                        final ptsCount = bg.rings.fold<int>(
                          0,
                          (s, r) => s + r.length,
                        );
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          leading: Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: col.withValues(
                                alpha: bg.visible ? 0.55 : 0.15,
                              ),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: col, width: 1.8),
                            ),
                          ),
                          title: Text(
                            bg.name,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: bg.visible ? null : Colors.grey,
                            ),
                          ),
                          subtitle: Text(
                            '$ptsCount pontos · ${bg.colorHex}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: bg.visible ? 'Ocultar' : 'Mostrar',
                                icon: Icon(
                                  bg.visible
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 18,
                                ),
                                onPressed: () {
                                  final next = [
                                    for (final it in items)
                                      if (it.id == bg.id)
                                        it.copyWith(visible: !it.visible)
                                      else
                                        it,
                                  ];
                                  repo.saveBackdropPolygons(next);
                                },
                              ),
                              if (widget.onEditBoundaryOnMap != null)
                                IconButton(
                                  tooltip: 'Alterar limites no mapa',
                                  icon: const Icon(
                                    Icons.polyline_rounded,
                                    size: 18,
                                  ),
                                  onPressed: () {
                                    Navigator.pop(context);
                                    widget.onEditBoundaryOnMap?.call(bg);
                                  },
                                ),
                              IconButton(
                                tooltip: 'Copiar / duplicar bairro',
                                icon: const Icon(Icons.copy_rounded, size: 17),
                                onPressed: () {
                                  final copy = bg.copyWith(
                                    id: 'bg_${DateTime.now().microsecondsSinceEpoch}',
                                    name: '${bg.name} (Cópia)',
                                  );
                                  repo.saveBackdropPolygons([...items, copy]);
                                  _setStatus('Bairro "${bg.name}" duplicado!');
                                },
                              ),
                              IconButton(
                                tooltip: 'Editar nome / cor',
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () => _editPolygon(ws, bg),
                              ),
                              IconButton(
                                tooltip: 'Remover bairro',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                                onPressed: () {
                                  final next = items
                                      .where((it) => it.id != bg.id)
                                      .toList();
                                  repo.saveBackdropPolygons(next);
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}
