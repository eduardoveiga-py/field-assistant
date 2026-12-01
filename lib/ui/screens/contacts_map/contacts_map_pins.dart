part of '../contacts_map_screen.dart';

extension _ContactsMapPins on _ContactsMapScreenState {
  List<Widget> _buildSelectedPinSheets(bool isDark) {
    return [
      if (_selectedPinLandmark != null)
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: Card(
            elevation: 6,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: _selectedPinLandmark!.color
                                .withValues(alpha: 0.15),
                            child: Icon(
                              _selectedPinLandmark!.icon,
                              color: _selectedPinLandmark!.color,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            _selectedPinLandmark!.name,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () =>
                            _updateState(() => _selectedPinLandmark = null),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: _selectedPinLandmark!.color.withValues(
                        alpha: 0.12,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _selectedPinLandmark!.categoryLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _selectedPinLandmark!.color,
                      ),
                    ),
                  ),
                  if (_selectedPinLandmark!.address != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.location_on,
                          size: 16,
                          color: isDark
                              ? const Color(0xFFCBD5E1)
                              : AppTheme.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _selectedPinLandmark!.address!,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_selectedPinLandmark!.notes != null &&
                      _selectedPinLandmark!.notes!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    MarkdownPreviewText(
                      text: _selectedPinLandmark!.notes!,
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark
                            ? const Color(0xFFCBD5E1)
                            : AppTheme.textMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _selectedPinLandmark!.color,
                          ),
                          icon: const Icon(Icons.directions, size: 16),
                          label: const Text('Rota até esta Referência'),
                          onPressed: () =>
                              _openLandmarkRoute(_selectedPinLandmark!),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.share, size: 16),
                        label: const Text('Compartilhar'),
                        onPressed: () => _shareLandmark(_selectedPinLandmark!),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: AppTheme.alertRed,
                        ),
                        tooltip: 'Excluir marco',
                        onPressed: () async {
                          final mgr = ref.read(landmarkManagerProvider);
                          await mgr.deleteLandmark(_selectedPinLandmark!.id);
                          _updateState(() => _selectedPinLandmark = null);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('btn_navigate_external_landmark'),
                      icon: const Icon(Icons.explore_outlined, size: 16),
                      label: const Text('Navegar (Mapas externos)'),
                      onPressed: () {
                        final lm = _selectedPinLandmark!;
                        final lat = lm.latitude;
                        final lon = lm.longitude;
                        if (lat == null ||
                            lon == null ||
                            (lat == 0.0 && lon == 0.0)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Este marco não possui coordenadas GPS válidas para navegação.',
                              ),
                            ),
                          );
                          return;
                        }
                        ExternalNavigationLauncher.showNavigationSheet(
                          context,
                          lat: lat,
                          lng: lon,
                          label: lm.name,
                          originLat: _userGpsLocation?.latitude,
                          originLng: _userGpsLocation?.longitude,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

      // Painel inferior flutuante ao tocar em um pino de contato
      if (_selectedPinPerson != null)
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: Card(
            elevation: 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _selectedPinPerson!.name,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _getStatusColor(_selectedPinPerson!.status)
                              .withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _selectedPinPerson!.status.toUpperCase(),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _getStatusColor(_selectedPinPerson!.status),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () =>
                            _updateState(() => _selectedPinPerson = null),
                      ),
                    ],
                  ),
                  if (_selectedPinPerson!.address != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.location_on,
                          size: 16,
                          color: isDark
                              ? const Color(0xFFCBD5E1)
                              : AppTheme.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _selectedPinPerson!.address!,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_selectedPinPerson!.preferredSchedule != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule,
                          size: 16,
                          color: isDark
                              ? const Color(0xFFCBD5E1)
                              : AppTheme.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _selectedPinPerson!.preferredSchedule!,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppTheme.accentTeal,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Tooltip(
                          message:
                              _mapEngineAdapter
                                      .capabilities
                                      .supportsOfflineRouting &&
                                  _hasVerifiedRegionalRoutingGraph
                              ? 'Calcular rota offline regional (A*)'
                              : 'Roteamento offline indisponível nesta região',
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.alt_route, size: 16),
                            label: const Text('Rota Offline (A*)'),
                            onPressed: () {
                              final p = _selectedPinPerson!;
                              final lat = p.latitude ?? -3.1022;
                              final lon = p.longitude ?? -67.9397;
                              _showOfflineRouteDialog(
                                destinationName: p.name,
                                destLat: lat,
                                destLon: lon,
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          icon: const Icon(Icons.directions, size: 16),
                          label: const Text('Rota Externa'),
                          onPressed: () =>
                              _openSingleRoute(_selectedPinPerson!),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.person, size: 16),
                        label: const Text('Perfil'),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PersonDetailScreen(
                                personId: _selectedPinPerson!.id,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('btn_navigate_external_contact'),
                      icon: const Icon(Icons.explore_outlined, size: 16),
                      label: const Text('Navegar (Mapas externos)'),
                      onPressed: () {
                        final p = _selectedPinPerson!;
                        final lat = p.latitude;
                        final lon = p.longitude;
                        if (lat == null ||
                            lon == null ||
                            (lat == 0.0 && lon == 0.0)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Este contato não possui coordenadas GPS válidas para navegação.',
                              ),
                            ),
                          );
                          return;
                        }
                        ExternalNavigationLauncher.showNavigationSheet(
                          context,
                          lat: lat,
                          lng: lon,
                          label: p.name,
                          originLat: _userGpsLocation?.latitude,
                          originLng: _userGpsLocation?.longitude,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF059669),
                        side: const BorderSide(color: Color(0xFF059669)),
                      ),
                      icon: const Icon(Icons.share_outlined, size: 16),
                      label: const Text(
                        'Passar Contato para Irmão Responsável (WhatsApp)',
                      ),
                      onPressed: () => PersonHandOffHelper.sendViaWhatsApp(
                        person: _selectedPinPerson!,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ];
  }

  Widget _buildLandmarkPin(
    TerritoryLandmark landmark,
    int index,
    int total, {
    required double originPx,
    required double originPy,
    required double canvasWidth,
    required double canvasHeight,
  }) {
    double x;
    double y;

    final hasGeo =
        landmark.latitude != null &&
        landmark.longitude != null &&
        (landmark.latitude != 0.0 || landmark.longitude != 0.0) &&
        landmark.latitude!.abs() <= 90 &&
        landmark.longitude!.abs() <= 180;
    if (hasGeo) {
      x = _lon2pixelX(landmark.longitude!, _zoom) - originPx;
      y = _lat2pixelY(landmark.latitude!, _zoom) - originPy;
    } else {
      final radius = 120.0 + (index % 3) * 60.0;
      final angle = (index * 2 * math.pi) / (total > 0 ? total : 1);
      x = (canvasWidth / 2) + radius * math.cos(angle);
      y = (canvasHeight / 2) + radius * math.sin(angle);
    }

    final isSelected = _selectedPinLandmark?.id == landmark.id;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Positioned(
      left: x - 60,
      bottom: canvasHeight - y,
      width: 120,
      child: GestureDetector(
        onTap: () {
          _updateState(() {
            _selectedPinLandmark = landmark;
            _selectedPinPerson = null;
          });
        },
        child: ValueListenableBuilder<double>(
          valueListenable: _rotationNotifier,
          builder: (context, rotation, childWidget) {
            if (rotation == 0.0) return childWidget!;
            return Transform.rotate(
              angle: -rotation,
              alignment: Alignment.bottomCenter,
              child: childWidget,
            );
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                constraints: const BoxConstraints(maxWidth: 120),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isSelected
                      ? landmark.color
                      : (isDark ? const Color(0xFF1E293B) : Colors.white),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ],
                  border: Border.all(color: landmark.color, width: 2),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      landmark.icon,
                      size: 14,
                      color: isSelected ? Colors.white : landmark.color,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        landmark.name.split(' ').first,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: isSelected
                              ? Colors.white
                              : (isDark ? Colors.white : AppTheme.textDark),
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                landmark.icon,
                color: landmark.color,
                size: isSelected ? 34 : 26,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMapPin(
    PersonEntry person,
    int index,
    int total, {
    required double originPx,
    required double originPy,
    required double canvasWidth,
    required double canvasHeight,
    TerritoryPinLayer pinLayer = TerritoryPinLayer.interested,
  }) {
    double x;
    double y;

    final hasGeo =
        person.latitude != null &&
        person.longitude != null &&
        (person.latitude != 0.0 || person.longitude != 0.0) &&
        person.latitude!.abs() <= 90 &&
        person.longitude!.abs() <= 180;
    if (hasGeo) {
      x = _lon2pixelX(person.longitude!, _zoom) - originPx;
      y = _lat2pixelY(person.latitude!, _zoom) - originPy;
    } else {
      final radius = 180.0 + (index % 4) * 60.0;
      final angle = (index * 2 * math.pi) / (total > 0 ? total : 1);
      x = (canvasWidth / 2) + radius * math.cos(angle);
      y = (canvasHeight / 2) + radius * math.sin(angle);
    }

    final isHighlighted =
        _highlightPersonId != null && person.id == _highlightPersonId;
    final isSelected = _selectedPinPerson?.id == person.id;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isForeign =
        person.tags.toLowerCase().contains('estrangeiro') ||
        (person.generalNotes ?? '').toLowerCase().contains('idioma') ||
        (person.generalNotes ?? '').toLowerCase().contains('língua') ||
        (person.generalNotes ?? '').toLowerCase().contains('estrangeir');

    final Color pinColor;
    if (isHighlighted) {
      pinColor = const Color(0xFFD97706);
    } else if (isSelected) {
      pinColor = AppTheme.primaryBlue;
    } else if (isForeign) {
      pinColor = const Color(0xFF0284C7);
    } else {
      pinColor = pinLayer.color;
    }

    final IconData pinIcon;
    if (isHighlighted) {
      pinIcon = Icons.stars;
    } else if (isForeign) {
      pinIcon = Icons.public;
    } else {
      pinIcon = pinLayer.icon;
    }

    return Positioned(
      left: x - 70,
      bottom: canvasHeight - y,
      width: 140,
      child: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: () {
          _updateState(() {
            _selectedPinPerson = person;
            _selectedPinLandmark = null;
          });
        },
        child: ValueListenableBuilder<double>(
          valueListenable: _rotationNotifier,
          builder: (context, rotation, childWidget) {
            if (rotation == 0.0) return childWidget!;
            return Transform.rotate(
              angle: -rotation,
              alignment: Alignment.bottomCenter,
              child: childWidget,
            );
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                constraints: BoxConstraints(
                  maxWidth: isHighlighted ? 140 : 110,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: isHighlighted ? 10 : 8,
                  vertical: isHighlighted ? 5 : 4,
                ),
                decoration: BoxDecoration(
                  color: isHighlighted
                      ? const Color(0xFFD97706)
                      : (isSelected
                            ? Colors.black87
                            : (isDark
                                  ? const Color(0xFF1E293B)
                                  : Colors.white)),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    if (isHighlighted)
                      BoxShadow(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.65),
                        blurRadius: 14,
                        spreadRadius: 3,
                      )
                    else
                      const BoxShadow(
                        color: Colors.black26,
                        blurRadius: 4,
                        offset: Offset(0, 2),
                      ),
                  ],
                  border: Border.all(
                    color: isHighlighted ? Colors.white : pinColor,
                    width: isHighlighted ? 2.5 : 2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isHighlighted) ...[
                      const Icon(
                        Icons.star,
                        color: Colors.amberAccent,
                        size: 13,
                      ),
                      const SizedBox(width: 4),
                    ] else if (isForeign) ...[
                      const Text('🌐', style: TextStyle(fontSize: 12)),
                      const SizedBox(width: 4),
                    ] else if (pinLayer == TerritoryPinLayer.forgottenZone) ...[
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFDC2626),
                        size: 13,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        person.name.split(' ').first,
                        style: TextStyle(
                          fontSize: isHighlighted ? 12 : 11,
                          fontWeight: FontWeight.bold,
                          color: (isHighlighted || isSelected)
                              ? Colors.white
                              : (isDark ? Colors.white : AppTheme.textDark),
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                pinIcon,
                color: isHighlighted ? const Color(0xFFD97706) : pinColor,
                size: isHighlighted ? 44 : (isSelected ? 38 : 30),
                shadows: isHighlighted
                    ? [Shadow(color: Colors.amber.shade300, blurRadius: 12)]
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
