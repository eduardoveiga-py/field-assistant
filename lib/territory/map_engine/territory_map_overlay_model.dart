import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../database/app_database.dart';
import '../landmark_manager.dart';
import '../sector_manager.dart';
import '../territory_coverage_engine.dart';
import 'map_engine_selector.dart';

/// Coordenada geográfica imutável independente de SDK de mapas.
class TerritoryGeoPoint {
  final double latitude;
  final double longitude;

  const TerritoryGeoPoint({required this.latitude, required this.longitude});
}

/// Dados projetados de um pino de contato para qualquer motor cartográfico
/// (Raster, MapLibre, Apple Maps ou Google Maps).
class TerritoryContactPinOverlay {
  final String id;
  final String title;
  final String subtitle;
  final double latitude;
  final double longitude;
  final TerritoryPinLayer layer;
  final Color color;
  final double hueDegrees;
  final bool isHighlighted;
  final bool isSelected;
  final bool isForeign;
  final bool isForgottenZone;

  const TerritoryContactPinOverlay({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.latitude,
    required this.longitude,
    required this.layer,
    required this.color,
    required this.hueDegrees,
    required this.isHighlighted,
    required this.isSelected,
    required this.isForeign,
    required this.isForgottenZone,
  });
}

/// Dados projetados de um marco de referência territorial.
class TerritoryLandmarkPinOverlay {
  final String id;
  final String name;
  final String categoryLabel;
  final double latitude;
  final double longitude;
  final Color color;
  final double hueDegrees;
  final bool isSelected;

  const TerritoryLandmarkPinOverlay({
    required this.id,
    required this.name,
    required this.categoryLabel,
    required this.latitude,
    required this.longitude,
    required this.color,
    required this.hueDegrees,
    required this.isSelected,
  });
}

/// Halo de destaque para zonas esquecidas (>90 dias sem visita).
class TerritoryCircleHaloOverlay {
  final String id;
  final double latitude;
  final double longitude;
  final double radiusMeters;
  final Color fillColor;
  final Color strokeColor;
  final int strokeWidth;

  const TerritoryCircleHaloOverlay({
    required this.id,
    required this.latitude,
    required this.longitude,
    this.radiusMeters = 48.0,
    this.fillColor = const Color(0x2EDC2626),
    this.strokeColor = const Color(0x73DC2626),
    this.strokeWidth = 2,
  });
}

/// Polígono de setor territorial (convex hull ou envelope seguro).
class TerritorySectorPolygonOverlay {
  final String id;
  final String name;
  final List<TerritoryGeoPoint> ring;
  final Color strokeColor;
  final Color fillColor;

  const TerritorySectorPolygonOverlay({
    required this.id,
    required this.name,
    required this.ring,
    required this.strokeColor,
    required this.fillColor,
  });
}

/// Traçado de rota sobreposto no mapa (ex.: rota offline calculada em A*).
class TerritoryRoutePolylineOverlay {
  final String id;
  final List<TerritoryGeoPoint> points;
  final Color color;
  final int width;

  const TerritoryRoutePolylineOverlay({
    required this.id,
    required this.points,
    this.color = AppTheme.accentTeal,
    this.width = 5,
  });
}

/// Modelo unificado e independente de SDK para garantir paridade visual e
/// funcional de todas as marcações (pinos coloridos, zonas esquecidas >90 dias,
/// marcos, setores e rotas) em qualquer motor de mapa.
class TerritoryMapOverlayModel {
  final List<TerritoryContactPinOverlay> contactPins;
  final List<TerritoryLandmarkPinOverlay> landmarkPins;
  final List<TerritoryCircleHaloOverlay> forgottenHalos;
  final List<TerritorySectorPolygonOverlay> sectorPolygons;
  final List<TerritoryRoutePolylineOverlay> routePolylines;
  final TerritoryGeoPoint? userGpsLocation;
  final int contactsWithoutCoordinatesCount;

  const TerritoryMapOverlayModel({
    required this.contactPins,
    required this.landmarkPins,
    required this.forgottenHalos,
    required this.sectorPolygons,
    required this.routePolylines,
    required this.userGpsLocation,
    required this.contactsWithoutCoordinatesCount,
  });

  static bool hasValidCoordinates(double? lat, double? lng) {
    return lat != null &&
        lng != null &&
        (lat != 0.0 || lng != 0.0) &&
        lat.abs() <= 90 &&
        lng.abs() <= 180;
  }

  static bool isForeignContact(PersonEntry person) {
    final tags = person.tags.toLowerCase();
    final notes = (person.generalNotes ?? '').toLowerCase();
    return tags.contains('estrangeiro') ||
        notes.contains('idioma') ||
        notes.contains('língua') ||
        notes.contains('estrangeir');
  }

  /// Converte [Color] para matiz HSV `[0, 360)` usado nos marcadores padrão.
  static double colorToHueDegrees(Color color) {
    final hsv = HSVColor.fromColor(color);
    return hsv.hue.clamp(0.0, 359.9);
  }

