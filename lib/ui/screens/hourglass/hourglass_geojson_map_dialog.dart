import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';

/// Modal offline-first que desenha as divisas GeoJSON (`MultiPolygon` / `Polygon`)
/// do território do Hourglass e plota todos os endereços cadastrados / DNC (Não Bater).
class HourglassGeoJsonMapDialog extends ConsumerStatefulWidget {
  final int territoryId;

  const HourglassGeoJsonMapDialog({super.key, required this.territoryId});

  static Future<void> show(BuildContext context, int territoryId) {
    return showDialog<void>(
      context: context,
      builder: (_) => HourglassGeoJsonMapDialog(territoryId: territoryId),
    );
  }

  @override
  ConsumerState<HourglassGeoJsonMapDialog> createState() =>
      _HourglassGeoJsonMapDialogState();
}

class _HourglassGeoJsonMapDialogState
    extends ConsumerState<HourglassGeoJsonMapDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _onlyDnc = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openExternalCoords(double lat, double lon) async {
    final uri = Uri.parse('geo:$lat,$lon?q=$lat,$lon');
    final fallback = Uri.parse(
      'https://maps.google.com/?q=${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}',
    );
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      await launchUrl(fallback, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _showAddAddressDialog(
    BuildContext context,
    HourglassTerritory territory,
  ) async {
    final line1Ctrl = TextEditingController();
    final line2Ctrl = TextEditingController();
    final notesCtrl = TextEditingController();
    var isDnc = false;
    final centroid = territory.centroidPoint();

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text('Novo Endereço — ${territory.number}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: line1Ctrl,
                    decoration: const InputDecoration(
                      labelText: 'Rua / Travessa / Logradouro',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: line2Ctrl,
                    decoration: const InputDecoration(
                      labelText: 'Número / Complemento',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Observações (morador, idioma, DNC)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Não Bater (DNC)'),
                    value: isDnc,
                    onChanged: (v) => setDState(() => isDnc = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: const Text('Adicionar'),
              ),
            ],
          ),
        ),
      );
      if (saved != true) return;
      if (line1Ctrl.text.trim().isEmpty && notesCtrl.text.trim().isEmpty) {
        return;
      }
      await ref
          .read(hourglassRepositoryProvider)
          .upsertTerritoryAddress(
            HourglassTerritoryAddress(
              id: 0,
              territoryId: territory.id,
              line1: line1Ctrl.text.trim(),
              line2: line2Ctrl.text.trim(),
              city: territory.locality,
              notes: notesCtrl.text.trim(),
              dnc: isDnc,
              latitude: centroid?.latitude,
              longitude: centroid?.longitude,
            ),
          );
    } finally {
      line1Ctrl.dispose();
      line2Ctrl.dispose();
      notesCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws =
        ref.watch(hourglassWorkspaceStreamProvider).value ??
        const HourglassWorkspace();
    final territory = ws.territories
        .where((t) => t.id == widget.territoryId)
        .firstOrNull;
    if (territory == null) {
      return AlertDialog(
        title: const Text('Território não encontrado'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      );
    }

    final addresses = ws.territoryAddresses
        .where((a) => a.territoryId == territory.id)
        .toList();
    final polygons = territory.extractPolygons();
    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredAddr = addresses.where((a) {
      if (_onlyDnc && !a.dnc) return false;
      if (q.isEmpty) return true;
      return a.displayTitle.toLowerCase().contains(q) ||
          a.notes.toLowerCase().contains(q) ||
          a.name.toLowerCase().contains(q);
    }).toList();

    final isWide = MediaQuery.of(context).size.width >= 820;
    final centroid = territory.centroidPoint();

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 720),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: const Color(0xFF1B365D),
              child: Row(
                children: [
                  const Icon(Icons.polyline_rounded, color: Colors.white),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Território ${territory.number} · ${territory.locality}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          '${polygons.length} polígono(s) GeoJSON · ${addresses.length} endereço(s) · ${addresses.where((a) => a.dnc).length} DNC (Não Bater)',
                          style: const TextStyle(
                            color: Color(0xFFBFDBFE),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (centroid != null)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                      ),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: const Text('GPS'),
                      onPressed: () => _openExternalCoords(
                        centroid.latitude,
                        centroid.longitude,
                      ),
                    ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: isWide
                  ? Row(
                      children: [
                        Expanded(
                          flex: 5,
                          child: _buildPolygonCanvas(polygons, addresses),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          flex: 4,
                          child: _buildAddressListPane(
                            context,
                            territory,
                            filteredAddr,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        SizedBox(
                          height: 240,
                          child: _buildPolygonCanvas(polygons, addresses),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: _buildAddressListPane(
                            context,
                            territory,
                            filteredAddr,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPolygonCanvas(
    List<List<GeoPointLatLng>> polygons,
    List<HourglassTerritoryAddress> addresses,
  ) {
    final geoPins = addresses
        .where((a) => a.latitude != null && a.longitude != null && !a.hideOnMap)
        .toList();

    if (polygons.isEmpty && geoPins.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Este território ainda não possui divisas GeoJSON nem coordenadas geográficas cadastradas.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return Container(
      color: const Color(0xFF0F172A),
      child: Stack(
        children: [
          InteractiveViewer(
            minScale: 0.8,
            maxScale: 10.0,
            child: CustomPaint(
              painter: _GeoJsonPolygonPainter(
                polygons: polygons,
                addresses: geoPins,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.circle, size: 10, color: Color(0xFF38BDF8)),
                  SizedBox(width: 4),
                  Text(
                    'Divisa',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                  ),
                  SizedBox(width: 10),
                  Icon(Icons.circle, size: 10, color: Color(0xFF22C55E)),
                  SizedBox(width: 4),
                  Text(
                    'Endereço',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                  ),
                  SizedBox(width: 10),
                  Icon(Icons.circle, size: 10, color: Color(0xFFEF4444)),
                  SizedBox(width: 4),
                  Text(
                    'Não Bater (DNC)',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddressListPane(
    BuildContext context,
    HourglassTerritory territory,
    List<HourglassTerritoryAddress> filtered,
  ) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Filtrar endereço ou nota...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('DNC'),
                selected: _onlyDnc,
                onSelected: (v) => setState(() => _onlyDnc = v),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: 'Novo endereço neste território',
                onPressed: () => _showAddAddressDialog(context, territory),
                icon: const Icon(Icons.add_location_alt, size: 18),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('Nenhum endereço listado.'))
              : ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final a = filtered[i];
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundColor: a.dnc
                            ? Colors.redAccent
                            : AppTheme.accentTeal,
                        child: Icon(
                          a.dnc ? Icons.block : Icons.home_outlined,
                          size: 15,
                          color: Colors.white,
                        ),
                      ),
                      title: Text(
                        a.displayTitle,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        [
                          if (a.name.isNotEmpty) a.name,
                          if (a.notes.isNotEmpty) a.notes,
                          if (a.lastWorked != null && a.lastWorked!.isNotEmpty)
                            'Últ. visita: ${a.lastWorked!.split('T').first}',
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Wrap(
                        spacing: 4,
                        children: [
                          if (a.latitude != null && a.longitude != null)
                            IconButton(
                              tooltip: 'Abrir coordenadas',
                              icon: const Icon(
                                Icons.navigation_outlined,
                                size: 18,
                              ),
                              onPressed: () => _openExternalCoords(
                                a.latitude!,
                                a.longitude!,
                              ),
                            ),
                          IconButton(
                            tooltip: a.dnc
                                ? 'Desmarcar Não Bater (DNC)'
                                : 'Marcar como Não Bater (DNC)',
                            icon: Icon(
                              a.dnc ? Icons.block : Icons.check_circle_outline,
                              color: a.dnc ? Colors.redAccent : Colors.grey,
                              size: 20,
                            ),
                            onPressed: () => ref
                                .read(hourglassRepositoryProvider)
                                .toggleAddressDnc(a.id, !a.dnc),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _GeoJsonPolygonPainter extends CustomPainter {
  final List<List<GeoPointLatLng>> polygons;
  final List<HourglassTerritoryAddress> addresses;

  _GeoJsonPolygonPainter({required this.polygons, required this.addresses});

  @override
  void paint(Canvas canvas, Size size) {
    final allPts = <GeoPointLatLng>[
      for (final ring in polygons) ...ring,
      for (final a in addresses) GeoPointLatLng(a.latitude!, a.longitude!),
    ];
    if (allPts.isEmpty) return;

    var minLat = allPts.first.latitude;
    var maxLat = allPts.first.latitude;
    var minLon = allPts.first.longitude;
    var maxLon = allPts.first.longitude;
    for (final p in allPts) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLon = math.min(minLon, p.longitude);
      maxLon = math.max(maxLon, p.longitude);
    }

    final spanLon = math.max(0.0005, maxLon - minLon);
    final spanLat = math.max(0.0005, maxLat - minLat);
    const pad = 28.0;
    final drawW = math.max(10.0, size.width - pad * 2);
    final drawH = math.max(10.0, size.height - pad * 2);
    final scale = math.min(drawW / spanLon, drawH / spanLat);
    final offsetX = (size.width - spanLon * scale) / 2;
    final offsetY = (size.height - spanLat * scale) / 2;

    Offset project(double lat, double lon) {
      final x = offsetX + (lon - minLon) * scale;
      final y = offsetY + (maxLat - lat) * scale;
      return Offset(x, y);
    }

    final fillPaint = Paint()
      ..color = const Color(0xFF0EA5E9).withValues(alpha: 0.20)
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke;

    for (final ring in polygons) {
      if (ring.length < 3) continue;
      final path = Path();
      final first = project(ring.first.latitude, ring.first.longitude);
      path.moveTo(first.dx, first.dy);
      for (var i = 1; i < ring.length; i++) {
        final pt = project(ring[i].latitude, ring[i].longitude);
        path.lineTo(pt.dx, pt.dy);
      }
      path.close();
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, strokePaint);
    }

    final normalPaint = Paint()..color = const Color(0xFF22C55E);
    final dncPaint = Paint()..color = const Color(0xFFEF4444);
    final rimPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    for (final a in addresses) {
      final pt = project(a.latitude!, a.longitude!);
      canvas.drawCircle(pt, 5.2, a.dnc ? dncPaint : normalPaint);
      canvas.drawCircle(pt, 5.2, rimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _GeoJsonPolygonPainter old) =>
      old.polygons != polygons || old.addresses != addresses;
}
