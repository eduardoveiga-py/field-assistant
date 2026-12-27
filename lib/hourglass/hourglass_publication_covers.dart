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
  static const String defaultBookIconKey =
      HourglassPublicationsState.defaultBookIconThumbKey;
  static const String defaultBookIconAssetPath =
      'assets/publications/covers/default_book_icon.png';

  static Future<Uint8List?> loadDefaultJwHubLogoBytes() =>
      loadBytes(jwHubLogoAssetPath);

  static Future<Uint8List?> loadDefaultBookIconBytes() =>
      loadBytes(defaultBookIconAssetPath);

  static Future<String?> loadDefaultBookIconBase64() =>
      loadBase64(defaultBookIconAssetPath);

  static const List<HourglassBuiltInCoverSpec> specs = [
    // Livros
    HourglassBuiltInCoverSpec(
      key: 'lfb',
      assetPath: 'assets/publications/covers/pub_lfb.jpg',
      defaultPubId: 'pub_lfb',
      code: 'lfb',
      orderCode: 'lfb-TCN',
      reportName: '(lfb) Lições da Bíblia',
      fullName: 'Aprenda com as Histórias da Bíblia',
      categoryId: 'books',
    ),
    // Brochuras e livretos
    HourglassBuiltInCoverSpec(
      key: 'hf',
      assetPath: 'assets/publications/covers/pub_hf.jpg',
      defaultPubId: 'pub_hf',
      code: 'hf',
      orderCode: 'hf-TCN',
      reportName: '(hf) Família',
      fullName: 'Você Pode Ter uma Família Feliz',
      categoryId: 'brochures',
    ),
    HourglassBuiltInCoverSpec(
      key: 'ld',
      assetPath: 'assets/publications/covers/pub_ld.jpg',
      defaultPubId: 'pub_ld',
      code: 'ld',
      orderCode: 'ld-TCN',
      reportName: '(ld) Escute a Deus',
      fullName: 'Escute a Deus',
      categoryId: 'brochures',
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
      key: 'll',
      assetPath: 'assets/publications/covers/pub_ll.jpg',
      defaultPubId: 'pub_ll',
      code: 'll',
      orderCode: 'll-TCN',
      reportName: '(ll) Escute e Viva',
      fullName: 'Escute a Deus e Viva para Sempre',
      categoryId: 'brochures',
    ),
    HourglassBuiltInCoverSpec(
      key: 'lmd',
      assetPath: 'assets/publications/covers/pub_lmd.jpg',
      defaultPubId: 'pub_lmd',
      code: 'lmd',
      orderCode: 'lmd-TCN',
      reportName: '(lmd) Ame as Pessoas',
      fullName: 'Ame as Pessoas — Faça Discípulos',
      categoryId: 'brochures',
    ),
    HourglassBuiltInCoverSpec(
      key: 'wfg',
      assetPath: 'assets/publications/covers/pub_wfg.jpg',
      defaultPubId: 'pub_wfg',
      code: 'wfg',
      orderCode: 'wfg-TCN',
      reportName: '(wfg) Aprenda com a Sabedoria de Jesus',
      fullName: 'Aprenda com a Sabedoria de Jesus',
      categoryId: 'brochures',
    ),
    // Folhetos
    HourglassBuiltInCoverSpec(
      key: 'inv',
      assetPath: 'assets/publications/covers/pub_inv.jpg',
      defaultPubId: 'pub_inv',
      code: 'inv',
      orderCode: 'inv-TCN',
      reportName: '(inv) Convite para Reuniões Cristãs',
      fullName: 'Convite para Reuniões Cristãs',
      categoryId: 'tracts',
    ),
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
      key: 'g18_2',
      assetPath: 'assets/publications/covers/pub_g18_2.jpg',
      defaultPubId: 'pub_g18_2',
      code: 'g18.2',
      orderCode: 'g18.2-TCN',
      reportName: '(g18.2) Despertai!',
      fullName: 'Despertai! Nº 2 de 2018',
      categoryId: 'magazines',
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
      key: 'g22_1',
      assetPath: 'assets/publications/covers/pub_g22_1.jpg',
      defaultPubId: 'pub_g22_1',
      code: 'g22.1',
      orderCode: 'g22.1-TCN',
      reportName: '(g22.1) Despertai!',
      fullName: 'Despertai! Nº 1 de 2022',
      categoryId: 'magazines',
    ),
    HourglassBuiltInCoverSpec(
      key: 'wp18_3',
      assetPath: 'assets/publications/covers/pub_wp18_3.jpg',
      defaultPubId: 'pub_wp18_3',
      code: 'wp18.3',
      orderCode: 'wp18.3-TCN',
      reportName: '(wp18.3) A Sentinela (público)',
      fullName: 'A Sentinela (público) Nº 3 de 2018',
      categoryId: 'magazines',
    ),
    HourglassBuiltInCoverSpec(
      key: 'wp19_2',
      assetPath: 'assets/publications/covers/pub_wp19_2.jpg',
      defaultPubId: 'pub_wp19_2',
      code: 'wp19.2',
      orderCode: 'wp19.2-TCN',
      reportName: '(wp19.2) A Sentinela (público)',
      fullName: 'A Sentinela (público) Nº 2 de 2019',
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
    // Revistas adicionais prontas para cadastro no estoque
    HourglassBuiltInCoverSpec(
      key: 'g20_2',
      assetPath: 'assets/publications/covers/mag_g20_2.jpg',
      code: 'g20.2',
      orderCode: 'g20.2-TCN',
      reportName: '(g20.2) Despertai!',
      fullName: 'Despertai! Nº 2 de 2020 — 5 Perguntas sobre o Sofrimento',
      categoryId: 'magazines',
    ),
    HourglassBuiltInCoverSpec(
      key: 'g26_1',
      assetPath: 'assets/publications/covers/mag_g26_1.jpg',
      code: 'g26.1',
      orderCode: 'g26.1-TCN',
      reportName: '(g26.1) Despertai!',
      fullName: 'Despertai! Nº 1 de 2026 — Como Lidar com a Solidão',
      categoryId: 'magazines',
    ),
    HourglassBuiltInCoverSpec(
      key: 'wp26_1',
      assetPath: 'assets/publications/covers/mag_wp26_1.jpg',
      code: 'wp26.1',
      orderCode: 'wp26.1-TCN',
      reportName: '(wp26.1) A Sentinela (público)',
      fullName: 'A Sentinela (público) Nº 1 de 2026 — Haverá Paz Mundial?',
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
  /// que correspondem ao catálogo oficial de capas (padrão Ticuna + adicionais já cadastrados),
  /// além do ícone padrão em alta qualidade para itens ainda sem miniatura própria.
  static Future<Map<String, String>> loadDefaultActiveThumbnailsBase64({
    List<HourglassPublicationItem>? items,
  }) async {
    final out = <String, String>{};
    final defaultBookB64 = await loadDefaultBookIconBase64();
    if (defaultBookB64 != null && defaultBookB64.isNotEmpty) {
      out[defaultBookIconKey] = defaultBookB64;
    }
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