  static Color parseHexColor(
    String hex, {
    Color fallback = AppTheme.primaryBlue,
  }) {
    final normalized = hex.trim().replaceFirst('#', '');
    if (normalized.length == 6) {
      final parsed = int.tryParse('FF$normalized', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (normalized.length == 8) {
      final parsed = int.tryParse(normalized, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return fallback;
  }

  /// Constrói o modelo agnóstico completo a partir do estado atual do mapa.
  factory TerritoryMapOverlayModel.fromMapState({
    required List<PersonEntry> orderedContacts,
    required Map<String, TerritoryPinLayer> pinLayers,
    required List<TerritoryLandmark> landmarks,
    required List<TerritorySector> sectors,
    required bool showLandmarks,
    String? highlightPersonId,
    String? selectedPersonId,
    String? selectedLandmarkId,
    ({double latitude, double longitude})? userGpsLocation,
    List<TerritoryGeoPoint> activeRoutePoints = const [],
  }) {
    final contactPins = <TerritoryContactPinOverlay>[];
    final forgottenHalos = <TerritoryCircleHaloOverlay>[];
    var missingCoords = 0;

    for (final person in orderedContacts) {
      if (!hasValidCoordinates(person.latitude, person.longitude)) {
        missingCoords++;
        continue;
      }
      final lat = person.latitude!;
      final lng = person.longitude!;
      final layer = pinLayers[person.id] ?? TerritoryPinLayer.interested;
      final isHighlighted =
          highlightPersonId != null && person.id == highlightPersonId;
      final isSelected =
          selectedPersonId != null && person.id == selectedPersonId;
      final isForeign = isForeignContact(person);
      final isForgotten = layer == TerritoryPinLayer.forgottenZone;

      final Color pinColor;
      if (isHighlighted) {
        pinColor = const Color(0xFFD97706);
      } else if (isSelected) {
        pinColor = AppTheme.primaryBlue;
      } else if (isForeign) {
        pinColor = const Color(0xFF0284C7);
      } else {
        pinColor = layer.color;
      }

      final addr = (person.address ?? '').trim();
      final statusTag = isForeign
          ? 'Estrangeiro • ${layer.label}'
          : layer.label;
      final snippet = addr.isNotEmpty ? '$statusTag • $addr' : statusTag;

      contactPins.add(
        TerritoryContactPinOverlay(
          id: person.id,
          title: person.name,
          subtitle: snippet,
          latitude: lat,
          longitude: lng,
          layer: layer,
          color: pinColor,
          hueDegrees: colorToHueDegrees(pinColor),
          isHighlighted: isHighlighted,
          isSelected: isSelected,
          isForeign: isForeign,
          isForgottenZone: isForgotten,
        ),
      );

      if (isForgotten) {
        forgottenHalos.add(
          TerritoryCircleHaloOverlay(
            id: 'forgotten_halo_${person.id}',
            latitude: lat,
            longitude: lng,
          ),
        );
      }
    }

    final landmarkPins = <TerritoryLandmarkPinOverlay>[];
    if (showLandmarks) {
      for (final lm in landmarks) {
        if (!hasValidCoordinates(lm.latitude, lm.longitude)) continue;
        final isSelected =
            selectedLandmarkId != null && lm.id == selectedLandmarkId;
        landmarkPins.add(
          TerritoryLandmarkPinOverlay(
            id: lm.id,
            name: lm.name,
            categoryLabel: lm.categoryLabel,
            latitude: lm.latitude!,
            longitude: lm.longitude!,
            color: lm.color,
            hueDegrees: colorToHueDegrees(lm.color),
            isSelected: isSelected,
          ),
        );
      }
    }

    final rawSectors = MapEngineSelector.buildSectorOverlayMaps(
      sectors: sectors,
      contacts: orderedContacts,
    );
    final sectorPolygons = <TerritorySectorPolygonOverlay>[];
    for (final raw in rawSectors) {
      final id = raw['id']?.toString() ?? '';
      final name = raw['name']?.toString() ?? 'Setor';
      final colorHex = raw['color']?.toString() ?? '#2563eb';
      final coords = raw['coordinates'];
      if (id.isEmpty || coords is! List || coords.isEmpty) continue;
      final outer = coords.first;
      if (outer is! List || outer.length < 3) continue;
      final ring = <TerritoryGeoPoint>[];
      for (final pt in outer) {
        if (pt is List && pt.length >= 2) {
          final lng = (pt[0] as num).toDouble();
          final lat = (pt[1] as num).toDouble();
          ring.add(TerritoryGeoPoint(latitude: lat, longitude: lng));
        }
      }
      if (ring.length < 3) continue;
      final strokeColor = parseHexColor(colorHex);
      sectorPolygons.add(
        TerritorySectorPolygonOverlay(
          id: id,
          name: name,
          ring: ring,
          strokeColor: strokeColor,
          fillColor: strokeColor.withValues(alpha: 0.16),
        ),
      );
    }

    final routePolylines = <TerritoryRoutePolylineOverlay>[
      if (activeRoutePoints.length >= 2)
        TerritoryRoutePolylineOverlay(
          id: 'active_territory_route',
          points: activeRoutePoints,
        ),
    ];

    return TerritoryMapOverlayModel(
      contactPins: contactPins,
      landmarkPins: landmarkPins,
      forgottenHalos: forgottenHalos,
      sectorPolygons: sectorPolygons,
      routePolylines: routePolylines,
      userGpsLocation: userGpsLocation != null
          ? TerritoryGeoPoint(
              latitude: userGpsLocation.latitude,
              longitude: userGpsLocation.longitude,
            )
          : null,
      contactsWithoutCoordinatesCount: missingCoords,
    );
  }
}
