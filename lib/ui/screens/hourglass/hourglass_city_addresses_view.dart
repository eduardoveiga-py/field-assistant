import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../official_docs/official_doc_fonts.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';

/// Área dedicada de gerenciamento de **Endereços da Cidade** dentro de Territórios:
/// exibe todos os detalhes relevantes, busca + filtros por tags,
/// criar / editar / excluir e impressão/exportação de relatório PDF.
class HourglassCityAddressesView extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;

  const HourglassCityAddressesView({super.key, required this.workspace});

  @override
  ConsumerState<HourglassCityAddressesView> createState() =>
      _HourglassCityAddressesViewState();
}

class _HourglassCityAddressesViewState
    extends ConsumerState<HourglassCityAddressesView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _selectedTags = {};
  bool _onlyDnc = false;
  bool _onlyWithGeo = false;
  bool _exportingPdf = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.redAccent : null,
        persist: false,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  String _territoryLabel(int territoryId) {
    final t = widget.workspace.territories
        .where((e) => e.id == territoryId)
        .firstOrNull;
    if (t == null) return 'Sem cartão';
    final numStr = t.number.trim();
    return numStr.isNotEmpty ? 'Terr. $numStr' : t.locality;
  }

  List<HourglassTerritoryAddress> get _cityAddresses {
    final cityTerrIds = widget.workspace.territories
        .where((t) {
          final loc = t.locality.toLowerCase();
          final tagNames = t.tags.map((e) => e.toLowerCase());
          return loc.contains('cidade') ||
              tagNames.any((n) => n.contains('cidade'));
        })
        .map((t) => t.id)
        .toSet();
    final all = widget.workspace.territoryAddresses;
    if (cityTerrIds.isEmpty) return all;
    final inCity = all
        .where((a) => cityTerrIds.contains(a.territoryId))
        .toList();
    return inCity.isNotEmpty ? inCity : all;
  }

  List<String> _collectTags(List<HourglassTerritoryAddress> list) {
    final tags = <String>{};
    for (final a in list) {
      for (final t in a.tags) {
        final v = t.trim();
        if (v.isNotEmpty) tags.add(v);
      }
    }
    return tags.toList()..sort();
  }

  List<HourglassTerritoryAddress> _applyFilters(
    List<HourglassTerritoryAddress> base,
  ) {
    final q = _searchCtrl.text.trim().toLowerCase();
    return base.where((a) {
      if (_onlyDnc && !a.dnc) return false;
      if (_onlyWithGeo && (a.latitude == null || a.longitude == null)) {
        return false;
      }
      if (_selectedTags.isNotEmpty &&
          !_selectedTags.every((tag) => a.hasTag(tag))) {
        return false;
      }
      if (q.isEmpty) return true;
      final terrLbl = _territoryLabel(a.territoryId).toLowerCase();
      final hay = [
        a.name,
        a.line1,
        a.line2,
        a.city,
        a.state,
        a.postalcode,
        a.phone,
        a.notes,
        a.lang,
        a.status,
        terrLbl,
        a.tags.join(' '),
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList()..sort((a, b) {
      final ta = _territoryLabel(a.territoryId);
      final tb = _territoryLabel(b.territoryId);
      final c = ta.compareTo(tb);
      if (c != 0) return c;
      return a.line1.toLowerCase().compareTo(b.line1.toLowerCase());
    });
  }

  Future<void> _openEditor(HourglassTerritoryAddress? existing) async {
    final territories = widget.workspace.territories;
    if (territories.isEmpty) {
      _snack(
        'Cadastre ao menos um território antes de criar endereços.',
        isError: true,
      );
      return;
    }
    var territoryId = existing?.territoryId ?? territories.first.id;
    if (!territories.any((t) => t.id == territoryId)) {
      territoryId = territories.first.id;
    }
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final line1Ctrl = TextEditingController(text: existing?.line1 ?? '');
    final line2Ctrl = TextEditingController(text: existing?.line2 ?? '');
    final fallbackCity = widget.workspace.territoryAddresses
        .map((a) => a.city.trim())
        .where((c) => c.isNotEmpty)
        .firstOrNull;
    final cityCtrl = TextEditingController(
      text: existing?.city.isNotEmpty == true
          ? existing!.city
          : (fallbackCity ?? ''),
    );
    final stateCtrl = TextEditingController(text: existing?.state ?? '');
    final cepCtrl = TextEditingController(text: existing?.postalcode ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
    final langCtrl = TextEditingController(text: existing?.lang ?? '');
    final statusCtrl = TextEditingController(text: existing?.status ?? '');
    final tagsCtrl = TextEditingController(
      text: existing?.tags.join(', ') ?? '',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    final latCtrl = TextEditingController(
      text: existing?.latitude?.toString() ?? '',
    );
    final lngCtrl = TextEditingController(
      text: existing?.longitude?.toString() ?? '',
    );
    var dnc = existing?.dnc ?? false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Novo Endereço' : 'Editar Endereço'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: territoryId,
                    decoration: const InputDecoration(
                      labelText: 'Território / Cartão',
                      isDense: true,
                    ),
                    items: [
                      for (final t in territories)
                        DropdownMenuItem(
                          value: t.id,
                          child: Text(
                            '${t.number.isNotEmpty ? "Terr. ${t.number}" : t.id} — ${t.locality}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlg(() => territoryId = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nome / Morador / Família',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: line1Ctrl,
                    decoration: const InputDecoration(
                      labelText: 'Endereço (Rua, nº) *',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: line2Ctrl,
                    decoration: const InputDecoration(
                      labelText: 'Complemento / Bairro / Referência',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: cityCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Cidade',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: stateCtrl,
                          decoration: const InputDecoration(
                            labelText: 'UF',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: cepCtrl,
                          decoration: const InputDecoration(
                            labelText: 'CEP',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: phoneCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Telefone',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: langCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Idioma',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: statusCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Status',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: tagsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tags (separadas por vírgula)',
                      hintText: 'Ex.: Ticuna, Revisita, Difícil acesso',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: latCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Latitude (opcional)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: lngCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Longitude (opcional)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Observações',
                      isDense: true,
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Não visitar (DNC)'),
                    value: dnc,
                    onChanged: (v) => setDlg(() => dnc = v ?? false),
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
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final tags = tagsCtrl.text
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final lat = double.tryParse(latCtrl.text.trim().replaceAll(',', '.'));
      final lng = double.tryParse(lngCtrl.text.trim().replaceAll(',', '.'));
      final addr = HourglassTerritoryAddress(
        id: existing?.id ?? 0,
        territoryId: territoryId,
        sortOrder: existing?.sortOrder ?? 0,
        line1: line1Ctrl.text.trim(),
        line2: line2Ctrl.text.trim(),
        city: cityCtrl.text.trim(),
        state: stateCtrl.text.trim(),
        postalcode: cepCtrl.text.trim(),
        notes: notesCtrl.text.trim(),
        name: nameCtrl.text.trim(),
        phone: phoneCtrl.text.trim(),
        lastWorked: existing?.lastWorked,
        lastWorkedBy: existing?.lastWorkedBy,
        dnc: dnc,
        lang: langCtrl.text.trim(),
        status: statusCtrl.text.trim(),
        latitude: lat,
        longitude: lng,
        hideOnMap: existing?.hideOnMap ?? false,
        tags: tags,
        raw: existing?.raw ?? const {},
      );
      await ref.read(hourglassRepositoryProvider).upsertTerritoryAddress(addr);
      _snack(existing == null ? 'Endereço criado!' : 'Endereço atualizado!');
    }
    for (final c in [
      nameCtrl,
      line1Ctrl,
      line2Ctrl,
      cityCtrl,
      stateCtrl,
      cepCtrl,
      phoneCtrl,
      langCtrl,
      statusCtrl,
      tagsCtrl,
      notesCtrl,
      latCtrl,
      lngCtrl,
    ]) {
      c.dispose();
    }
  }

  Future<void> _confirmDelete(HourglassTerritoryAddress a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir endereço?'),
        content: Text(
          'Deseja remover "${a.name.isNotEmpty ? a.name : a.line1}"?\nEssa ação pode ser revertida apenas por backup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(hourglassRepositoryProvider).deleteTerritoryAddress(a.id);
      _snack('Endereço excluído.');
    }
  }

  Future<void> _exportPdfReport(List<HourglassTerritoryAddress> items) async {
    setState(() => _exportingPdf = true);
    try {
      final font = await OfficialDocFonts.loadPdfBundle('noto_sans');
      final now = DateTime.now();
      final dateStr =
          '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
      final pdf = pw.Document(
        title: 'Relatório de Endereços da Cidade',
        theme: pw.ThemeData.withFont(
          base: font.base,
          bold: font.bold,
          italic: font.italic,
          boldItalic: font.boldItalic,
        ),
      );

      final filtersDesc = [
        if (_searchCtrl.text.trim().isNotEmpty)
          'Busca: "${_searchCtrl.text.trim()}"',
        if (_selectedTags.isNotEmpty) 'Tags: ${_selectedTags.join(", ")}',
        if (_onlyDnc) 'Somente DNC',
        if (_onlyWithGeo) 'Somente com GPS',
      ].join(' · ');

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(24),
          header: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Relatório de Endereços — ${widget.workspace.congregation.name}',
                    style: pw.TextStyle(font: font.bold, fontSize: 13),
                  ),
                  pw.Text(
                    'Emitido em $dateStr · ${items.length} registro(s)',
                    style: pw.TextStyle(font: font.base, fontSize: 9),
                  ),
                ],
              ),
              if (filtersDesc.isNotEmpty)
                pw.Text(
                  filtersDesc,
                  style: pw.TextStyle(
                    font: font.italic,
                    fontSize: 8.5,
                    color: PdfColors.grey700,
                  ),
                ),
              pw.SizedBox(height: 6),
              pw.Divider(thickness: 0.7),
            ],
          ),
          build: (_) => [
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(
                font: font.bold,
                fontSize: 8,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xFF1E3A5F),
              ),
              cellStyle: pw.TextStyle(font: font.base, fontSize: 7.6),
              columnWidths: {
                0: const pw.FlexColumnWidth(1.1),
                1: const pw.FlexColumnWidth(1.8),
                2: const pw.FlexColumnWidth(2.4),
                3: const pw.FlexColumnWidth(1.2),
                4: const pw.FlexColumnWidth(1.4),
                5: const pw.FlexColumnWidth(2.0),
                6: const pw.FlexColumnWidth(0.7),
              },
              headers: const [
                'Território',
                'Nome / Morador',
                'Endereço / Bairro',
                'Telefone',
                'Tags / Idioma',
                'Observações',
                'DNC',
              ],
              data: [
                for (final a in items)
                  [
                    _territoryLabel(a.territoryId),
                    a.name,
                    [
                      a.line1,
                      a.line2,
                      if (a.city.isNotEmpty) a.city,
                    ].where((e) => e.trim().isNotEmpty).join(' — '),
                    a.phone,
                    [...a.tags, if (a.lang.isNotEmpty) a.lang].join(', '),
                    a.notes,
                    a.dnc ? 'SIM' : 'Não',
                  ],
              ],
            ),
          ],
        ),
      );

      final Uint8List bytes = await pdf.save();
      final saved = await BinaryFileSaver.saveBytes(
        fileName:
            'Relatorio_Enderecos_Cidade_${now.year}-${now.month.toString().padLeft(2, '0')}.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Exportar Relatório de Endereços (PDF)',
      );
      if (saved != null) {
        _snack('Relatório PDF salvo: $saved');
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar relatório PDF de endereços', e, st);
      _snack('Erro ao gerar relatório PDF: $e', isError: true);
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final base = _cityAddresses;
    final allTags = _collectTags(base);
    final filtered = _applyFilters(base);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Buscar nome, rua, bairro, telefone, tag...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              FilterChip(
                label: const Text('Não visitar (DNC)'),
                selected: _onlyDnc,
                onSelected: (v) => setState(() => _onlyDnc = v),
              ),
              FilterChip(
                label: const Text('Com GPS'),
                selected: _onlyWithGeo,
                onSelected: (v) => setState(() => _onlyWithGeo = v),
              ),
              FilledButton.tonalIcon(
                icon: _exportingPdf
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.print_outlined, size: 17),
                label: Text('Imprimir (${filtered.length})'),
                onPressed: _exportingPdf || filtered.isEmpty
                    ? null
                    : () => _exportPdfReport(filtered),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.add_location_alt_outlined, size: 17),
                label: const Text('Novo endereço'),
                onPressed: () => _openEditor(null),
              ),
            ],
          ),
        ),
        if (allTags.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final tag in allTags)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: Text(tag, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      selected: _selectedTags.contains(tag),
                      onSelected: (v) => setState(() {
                        if (v) {
                          _selectedTags.add(tag);
                        } else {
                          _selectedTags.remove(tag);
                        }
                      }),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Exibindo ${filtered.length} de ${base.length} endereço(s) da cidade',
              style: const TextStyle(fontSize: 11.5, color: Colors.grey),
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(
                  child: Text(
                    'Nenhum endereço encontrado com os filtros atuais.',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final a = filtered[i];
                    final hasGeo = a.latitude != null && a.longitude != null;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: a.dnc
                                  ? Colors.redAccent.withValues(alpha: 0.15)
                                  : AppTheme.primaryBlue.withValues(
                                      alpha: 0.12,
                                    ),
                              child: Icon(
                                a.dnc
                                    ? Icons.do_not_disturb_on_outlined
                                    : Icons.home_outlined,
                                size: 18,
                                color: a.dnc
                                    ? Colors.redAccent
                                    : AppTheme.primaryBlue,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        a.name.isNotEmpty
                                            ? a.name
                                            : (a.line1.isNotEmpty
                                                  ? a.line1
                                                  : 'Endereço #${a.id}'),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      Chip(
                                        label: Text(
                                          _territoryLabel(a.territoryId),
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                          ),
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      if (a.dnc)
                                        const Chip(
                                          label: Text(
                                            'DNC',
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: Colors.redAccent,
                                            ),
                                          ),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      if (hasGeo)
                                        const Icon(
                                          Icons.location_on_outlined,
                                          size: 14,
                                          color: Colors.green,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                          a.line1,
                                          a.line2,
                                          if (a.city.isNotEmpty) a.city,
                                          if (a.state.isNotEmpty) a.state,
                                          if (a.postalcode.isNotEmpty)
                                            a.postalcode,
                                        ]
                                        .where((s) => s.trim().isNotEmpty)
                                        .join(' · '),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  if (a.phone.isNotEmpty ||
                                      a.lang.isNotEmpty ||
                                      a.status.isNotEmpty)
                                    Text(
                                      [
                                        if (a.phone.isNotEmpty)
                                          'Tel: ${a.phone}',
                                        if (a.lang.isNotEmpty)
                                          'Idioma: ${a.lang}',
                                        if (a.status.isNotEmpty)
                                          'Status: ${a.status}',
                                      ].join('  •  '),
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.grey,
                                      ),
                                    ),
                                  if (a.notes.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        a.notes,
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                    ),
                                  if (a.tags.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 4,
                                      runSpacing: 4,
                                      children: [
                                        for (final tag in a.tags)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppTheme.accentTeal
                                                  .withValues(alpha: 0.12),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              tag,
                                              style: const TextStyle(
                                                fontSize: 10.5,
                                                color: AppTheme.accentTeal,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Transferir para outro cartão',
                                  icon: const Icon(
                                    Icons.drive_file_move_outlined,
                                    size: 18,
                                  ),
                                  onPressed: () async {
                                    final others =
                                        widget.workspace.territories
                                            .where((t) => t.id != a.territoryId)
                                            .toList()
                                          ..sort(
                                            (x, y) =>
                                                HourglassWorkspace.compareNaturalTerritoryNumber(
                                                  x.number,
                                                  y.number,
                                                ),
                                          );
                                    if (others.isEmpty) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Não há outro cartão disponível para transferência.',
                                              ),
                                            ),
                                          );
                                      return;
                                    }
                                    var q = '';
                                    final target = await showDialog<HourglassTerritory>(
                                      context: context,
                                      builder: (dCtx) => StatefulBuilder(
                                        builder: (dCtx, setD) {
                                          final f = q.trim().toLowerCase();
                                          final matches = others
                                              .where(
                                                (t) =>
                                                    f.isEmpty ||
                                                    t.number
                                                        .toLowerCase()
                                                        .contains(f) ||
                                                    t.locality
                                                        .toLowerCase()
                                                        .contains(f),
                                              )
                                              .toList();
                                          return AlertDialog(
                                            title: const Text(
                                              'Transferir para outro cartão',
                                            ),
                                            content: SizedBox(
                                              width: 360,
                                              height: 320,
                                              child: Column(
                                                children: [
                                                  TextField(
                                                    autofocus: true,
                                                    onChanged: (v) =>
                                                        setD(() => q = v),
                                                    decoration:
                                                        const InputDecoration(
                                                          prefixIcon: Icon(
                                                            Icons.search,
                                                            size: 18,
                                                          ),
                                                          hintText: 'Buscar cartão destino...',
                                                          isDense: true,
                                                          border:
                                                              OutlineInputBorder(),
                                                        ),
                                                  ),
                                                  const SizedBox(height: 8),
                                                  Expanded(
                                                    child: ListView.builder(
                                                      itemCount: matches.length,
                                                      itemBuilder: (_, idx) {
                                                        final t = matches[idx];
                                                        return ListTile(
                                                          dense: true,
                                                          title: Text(t.number),
                                                          subtitle:
                                                              t
                                                                  .locality
                                                                  .isNotEmpty
                                                              ? Text(t.locality)
                                                              : null,
                                                          onTap: () =>
                                                              Navigator.pop(
                                                                dCtx,
                                                                t,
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
                                                onPressed: () =>
                                                    Navigator.pop(dCtx),
                                                child: const Text('Cancelar'),
                                              ),
                                            ],
                                          );
                                        },
                                      ),
                                    );
                                    if (target == null || !context.mounted) {
                                      return;
                                    }
                                    await ref
                                        .read(hourglassRepositoryProvider)
                                        .transferTerritoryAddress(
                                          addressId: a.id,
                                          targetTerritoryId: target.id,
                                        );
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Endereço "${a.displayTitle}" transferido para ${target.number}.',
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Editar endereço',
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                  ),
                                  onPressed: () => _openEditor(a),
                                ),
                                IconButton(
                                  tooltip: 'Excluir endereço',
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: Colors.redAccent,
                                  ),
                                  onPressed: () => _confirmDelete(a),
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
    );
  }
}
