part of '../contacts_map_screen.dart';

extension _ContactsMapNavigationAndGps on _ContactsMapScreenState {
  Future<void> _openSingleRoute(
    dynamic target, [
    double? destLat,
    double? destLon,
  ]) async {
    double? lat = destLat;
    double? lon = destLon;
    String name = '';
    if (target is PersonEntry) {
      lat = target.latitude;
      lon = target.longitude;
      name = target.address ?? target.name;
    } else if (target is String) {
      name = target;
    }
    final query = (lat != null && lon != null && (lat != 0.0 || lon != 0.0))
        ? '$lat,$lon'
        : Uri.encodeComponent(name);
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$query',
    );
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openLandmarkRoute(TerritoryLandmark landmark) async {
    final query =
        (landmark.latitude != null &&
            landmark.longitude != null &&
            landmark.latitude != 0.0)
        ? '${landmark.latitude},${landmark.longitude}'
        : Uri.encodeComponent(landmark.address ?? landmark.name);
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$query',
    );
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openMultiContactRoute(List<PersonEntry> contacts) async {
    final validContacts = contacts
        .where(
          (c) =>
              (c.address != null && c.address!.trim().isNotEmpty) ||
              (c.latitude != null &&
                  c.longitude != null &&
                  (c.latitude != 0.0 || c.longitude != 0.0)),
        )
        .toList();
    if (validContacts.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Nenhum contato com endereço cadastrado para traçar rota.',
            ),
          ),
        );
      }
      return;
    }

    if (validContacts.length == 1) {
      await _openSingleRoute(validContacts.first);
      return;
    }

    // Filtra pontos distantes (> 60km) calculados em relação à mediana do agrupamento do território
    final validLats = <double>[];
    final validLngs = <double>[];
    for (final c in validContacts) {
      if (c.latitude != null &&
          c.longitude != null &&
          (c.latitude != 0.0 || c.longitude != 0.0) &&
          c.latitude!.abs() <= 90 &&
          c.longitude!.abs() <= 180) {
        validLats.add(c.latitude!);
        validLngs.add(c.longitude!);
      }
    }

    final nearbyContacts = <PersonEntry>[];
    if (validLats.isNotEmpty) {
      validLats.sort();
      validLngs.sort();
      final medianLat = validLats[validLats.length ~/ 2];
      final medianLng = validLngs[validLngs.length ~/ 2];

      for (final c in validContacts) {
        if (c.latitude != null &&
            c.longitude != null &&
            (c.latitude != 0.0 || c.longitude != 0.0)) {
          final dist = _calculateDistanceKm(
            medianLat,
            medianLng,
            c.latitude!,
            c.longitude!,
          );
          if (dist <= 60.0) {
            nearbyContacts.add(c);
          }
        } else {
          nearbyContacts.add(c);
        }
      }
    } else {
      nearbyContacts.addAll(validContacts);
    }

    if (nearbyContacts.isEmpty) nearbyContacts.addAll(validContacts);

    if (nearbyContacts.length == 1) {
      await _openSingleRoute(nearbyContacts.first);
      return;
    }

    if (nearbyContacts.length < validContacts.length && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Rota traçada apenas para os ${nearbyContacts.length} contatos próximos do território.',
          ),
        ),
      );
    }

    final effectiveContacts = nearbyContacts.length > 10
        ? nearbyContacts.take(10).toList()
        : nearbyContacts;
    if (nearbyContacts.length > 10 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Enviando os primeiros 10 contatos de ${nearbyContacts.length} ao Google Maps; a ordem não foi otimizada.',
          ),
        ),
      );
    }

    final dest = effectiveContacts.last;
    final destQuery =
        (dest.latitude != null &&
            dest.longitude != null &&
            (dest.latitude != 0.0 || dest.longitude != 0.0))
        ? '${dest.latitude},${dest.longitude}'
        : Uri.encodeComponent(dest.address ?? dest.name);

    final waypointsList = effectiveContacts
        .sublist(0, effectiveContacts.length - 1)
        .map((c) {
          return (c.latitude != null &&
                  c.longitude != null &&
                  (c.latitude != 0.0 || c.longitude != 0.0))
              ? '${c.latitude},${c.longitude}'
              : Uri.encodeComponent(c.address ?? c.name);
        })
        .where((w) => w.isNotEmpty)
        .toList();

    final waypointsParam = waypointsList.isNotEmpty
        ? '&waypoints=${waypointsList.join("|")}'
        : '';
    final uri = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=$destQuery$waypointsParam',
    );
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  // Abre o Google Maps padrão com a visualização do mapa/localizações (NÃO rota de carro)
  Future<void> _openStandardGoogleMaps(
    List<PersonEntry> contacts, [
    List<TerritoryLandmark>? landmarks,
  ]) async {
    final validLats = <double>[];
    final validLngs = <double>[];

    for (final c in contacts) {
      if (c.latitude != null &&
          c.longitude != null &&
          (c.latitude != 0.0 || c.longitude != 0.0) &&
          c.latitude!.abs() <= 90 &&
          c.longitude!.abs() <= 180) {
        validLats.add(c.latitude!);
        validLngs.add(c.longitude!);
      }
    }
    if (landmarks != null) {
      for (final l in landmarks) {
        if (l.latitude != null &&
            l.longitude != null &&
            (l.latitude != 0.0 || l.longitude != 0.0) &&
            l.latitude!.abs() <= 90 &&
            l.longitude!.abs() <= 180) {
          validLats.add(l.latitude!);
          validLngs.add(l.longitude!);
        }
      }
    }

    if (validLats.isNotEmpty) {
      validLats.sort();
      validLngs.sort();
      final medianLat = validLats[validLats.length ~/ 2];
      final medianLng = validLngs[validLngs.length ~/ 2];

      // Abre o Google Maps visualizando o ponto central do território
      final uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=$medianLat,$medianLng',
      );
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }

    for (final c in contacts) {
      if (c.address != null && c.address!.trim().isNotEmpty) {
        final query = Uri.encodeComponent(c.address!);
        final uri = Uri.parse(
          'https://www.google.com/maps/search/?api=1&query=$query',
        );
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          return;
        }
      }
    }

    final defaultUri = Uri.parse('https://www.google.com/maps');
    if (await canLaunchUrl(defaultUri)) {
      await launchUrl(defaultUri, mode: LaunchMode.externalApplication);
    }
  }

  String _extractNeighborhood(String? address) {
    if (address == null || address.trim().isEmpty) return 'Sem Bairro Definido';
    final parts = address.split(RegExp(r'[-–,]'));
    for (final part in parts) {
      final trimmed = part.trim();
      if (trimmed.toLowerCase().startsWith('bairro') ||
          trimmed.toLowerCase().startsWith('jd') ||
          trimmed.toLowerCase().startsWith('jardim') ||
          trimmed.toLowerCase().startsWith('centro')) {
        return trimmed;
      }
    }
    if (parts.length >= 2) {
      final candidate = parts[1].trim();
      if (candidate.isNotEmpty && !RegExp(r'^\d+$').hasMatch(candidate)) {
        return candidate;
      }
    }
    return 'Geral';
  }

  static const String _kvLastKnownUserLat = 'last_known_user_lat';
  static const String _kvLastKnownUserLng = 'last_known_user_lng';

  Future<GeoCoordinates?> _loadCachedLocation() async {
    try {
      final db = ref.read(databaseProvider);
      final rows =
          await (db.select(db.appKvStore)..where(
                (t) => t.key.isIn([_kvLastKnownUserLat, _kvLastKnownUserLng]),
              ))
              .get();
      String? latStr;
      String? lngStr;
      for (final r in rows) {
        if (r.key == _kvLastKnownUserLat) latStr = r.value;
        if (r.key == _kvLastKnownUserLng) lngStr = r.value;
      }
      if (latStr != null && lngStr != null) {
        final lat = double.tryParse(latStr);
        final lng = double.tryParse(lngStr);
        if (lat != null &&
            lng != null &&
            lat.isFinite &&
            lng.isFinite &&
            lat.abs() <= 90 &&
            lng.abs() <= 180 &&
            (lat != 0.0 || lng != 0.0)) {
          return (latitude: lat, longitude: lng);
        }
      }
    } catch (e, st) {
      AppLogger.warning(
        'Erro ao ler coordenadas em cache no AppKvStore',
        e,
        st,
      );
    }
    return null;
  }

  Future<void> _saveLastKnownLocation(double lat, double lng) async {
    if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
      return;
    }
    try {
      final db = ref.read(databaseProvider);
      final now = drift.Value(DateTime.now().toUtc());
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: _kvLastKnownUserLat,
              value: lat.toString(),
              updatedAt: now,
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: _kvLastKnownUserLng,
              value: lng.toString(),
              updatedAt: now,
            ),
          );
    } catch (e, st) {
      AppLogger.warning(
        'Erro ao persistir localização GPS no AppKvStore',
        e,
        st,
      );
    }
  }

  void _updateCameraToCoordinates(double lat, double lng) {
    if (!mounted) return;
    final size = _lastConstraintsSize;
    final hasValidLayout = size != null && size.width > 0 && size.height > 0;
    _updateState(() {
      _activeCenterLat = lat;
      _activeCenterLng = lng;
      if (!hasValidLayout) {
        _hasAppliedInitialMatrix = false;
      }
    });
    try {
      final bearing = _rotationNotifier.value * (180.0 / math.pi);
      _mapEngineAdapter.moveCamera(
        MapViewportState(
          latitude: lat,
          longitude: lng,
          zoom: _zoom.toDouble(),
          bearingDegrees: bearing,
        ),
      );
      if (_activeNativeProvider != NativeMapProviderKind.none) {
        unawaited(
          _nativeMapController.moveCamera(
            lat,
            lng,
            zoom: _zoom.toDouble(),
            bearing: bearing,
          ),
        );
      }
    } catch (_) {}

    if (hasValidLayout) {
      _centerOnCoords(
        lat,
        lng,
        size.width,
        size.height,
        gridHalfSize: _lastGridHalfSize,
      );
    }
  }

  void _initGpsCameraPosition() {
    _loadCachedLocation()
        .then((cached) {
          if (!mounted || _highlightPersonId != null) return;
          if (cached != null) {
            _updateCameraToCoordinates(cached.latitude, cached.longitude);
          }
          _fetchCurrentLocationAndUpdateCamera(
            hasCachedFallback: cached != null,
          );
        })
        .catchError((Object e, StackTrace st) {
          AppLogger.warning('Falha ao carregar cache de localização', e, st);
          if (mounted && _highlightPersonId == null) {
            _fetchCurrentLocationAndUpdateCamera(hasCachedFallback: false);
          }
        });
  }

  String _friendlyStartupGpsBanner(GeolocationStatus status) {
    if (status == GeolocationStatus.permissionDenied) {
      return 'Localização aguardando autorização do navegador.';
    }
    return 'Não foi possível centralizar no GPS automaticamente.';
  }

  Future<void> _fetchCurrentLocationAndUpdateCamera({
    bool hasCachedFallback = false,
  }) async {
    try {
      final result = await GeolocationHelper.getCurrentLocationWithStatus();
      if (!mounted || _highlightPersonId != null) return;
      final pos = result.coordinates;
      if (result.isSuccess && pos != null) {
        _updateState(() {
          _userGpsLocation = pos;
          _gpsStartupBanner = null;
        });
        _updateCameraToCoordinates(pos.latitude, pos.longitude);
        unawaited(_saveLastKnownLocation(pos.latitude, pos.longitude));
      } else {
        AppLogger.warning(
          'GPS indisponível ao abrir mapa (${result.status}): ${result.userMessage}',
        );
        if (!hasCachedFallback && mounted) {
          _updateState(() {
            _gpsStartupBanner = _friendlyStartupGpsBanner(result.status);
          });
        }
      }
    } catch (e, st) {
      AppLogger.warning('GPS atual indisponível no startup: $e', e, st);
    }
  }

  Future<void> _locateUserWithFeedback(BuildContext ctx) async {
    if (_isLocatingUser) return;
    final messenger = ScaffoldMessenger.of(ctx);
    final warningColor = Colors.orange.shade800;
    _updateState(() => _isLocatingUser = true);
    final result = await GeolocationHelper.getCurrentLocationWithStatus();
    if (!mounted) return;
    final loc = result.coordinates;
    if (result.isSuccess && loc != null) {
      _updateState(() {
        _userGpsLocation = loc;
        _gpsStartupBanner = null;
        _isLocatingUser = false;
      });
      unawaited(_saveLastKnownLocation(loc.latitude, loc.longitude));
      _updateCameraToCoordinates(loc.latitude, loc.longitude);
    } else {
      _updateState(() {
        _isLocatingUser = false;
        _gpsStartupBanner = _friendlyStartupGpsBanner(result.status);
      });
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${result.userMessage} O mapa permaneceu na posição anterior.',
            ),
            backgroundColor: warningColor,
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: 'Ajustes',
              textColor: Colors.white,
              onPressed: () => GeolocationHelper.openAppSettings(),
            ),
          ),
        );
    }
  }

  void _centerMapOnCoordinates(double lat, double lng) {
    _updateCameraToCoordinates(lat, lng);
  }

  void _showOfflineSearchModal(BuildContext context) {
    OfflineSearchModal.show(
      context,
      db: ref.read(databaseProvider),
      onSelectResult: (result) {
        if (result.hasCoordinates) {
          _centerMapOnCoordinates(result.latitude!, result.longitude!);
        }
        if (result.type == LocalResultType.contact) {
          final contacts = ref.read(peopleStreamProvider).value ?? [];
          for (final c in contacts) {
            if (c.id == result.id) {
              _updateState(() {
                _selectedPinPerson = c;
              });
              break;
            }
          }
        } else if (result.type == LocalResultType.landmark) {
          final landmarks = ref.read(landmarksStreamProvider).value ?? [];
          for (final lm in landmarks) {
            if (lm.id == result.id) {
              _updateState(() {
                _selectedPinLandmark = lm;
              });
              break;
            }
          }
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Localizado: ${result.title}'),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      },
    );
  }

  void _showOfflineRouteDialog({
    required String destinationName,
    required double destLat,
    required double destLon,
  }) {
    final supportsOfflineRouting =
        _mapEngineAdapter.capabilities.supportsOfflineRouting;
    final hasVerifiedGraph = _hasVerifiedRegionalRoutingGraph;

    if (!supportsOfflineRouting || !hasVerifiedGraph) {
      showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.alt_route, color: AppTheme.primaryTeal),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Roteamento Offline',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'O roteamento offline não está disponível para esta região. '
                'Nenhum grafo viário regional verificado foi carregado neste dispositivo.',
                style: TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 12),
              Text(
                'Destino: $destinationName',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                'Coordenadas: ${destLat.toStringAsFixed(4)}, ${destLon.toStringAsFixed(4)}',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              const Text(
                'Deseja abrir o trajeto no aplicativo de mapas externo?',
                style: TextStyle(fontSize: 13),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Fechar'),
            ),
            ElevatedButton.icon(
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Abrir no Mapa Externo'),
              onPressed: () {
                Navigator.pop(dialogCtx);
                _openSingleRoute(destinationName, destLat, destLon);
              },
            ),
          ],
        ),
      );
      return;
    }

    final engine = _verifiedRegionalRoutingEngine!;
    final originLat = _activeCenterLat ?? -3.1022;
    final originLon = _activeCenterLng ?? -67.9397;

    final walkRoute = engine.findRouteBetweenCoordinates(
      startLat: originLat,
      startLon: originLon,
      goalLat: destLat,
      goalLon: destLon,
      mode: RoutingMode.walking,
    );

    final driveRoute = engine.findRouteBetweenCoordinates(
      startLat: originLat,
      startLon: originLon,
      goalLat: destLat,
      goalLon: destLon,
      mode: RoutingMode.driving,
    );

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.alt_route, color: AppTheme.primaryTeal),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Rota Offline (A*): $destinationName',
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (walkRoute.isSuccess) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.directions_walk,
                    color: AppTheme.primaryTeal,
                  ),
                  title: const Text('A pé (1.25 m/s)'),
                  subtitle: Text(walkRoute.formattedSummary),
                ),
              ],
              if (driveRoute.isSuccess) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.directions_car, color: Colors.blue),
                  title: const Text('Carro / Moto'),
                  subtitle: Text(driveRoute.formattedSummary),
                ),
              ],
              if (!walkRoute.isSuccess && !driveRoute.isSuccess)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    walkRoute.errorMessage ??
                        'Não foi possível encontrar rota offline segura.',
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              if (walkRoute.isSuccess || driveRoute.isSuccess) ...[
                const Divider(),
                const Text(
                  'Etapas do trajeto offline:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                ...((walkRoute.isSuccess ? walkRoute.steps : driveRoute.steps).map(
                  (step) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          step.isFerryCrossing
                              ? Icons.directions_boat
                              : Icons.turn_right,
                          size: 16,
                          color: step.isFerryCrossing
                              ? Colors.blue
                              : Colors.grey,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${step.instruction} (${step.distanceMeters.round()} m)',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                )),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Abrir no Mapa Externo'),
            onPressed: () {
              Navigator.pop(context);
              _openSingleRoute(destinationName, destLat, destLon);
            },
          ),
        ],
      ),
    );
  }

  void _showMapLayerStylesModal(BuildContext context) {
    showMapLayerAndEngineSheet(
      context: context,
      currentPreference: _enginePreference,
      activeEngineName: _activeDisplayEngineName,
      activeVectorPackageId: _activeVectorPackageId,
      isEngineOverridden: widget.mapEngineAdapter != null,
      nativeFallbackReason: _nativeFallbackReason,
      onPreferenceChanged: (pref) {
        if (!mounted || pref == _enginePreference) return;
        _updateState(() {
          _enginePreference = pref;
          _configureMapEngine(disposePrevious: true);
        });
        unawaited(_persistEnginePreference(pref));
      },
      onLayerStyleChanged: (style) {
        TileCacheService.instance.setLayerStyle(style);
        if (mounted) _updateState(() {});
      },
    );
  }
}
