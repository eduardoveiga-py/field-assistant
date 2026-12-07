import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import 'hourglass_publications.dart';

/// Especificação de uma capa padrão embutida offline no aplicativo.
class HourglassBuiltInCoverSpec {
  final String key;
  final String assetPath;
  final String? defaultPubId;
  final String code;
  final String orderCode;
  final String reportName;
  final String fullName;
  final String categoryId;
  final String language;
  final String bibleRef;

  const HourglassBuiltInCoverSpec({
    required this.key,
    required this.assetPath,
    this.defaultPubId,
    required this.code,
    required this.orderCode,
    required this.reportName,
    required this.fullName,
    required this.categoryId,
    this.language = 'Ticuna',
    this.bibleRef = '',
  });
}

/// Banco offline de miniaturas oficiais (capas reduzidas para exibição em UI, S-28 e Inventário).
class HourglassPublicationCovers {
  HourglassPublicationCovers._();

  static const String jwHubLogoKey = '__jw_hub_logo__';
  static const String jwHubLogoAssetPath =
      'assets/publications/covers/jw_hub_logo.png';

  static Future<Uint8List?> loadDefaultJwHubLogoBytes() =>
      loadBytes(jwHubLogoAssetPath);

  static const List<HourglassBuiltInCoverSpec> specs = [
    HourglassBuiltInCoverSpec(
      key: 'tsfr',
      assetPath: 'assets/publications/covers/pub_tsfr.jpg',
      defaultPubId: 'pub_tsfr',
      code: 'T-sfr',
      orderCode: 'T-sfr-TCN',
      reportName: '(T-sfr) Sofrimento [folheto]',
      fullName: 'A Dor e a Tristeza Vão Acabar Algum Dia? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Apocalipse 21:4',
    ),
    HourglassBuiltInCoverSpec(
      key: 'tfam',
      assetPath: 'assets/publications/covers/pub_tfam.jpg',
      defaultPubId: 'pub_tfam',
      code: 'T-fam',
      orderCode: 'T-fam-TCN',
      reportName: '(T-fam) Família [folheto]',
      fullName: 'Como Ter uma Família Feliz? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Efésios 5:33',
    ),
    HourglassBuiltInCoverSpec(
      key: 'tdth',
      assetPath: 'assets/publications/covers/pub_tdth.jpg',
      defaultPubId: 'pub_tdth',
      code: 'T-dth',
      orderCode: 'T-dth-TCN',
      reportName: '(T-dth) Morte [folheto]',
      fullName: 'Será Que as Pessoas Que Amamos Voltarão a Viver? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'João 5:28, 29',
    ),
    HourglassBuiltInCoverSpec(
      key: 'lffi',
      assetPath: 'assets/publications/covers/pub_lffi.jpg',
      defaultPubId: 'pub_lffi',
      code: 'lffi',
      orderCode: 'lffi-TCN',
      reportName: '(lffi) Seja Feliz para Sempre! (brochura)',
      fullName: 'Seja Feliz para Sempre! — Comece a Aprender sobre a Bíblia',
      categoryId: 'brochures',
    ),
    HourglassBuiltInCoverSpec(
      key: 'g19_2',
      assetPath: 'assets/publications/covers/pub_g19_2.jpg',
      defaultPubId: 'pub_g19_2',
      code: 'g19.2',
      orderCode: 'g19.2-TCN',
      reportName: '(g19.2) Despertai!',
      fullName: 'Despertai! Nº 2 de 2019 — Seis Valores para os Filhos',
      categoryId: 'magazines',
    ),
    HourglassBuiltInCoverSpec(
      key: 'wp21_2',
      assetPath: 'assets/publications/covers/pub_wp21_2.jpg',
      defaultPubId: 'pub_wp21_2',
      code: 'wp21.2',
      orderCode: 'wp21.2-TCN',
      reportName: '(wp21.2) A Sentinela (público)',
      fullName:
          'A Sentinela (público) Nº 2 de 2021 — Um Mundo Melhor Está Próximo',
      categoryId: 'magazines',
    ),
    // Capas adicionais prontas para folhetos / pedidos pendentes (ex.: T-pry-TCN)
    HourglassBuiltInCoverSpec(
      key: 'tpry',
      assetPath: 'assets/publications/covers/tract_t_pry.jpg',
      code: 'T-pry',
      orderCode: 'T-pry-TCN',
      reportName: '(T-pry) Oração [folheto]',
      fullName: 'Alguém Ouve Nossas Orações? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Salmo 65:2',
    ),
    HourglassBuiltInCoverSpec(
      key: 'tfut',
      assetPath: 'assets/publications/covers/tract_t_fut.jpg',
      code: 'T-fut',
      orderCode: 'T-fut-TCN',
      reportName: '(T-fut) Futuro [folheto]',
      fullName: 'Como Vai Ser o Futuro? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Salmo 37:10, 11',
    ),
    HourglassBuiltInCoverSpec(
      key: 'trel',
      assetPath: 'assets/publications/covers/tract_t_rel.jpg',
      code: 'T-rel',
      orderCode: 'T-rel-TCN',
      reportName: '(T-rel) Religiões [folheto]',
      fullName: 'Será Que Todas as Religiões Agradam a Deus? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Mateus 7:14',
    ),
    HourglassBuiltInCoverSpec(
      key: 'tpar',
      assetPath: 'assets/publications/covers/tract_t_earth.jpg',
      code: 'T-par',
      orderCode: 'T-par-TCN',
      reportName: '(T-par) Terra Para Sempre [folheto]',
      fullName: 'Viveremos Para Sempre na Terra? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Salmo 37:29',
    ),
    HourglassBuiltInCoverSpec(
      key: 'tgld',
      assetPath: 'assets/publications/covers/tract_t_gld.jpg',
      code: 'T-nbr',
      orderCode: 'T-nbr-TCN',
      reportName: '(T-nbr) Ensinos de Jesus [folheto]',
      fullName: 'Como os Ensinos de Jesus Ajudam as Pessoas? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Mateus 7:12',
    ),
    HourglassBuiltInCoverSpec(
      key: 'tgod',
      assetPath: 'assets/publications/covers/tract_t_god.jpg',
      code: 'T-god',
      orderCode: 'T-god-TCN',
      reportName: '(T-god) Verdadeiro Deus [folheto]',
      fullName: 'Quem É o Deus Verdadeiro? [Folheto]',
      categoryId: 'tracts',
      bibleRef: 'Jeremias 10:10',
    ),
  ];

  static final Map<String, Uint8List> _bytesCache = {};
  static final Map<String, String> _base64Cache = {};

  static String _normCode(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.endsWith('-tcn')
        ? lower.substring(0, lower.length - 4)
        : lower;
  }

  /// Correspondência de uma publicação cadastrada com o catálogo de capas embutidas.
  static HourglassBuiltInCoverSpec? matchSpecForItem(
    HourglassPublicationItem item,
  ) {
    if (item.isOutros) return null;
    final codeNorm = _normCode(item.code);
    final orderNorm = _normCode(item.orderCode);
    for (final s in specs) {
      if (s.defaultPubId != null && item.id == s.defaultPubId) {
        return s;
      }
      final specNorm = _normCode(s.code);
      if (codeNorm == specNorm || orderNorm == specNorm) {
        return s;
      }
    }
    return null;
  }

  static Future<Uint8List?> loadBytes(String assetPath) async {
    final cached = _bytesCache[assetPath];
    if (cached != null) return cached;
    try {
      final bd = await rootBundle.load(assetPath);
      final bytes = bd.buffer.asUint8List();
      if (bytes.isEmpty) return null;
      _bytesCache[assetPath] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> loadBase64(String assetPath) async {
    final cached = _base64Cache[assetPath];
    if (cached != null) return cached;
    final bytes = await loadBytes(assetPath);
    if (bytes == null || bytes.isEmpty) return null;
    final encoded = base64Encode(bytes);
    _base64Cache[assetPath] = encoded;
    return encoded;
  }

  /// Carrega em Base64 o mapa `{publicationId: base64}` para todas as publicações
  /// que correspondem ao catálogo oficial de capas (padrão Ticuna + adicionais já cadastrados).
  static Future<Map<String, String>> loadDefaultActiveThumbnailsBase64({
    List<HourglassPublicationItem>? items,
  }) async {
    final out = <String, String>{};
    if (items != null && items.isNotEmpty) {
      for (final item in items) {
        final spec = matchSpecForItem(item);
        if (spec == null) continue;
        final b64 = await loadBase64(spec.assetPath);
        if (b64 != null && b64.isNotEmpty) {
          out[item.id] = b64;
        }
      }
    } else {
      for (final spec in specs) {
        if (spec.defaultPubId == null) continue;
        final b64 = await loadBase64(spec.assetPath);
        if (b64 != null && b64.isNotEmpty) {
          out[spec.defaultPubId!] = b64;
        }
      }
    }
    return out;
  }
}
