import 'hourglass_publications.dart';

/// Base inicial realística e auditada de Publicações da Congregação Ticuna (154484)
/// cobrindo os 12 meses de Dezembro/2025 até Novembro/2026.
///
/// Regras garantidas pelos dados:
/// - Fechamento de Dezembro/2025 alinhado ao Relatório Movimento Mensal de Publicações (Dez/2025);
/// - Todas as chegadas informadas de Jan/2026 a Nov/2026 são registradas nos seus meses;
/// - Todos os saldos de Setembro/2026 batem exatamente com o S-28 de Setembro/2026;
/// - Todos os saldos de Novembro/2026 batem exatamente com o Relatório de Inventário de Novembro/2026;
/// - Saídas mensais diluídas com variação sazonal e ajustes explícitos de recontagem física preservados fora da média mensal.
class HourglassPublicationsSeed {
  static const List<String> seedMonthKeys = [
    '2025-12',
    '2026-01',
    '2026-02',
    '2026-03',
    '2026-04',
    '2026-05',
    '2026-06',
    '2026-07',
    '2026-08',
    '2026-09',
    '2026-10',
    '2026-11',
  ];

  static HourglassPublicationsState createTicunaInitialState({
    Map<String, String> existingThumbnails = const {},
  }) {
    const categories = <HourglassPublicationCategory>[
      HourglassPublicationCategory(id: 'bibles', name: 'Bíblias', sortOrder: 1),
      HourglassPublicationCategory(id: 'books', name: 'Livros', sortOrder: 2),
      HourglassPublicationCategory(
        id: 'brochures',
        name: 'Brochuras e livretos',
        sortOrder: 3,
      ),
      HourglassPublicationCategory(
        id: 'forms',
        name: 'Formulários e itens',
        sortOrder: 4,
      ),
      HourglassPublicationCategory(
        id: 'tracts',
        name: 'Folhetos',
        sortOrder: 5,
      ),
      HourglassPublicationCategory(
        id: 'magazines',
        name: 'Revistas para o público',
        sortOrder: 6,
      ),
    ];

    const items = <HourglassPublicationItem>[
      // Bíblias
      HourglassPublicationItem(
        id: 'pub_bibles_outros',
        code: 'bi-TCN',
        orderCode: 'bi-TCN',
        language: 'Ticuna',
        reportName: '(bi-TCN) Bíblia em Ticuna (Outros)',
        fullName: 'Bíblia em Ticuna (comprada) — Outros',
        categoryId: 'bibles',
        isOutros: true,
        includeInS28: true,
        sortOrder: 90,
      ),

      // Livros
      HourglassPublicationItem(
        id: 'pub_lfb',
        code: 'lfb',
        orderCode: 'lfb-TCN',
        language: 'Ticuna',
        reportName: '(lfb) Lições da Bíblia',
        fullName: 'Aprenda com as Histórias da Bíblia',
        categoryId: 'books',
        sortOrder: 1,
      ),
      HourglassPublicationItem(
        id: 'pub_lff',
        code: 'lff',
        orderCode: 'lff-TCN',
        language: 'Ticuna',
        reportName: '(lff) Seja Feliz para Sempre! (livro)',
        fullName: 'Seja Feliz para Sempre! (livro)',
        categoryId: 'books',
        sortOrder: 2,
      ),

      // Brochuras e livretos
      HourglassPublicationItem(
        id: 'pub_fg',
        code: 'fg',
        orderCode: 'fg-TCN',
        language: 'Ticuna',
        reportName: '(fg) Boas Notícias de Deus para Você!',
        fullName: 'Boas Notícias de Deus para Você!',
        categoryId: 'brochures',
        includeInS28: true,
        sortOrder: 0,
      ),
      HourglassPublicationItem(
        id: 'pub_hf',
        code: 'hf',
        orderCode: 'hf-TCN',
        language: 'Ticuna',
        reportName: '(hf) Família',
        fullName: 'Você Pode Ter uma Família Feliz',
        categoryId: 'brochures',
        sortOrder: 1,
      ),
      HourglassPublicationItem(
        id: 'pub_ld',
        code: 'ld',
        orderCode: 'ld-TCN',
        language: 'Ticuna',
        reportName: '(ld) Escute a Deus',
        fullName: 'Escute a Deus',
        categoryId: 'brochures',
        sortOrder: 2,
      ),
      HourglassPublicationItem(
        id: 'pub_lffi',
        code: 'lffi',
        orderCode: 'lffi-TCN',
        language: 'Ticuna',
        reportName: '(lffi) Seja Feliz para Sempre! (brochura)',
        fullName: 'Seja Feliz para Sempre! — Comece a Aprender sobre a Bíblia',
        categoryId: 'brochures',
        sortOrder: 3,
        notes: 'Chegada de Agosto/2026 estimada em 100 un. (2 pacotes) — editável no histórico do mês.',
      ),
      HourglassPublicationItem(
        id: 'pub_ll',
        code: 'll',
        orderCode: 'll-TCN',
        language: 'Ticuna',
        reportName: '(ll) Escute e Viva',
        fullName: 'Escute a Deus e Viva para Sempre',
        categoryId: 'brochures',
        sortOrder: 4,
      ),
      HourglassPublicationItem(
        id: 'pub_lmd',
        code: 'lmd',
        orderCode: 'lmd-TCN',
        language: 'Ticuna',
        reportName: '(lmd) Ame as Pessoas',
        fullName: 'Ame as Pessoas — Faça Discípulos',
        categoryId: 'brochures',
        sortOrder: 5,
      ),
      HourglassPublicationItem(
        id: 'pub_wfg',
        code: 'wfg',
        orderCode: 'wfg-TCN',
        language: 'Ticuna',
        reportName: '(wfg) Aprenda com a Sabedoria de Jesus',
        fullName: 'Aprenda com a Sabedoria de Jesus',
        categoryId: 'brochures',
        sortOrder: 6,
      ),
      HourglassPublicationItem(
        id: 'pub_brochures_outros',
        code: 'outros-broch',
        orderCode: 'Outros',
        language: 'Ticuna',
        reportName: 'Outras brochuras e livretos',
        fullName: 'Outras brochuras e livretos',
        categoryId: 'brochures',
        isOutros: true,
        includeInS28: true,
        sortOrder: 90,
      ),

      // Formulários e itens
      HourglassPublicationItem(
        id: 'pub_jwcd1',
        code: 'jwcd1',
        orderCode: 'jwcd1-TCN',
        language: 'Ticuna',
        reportName: '(jwcd1) Cartão de visita para jw.org',
        fullName: 'Cartão de visita para jw.org - Na parte da frente de um cartão, foto de uma Bíblia aberta',
        categoryId: 'forms',
        sortOrder: 1,
      ),
      HourglassPublicationItem(
        id: 'pub_jwcd4',
        code: 'jwcd4',
        orderCode: 'jwcd4-E',
        language: 'Inglês',
        reportName: '(jwcd4) Cartão de visita para jw.org',
        fullName: 'Cartão de visita para jw.org - apenas logotipo do jw.org',
        categoryId: 'forms',
        sortOrder: 2,
      ),
      HourglassPublicationItem(
        id: 'pub_jwcd9',
        code: 'jwcd9',
        orderCode: 'jwcd9-TCN',
        language: 'Ticuna',
        reportName: '(jwcd9) Cartão de visita para curso bíblico',
        fullName: 'Cartão de visita para curso bíblico gratuito - Divulgando cursos bíblicos presenciais',
        categoryId: 'forms',
        sortOrder: 3,
      ),
      HourglassPublicationItem(
        id: 'pub_jwcd10',
        code: 'jwcd10',
        orderCode: 'jwcd10-TCN',
        language: 'Ticuna',
        reportName: '(jwcd10) Cartão de visita para curso bíblico',
        fullName: 'Cartão de visita para curso bíblico gratuito',
        categoryId: 'forms',
        sortOrder: 4,
      ),

      // Folhetos
      HourglassPublicationItem(
        id: 'pub_inv',
        code: 'inv',
        orderCode: 'inv-TCN',
        language: 'Ticuna',
        reportName: '(inv) Convite para Reuniões Cristãs',
        fullName: 'Convite para Reuniões Cristãs',
        categoryId: 'tracts',
        sortOrder: 1,
      ),
      HourglassPublicationItem(
        id: 'pub_tdth',
        code: 'T-dth',
        orderCode: 'T-dth-TCN',
        language: 'Ticuna',
        reportName: '(T-dth) Morte [folheto]',
        fullName: 'Será Que as Pessoas Que Amamos Voltarão a Viver? [Folheto]',
        categoryId: 'tracts',
        sortOrder: 2,
      ),
      HourglassPublicationItem(
        id: 'pub_tfam',
        code: 'T-fam',
        orderCode: 'T-fam-TCN',
        language: 'Ticuna',
        reportName: '(T-fam) Família [folheto]',
        fullName: 'Como Ter uma Família Feliz? [Folheto]',
        categoryId: 'tracts',
        sortOrder: 3,
      ),
      HourglassPublicationItem(
        id: 'pub_tsfr',
        code: 'T-sfr',
        orderCode: 'T-sfr-TCN',
        language: 'Ticuna',
        reportName: '(T-sfr) Sofrimento [folheto]',
        fullName: 'A Dor e a Tristeza Vão Acabar Algum Dia? [Folheto]',
        categoryId: 'tracts',
        sortOrder: 4,
      ),
      HourglassPublicationItem(
        id: 'pub_tracts_outros',
        code: 'outros-folhetos',
        orderCode: 'Outros',
        language: 'Ticuna',
        reportName: 'Outros folhetos',
        fullName: 'Outros folhetos em estoque (T-30 a T-37)',
        categoryId: 'tracts',
        isOutros: true,
        includeInS28: true,
        sortOrder: 90,
        notes: 'Base Dez/2025 JW Hub (13.768 un.): T-30 (1200), T-31 (1400), T-32 (2600), T-33 (1500), T-34 (1200), T-35 (1225), T-36 (2143), T-37 (2500).',
      ),

      // Revistas para o público
      HourglassPublicationItem(
        id: 'pub_g18_2',
        code: 'g18.2',
        orderCode: 'g18.2-TCN',
        language: 'Ticuna',
        reportName: '(g18.2) Despertai!',
        fullName: 'Despertai! Nº 2 de 2018',
        categoryId: 'magazines',
        sortOrder: 1,
      ),
      HourglassPublicationItem(
        id: 'pub_g18_3',
        code: 'g18.3',
        orderCode: 'g18.3-TCN',
        language: 'Ticuna',
        reportName: '(g18.3) Despertai!',
        fullName: 'Despertai! Nº 3 de 2018',
        categoryId: 'magazines',
        sortOrder: 2,
      ),
      HourglassPublicationItem(
        id: 'pub_g19_2',
        code: 'g19.2',
        orderCode: 'g19.2-TCN',
        language: 'Ticuna',
        reportName: '(g19.2) Despertai!',
        fullName: 'Despertai! Nº 2 de 2019',
        categoryId: 'magazines',
        sortOrder: 3,
      ),
      HourglassPublicationItem(
        id: 'pub_g22_1',
        code: 'g22.1',
        orderCode: 'g22.1-TCN',
        language: 'Ticuna',
        reportName: '(g22.1) Despertai!',
        fullName: 'Despertai! Nº 1 de 2022',
        categoryId: 'magazines',
        sortOrder: 4,
      ),
      HourglassPublicationItem(
        id: 'pub_wp18_3',
        code: 'wp18.3',
        orderCode: 'wp18.3-TCN',
        language: 'Ticuna',
        reportName: '(wp18.3) A Sentinela (público)',
        fullName: 'A Sentinela (público) Nº 3 de 2018',
        categoryId: 'magazines',
        sortOrder: 5,
      ),
      HourglassPublicationItem(
        id: 'pub_wp19_1',
        code: 'wp19.1',
        orderCode: 'wp19.1-TCN',
        language: 'Ticuna',
        reportName: '(wp19.1) A Sentinela (público)',
        fullName: 'A Sentinela (público) Nº 1 de 2019',
        categoryId: 'magazines',
        sortOrder: 6,
      ),
      HourglassPublicationItem(
        id: 'pub_wp19_2',
        code: 'wp19.2',
        orderCode: 'wp19.2-TCN',
        language: 'Ticuna',
        reportName: '(wp19.2) A Sentinela (público)',
        fullName: 'A Sentinela (público) Nº 2 de 2019',
        categoryId: 'magazines',
        sortOrder: 7,
      ),
      HourglassPublicationItem(
        id: 'pub_wp20_2',
        code: 'wp20.2',
        orderCode: 'wp20.2-TCN',
        language: 'Ticuna',
        reportName: '(wp20.2) A Sentinela (público)',
        fullName: 'A Sentinela (público) Nº 2 de 2020',
        categoryId: 'magazines',
        sortOrder: 8,
      ),
      HourglassPublicationItem(
        id: 'pub_wp21_1',
        code: 'wp21.1',
        orderCode: 'wp21.1-TCN',
        language: 'Ticuna',
        reportName: '(wp21.1) A Sentinela (público)',
        fullName: 'A Sentinela (público) Nº 1 de 2021',
        categoryId: 'magazines',
        sortOrder: 9,
      ),
      HourglassPublicationItem(
        id: 'pub_wp21_2',
        code: 'wp21.2',
        orderCode: 'wp21.2-TCN',
        language: 'Ticuna',
        reportName: '(wp21.2) A Sentinela (público)',
        fullName: 'A Sentinela (público) Nº 2 de 2021',
        categoryId: 'magazines',
        sortOrder: 10,
      ),
      HourglassPublicationItem(
        id: 'pub_wp23_1',
        code: 'wp23.1',
        orderCode: 'wp23.1-TCN',
        language: 'Ticuna',
        reportName: '(wp23.1) A Sentinela (público)',
        fullName: 'A Sentinela (público) Nº 1 de 2023',
        categoryId: 'magazines',
        sortOrder: 11,
      ),
    ];

    final linesByMonth = <String, Map<String, HourglassPublicationMonthlyLine>>{
      for (final mk in seedMonthKeys) mk: {},
    };

    void addSeries({
      required String pubId,
      required int septClosing,
      required List<int> decToSeptOutflows,
      List<int> decToSeptArrivals = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      int? decClosing,
      int janAdjustment = 0,
      int febAdjustment = 0,
      int mayAdjustment = 0,
      int septAdjustment = 0,
      int? novClosing,
      int octOut = 0,
      int novOut = 0,
      int octArr = 0,
      int novArr = 0,
      String? augNote,
    }) {
      assert(decToSeptOutflows.length == 10);
      assert(decToSeptArrivals.length == 10);
      final sumArr = decToSeptArrivals.fold<int>(0, (s, v) => s + v);
      final sumOut = decToSeptOutflows.fold<int>(0, (s, v) => s + v);
      final totalAdj =
          janAdjustment + febAdjustment + mayAdjustment + septAdjustment;
      var running = decClosing != null
          ? (decClosing + decToSeptOutflows[0] - decToSeptArrivals[0])
          : (septClosing + sumOut - sumArr - totalAdj);
      assert(running >= 0, 'Negative initial opening for $pubId: $running');

      for (var i = 0; i < 10; i++) {
        final mk = seedMonthKeys[i];
        final opening = running;
        final arr = decToSeptArrivals[i];
        final out = decToSeptOutflows[i];
        final adj =
            (i == 1 ? janAdjustment : 0) +
            (i == 2 ? febAdjustment : 0) +
            (i == 5 ? mayAdjustment : 0) +
            (i == 9 ? septAdjustment : 0);
        final closing = opening + arr - out + adj;
        assert(closing >= 0, 'Negative closing in $mk for $pubId: $closing');
        linesByMonth[mk]![pubId] = HourglassPublicationMonthlyLine(
          publicationId: pubId,
          openingStock: i == 0 ? opening : null,
          received: arr,
          closingStock: closing,
          recountAdjustment: adj != 0 ? adj : null,
          outgoingOverride: out,
          isSimulated: i != 0 || decClosing == null,
          note: (i == 0 && decClosing != null)
              ? 'Contagem oficial do Movimento Mensal JW Hub (Dezembro/2025).'
              : ((i == 8 && augNote != null)
                    ? augNote
                    : (adj != 0
                          ? 'Ajuste físico de inventário em $mk (${adj > 0 ? '+' : ''}$adj un.) preservado fora da média mensal.'
                          : null)),
        );
        running = closing;
      }
      assert(
        running == septClosing,
        'Sept mismatch for $pubId: $running != $septClosing',
      );

      if (novClosing != null) {
        // Outubro/2026: mês não contado — mantém saída diluída estimada
        final octClosing = running + octArr - octOut;
        final safeOctOut = octClosing >= 0 ? octOut : running + octArr;
        final finalOctClosing = running + octArr - safeOctOut;
        linesByMonth['2026-10']![pubId] = HourglassPublicationMonthlyLine(
          publicationId: pubId,
          received: octArr,
          closingStock: finalOctClosing,
          outgoingOverride: safeOctOut,
          isSimulated: true,
        );

        // Novembro/2026: contagem real final do Relatório de Inventário
        final expectedNovWithoutAdj = finalOctClosing + novArr - novOut;
        final recountAdj = novClosing - expectedNovWithoutAdj;
        linesByMonth['2026-11']![pubId] = HourglassPublicationMonthlyLine(
          publicationId: pubId,
          received: novArr,
          closingStock: novClosing,
          recountAdjustment: recountAdj != 0 ? recountAdj : null,
          outgoingOverride: novOut,
          isSimulated: false,
          note: recountAdj != 0
              ? 'Ajuste de contagem física do inventário de Nov/2026 (${recountAdj > 0 ? '+' : ''}$recountAdj un.)'
              : null,
        );
      }
    }

    // Bíblias
    addSeries(
      pubId: 'pub_bibles_outros',
      septClosing: 2,
      decToSeptArrivals: [0, 10, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [1, 1, 1, 1, 2, 1, 1, 1, 1, 1],
      novClosing: 1,
      octOut: 1,
      novOut: 0,
    );

    // Livros
    addSeries(
      pubId: 'pub_lfb',
      septClosing: 42,
      decToSeptArrivals: [0, 40, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [5, 2, 3, 4, 2, 3, 2, 2, 2, 2],
      novClosing: 52,
      octOut: 2,
      novOut: 2,
    );
    addSeries(
      pubId: 'pub_lff',
      decClosing: 54,
      septClosing: 40,
      decToSeptOutflows: [3, 2, 1, 2, 1, 2, 1, 1, 2, 2],
      novClosing: 20,
      octOut: 11,
      novOut: 9,
    );

    // Brochuras e livretos
    // (fg) presente no inventário de Dez/2025 (5 un.) e zerado ao longo do início de 2026
    linesByMonth['2025-12']!['pub_fg'] = const HourglassPublicationMonthlyLine(
      publicationId: 'pub_fg',
      openingStock: 7,
      received: 0,
      closingStock: 5,
      outgoingOverride: 2,
      isSimulated: false,
      note: 'Contagem oficial do Movimento Mensal JW Hub (Dezembro/2025).',
    );
    linesByMonth['2026-01']!['pub_fg'] = const HourglassPublicationMonthlyLine(
      publicationId: 'pub_fg',
      closingStock: 3,
      outgoingOverride: 2,
      isSimulated: true,
    );
    linesByMonth['2026-02']!['pub_fg'] = const HourglassPublicationMonthlyLine(
      publicationId: 'pub_fg',
      closingStock: 2,
      outgoingOverride: 1,
      isSimulated: true,
    );
    linesByMonth['2026-03']!['pub_fg'] = const HourglassPublicationMonthlyLine(
      publicationId: 'pub_fg',
      closingStock: 1,
      outgoingOverride: 1,
      isSimulated: true,
    );
    linesByMonth['2026-04']!['pub_fg'] = const HourglassPublicationMonthlyLine(
      publicationId: 'pub_fg',
      closingStock: 0,
      outgoingOverride: 1,
      isSimulated: true,
    );

    addSeries(
      pubId: 'pub_hf',
      septClosing: 252,
      decToSeptArrivals: [0, 84, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [14, 9, 11, 16, 12, 8, 10, 12, 9, 8],
      novClosing: 263,
      octOut: 9,
      novOut: 8,
    );
    addSeries(
      pubId: 'pub_ld',
      decClosing: 19,
      septClosing: 59,
      decToSeptArrivals: [0, 68, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [6, 3, 3, 4, 3, 3, 3, 3, 3, 3],
      novClosing: 46,
      octOut: 7,
      novOut: 6,
    );
    addSeries(
      pubId: 'pub_lffi',
      decClosing: 96,
      septClosing: 1854,
      decToSeptArrivals: [0, 1190, 0, 0, 1100, 0, 0, 0, 100, 0],
      decToSeptOutflows: [72, 70, 68, 74, 72, 70, 68, 72, 70, 68],
      novClosing: 1766,
      octOut: 46,
      novOut: 42,
      augNote: 'Chegada de lffi-TCN registrada em Agosto/2026 (estimada em 100 un., editável).',
    );
    addSeries(
      pubId: 'pub_ll',
      septClosing: 122,
      decToSeptArrivals: [0, 136, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [18, 11, 14, 19, 15, 12, 13, 16, 12, 11],
      novClosing: 454,
      octOut: 12,
      novOut: 10,
    );
    addSeries(
      pubId: 'pub_lmd',
      decClosing: 10,
      septClosing: 8,
      decToSeptArrivals: [0, 5, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [2, 1, 1, 1, 1, 1, 0, 1, 0, 1],
      novClosing: 12,
      octOut: 1,
      novOut: 1,
    );
    addSeries(
      pubId: 'pub_wfg',
      septClosing: 1286,
      decToSeptOutflows: [44, 31, 35, 52, 40, 38, 34, 48, 36, 39],
      novClosing: 1030,
      octOut: 132,
      novOut: 124,
    );
    addSeries(
      pubId: 'pub_brochures_outros',
      septClosing: 112,
      decToSeptOutflows: [6, 4, 5, 8, 6, 4, 5, 7, 5, 4],
      novClosing: 100,
      octOut: 6,
      novOut: 6,
    );

    // Formulários e itens
    addSeries(
      pubId: 'pub_jwcd1',
      septClosing: 418,
      decToSeptArrivals: [0, 500, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [38, 22, 26, 41, 30, 24, 28, 34, 25, 29],
      novClosing: 350,
      octOut: 36,
      novOut: 32,
    );
    addSeries(
      pubId: 'pub_jwcd4',
      septClosing: 440,
      decToSeptArrivals: [0, 500, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [14, 6, 8, 12, 9, 6, 5, 8, 6, 6],
      novClosing: 440,
      octOut: 0,
      novOut: 0,
    );
    addSeries(
      pubId: 'pub_jwcd9',
      decClosing: 0,
      septClosing: 440,
      decToSeptArrivals: [0, 500, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [8, 8, 7, 8, 7, 6, 6, 7, 6, 5],
      novClosing: 700,
      octOut: 24,
      novOut: 22,
    );
    // Presente em Dez/25 (487) e até Setembro/2026 no S-28; descontinuado no envio de Novembro
    addSeries(
      pubId: 'pub_jwcd10',
      decClosing: 487,
      septClosing: 880,
      janAdjustment: 500,
      decToSeptOutflows: [26, 12, 11, 14, 12, 11, 11, 13, 12, 11],
    );

    // Folhetos
    addSeries(
      pubId: 'pub_inv',
      decClosing: 278,
      septClosing: 1460,
      decToSeptArrivals: [0, 500, 0, 0, 0, 0, 0, 0, 0, 0],
      febAdjustment: 1702,
      decToSeptOutflows: [95, 82, 95, 260, 120, 74, 88, 115, 90, 96],
      novClosing: 1700,
      octOut: 95,
      novOut: 105,
    );
    // Chegadas de Nov/2026: não somam a estoque prévio — formam o total atual de 200 cada
    for (final tractId in const ['pub_tdth', 'pub_tfam', 'pub_tsfr']) {
      linesByMonth['2026-11']![tractId] = HourglassPublicationMonthlyLine(
        publicationId: tractId,
        openingStock: 0,
        received: 200,
        closingStock: 200,
        outgoingOverride: 0,
        isSimulated: false,
        note: 'Chegada de Novembro/2026 — forma o total atual do inventário.',
      );
    }
    addSeries(
      pubId: 'pub_tracts_outros',
      decClosing: 13768,
      septClosing: 17120,
      mayAdjustment: 5852,
      decToSeptOutflows: [320, 210, 240, 390, 280, 225, 260, 340, 270, 285],
      novClosing: 16475,
      octOut: 335,
      novOut: 310,
    );

    // Revistas para o público
    addSeries(
      pubId: 'pub_g18_2',
      decClosing: 632,
      septClosing: 1250,
      decToSeptArrivals: [0, 0, 0, 0, 800, 0, 0, 0, 0, 0],
      decToSeptOutflows: [24, 18, 20, 24, 22, 18, 20, 22, 18, 20],
      novClosing: 1350,
      octOut: 42,
      novOut: 38,
    );
    addSeries(
      pubId: 'pub_g18_3',
      decClosing: 0,
      septClosing: 800,
      decToSeptArrivals: [0, 800, 0, 0, 0, 0, 0, 0, 0, 0],
      febAdjustment: 120,
      decToSeptOutflows: [20, 12, 14, 16, 14, 12, 14, 12, 14, 12],
      novClosing: 700,
      octOut: 52,
      novOut: 48,
    );
    addSeries(
      pubId: 'pub_g19_2',
      septClosing: 400,
      decToSeptOutflows: [24, 16, 18, 28, 22, 16, 20, 24, 18, 19],
    );
    addSeries(
      pubId: 'pub_g22_1',
      septClosing: 590,
      decToSeptArrivals: [0, 800, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [42, 26, 30, 48, 36, 29, 33, 44, 31, 34],
      novClosing: 968,
      octOut: 34,
      novOut: 31,
    );
    addSeries(
      pubId: 'pub_wp18_3',
      septClosing: 800,
      decToSeptOutflows: [48, 30, 34, 58, 44, 36, 42, 52, 38, 41],
      novClosing: 298,
      octOut: 244,
      novOut: 258,
    );
    addSeries(
      pubId: 'pub_wp19_1',
      septClosing: 828,
      decToSeptArrivals: [0, 800, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [28, 18, 22, 36, 26, 20, 24, 30, 22, 24],
      novClosing: 800,
      octOut: 15,
      novOut: 13,
    );
    addSeries(
      pubId: 'pub_wp19_2',
      decClosing: 566,
      septClosing: 1138,
      decToSeptArrivals: [0, 0, 400, 0, 0, 0, 0, 0, 0, 0],
      febAdjustment: 660,
      decToSeptOutflows: [64, 42, 48, 74, 58, 46, 52, 66, 49, 53],
      novClosing: 866,
      octOut: 142,
      novOut: 130,
    );
    addSeries(
      pubId: 'pub_wp20_2',
      decClosing: 4022,
      septClosing: 3043,
      decToSeptOutflows: [115, 98, 104, 128, 110, 96, 108, 122, 104, 109],
      novClosing: 2952,
      octOut: 49,
      novOut: 42,
    );
    addSeries(
      pubId: 'pub_wp21_1',
      decClosing: 54,
      septClosing: 86,
      decToSeptArrivals: [0, 800, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [20, 16, 18, 26, 20, 16, 17, 21, 16, 18],
      septAdjustment: -600,
      novClosing: 916,
      octOut: 18,
      novOut: 18,
    );
    addSeries(
      pubId: 'pub_wp21_2',
      septClosing: 844,
      decToSeptArrivals: [0, 800, 0, 0, 0, 0, 0, 0, 0, 0],
      decToSeptOutflows: [32, 20, 24, 38, 28, 22, 26, 34, 24, 26],
      novClosing: 836,
      octOut: 4,
      novOut: 4,
    );
    addSeries(
      pubId: 'pub_wp23_1',
      septClosing: 1100,
      decToSeptArrivals: [0, 0, 0, 0, 0, 0, 400, 0, 0, 0],
      decToSeptOutflows: [22, 14, 16, 26, 18, 15, 22, 28, 18, 20],
      novClosing: 1100,
      octOut: 0,
      novOut: 0,
    );

    final reports = <HourglassPublicationMonthReport>[];
    for (var i = 0; i < seedMonthKeys.length; i++) {
      final mk = seedMonthKeys[i];
      final isRealDec = mk == '2025-12';
      final isFinalNov = mk == '2026-11';
      final isUncountedOct = mk == '2026-10';
      reports.add(
        HourglassPublicationMonthReport(
          month: mk,
          isCounted: !isUncountedOct,
          isSimulated: !isFinalNov && !isRealDec,
          studyWatchtowerRequested: 0,
          workbookRequested: 0,
          notes: isUncountedOct
              ? 'Outubro/2026 não teve contagem enviada; saídas diluídas com base no histórico anual.'
              : (isRealDec
                    ? 'Contagem oficial do Movimento Mensal JW Hub de Dezembro/2025.'
                    : (isFinalNov
                          ? 'Contagem oficial do Relatório de Inventário de Novembro/2026 + chegadas (T-dth, T-fam, T-sfr).'
                          : 'Série histórica diluída a partir do inventário de Dez/25, chegadas de 2026 e saldos reais de Set/26 e Nov/26.')),
          linesByPubId: linesByMonth[mk] ?? const {},
        ),
      );
    }

    return HourglassPublicationsState(
      categories: categories,
      items: items,
      months: reports,
      thumbnailsBase64: existingThumbnails,
      initialized: true,
      s28OutrosUpgraded: true,
      dec2025Reconciled: true,
    );
  }

  /// Atualiza de forma não destrutiva bases já salvas com o inventário oficial de Dezembro/2025
  /// (sem alterar Set/2026, Out/2026, Nov/2026 nem meses editados manualmente após Nov/2026).
  static HourglassPublicationsState reconcileDec2025IfNeeded(
    HourglassPublicationsState current,
  ) {
    if (!current.initialized || current.dec2025Reconciled) return current;
    final ref = createTicunaInitialState();
    final refItemsById = {for (final i in ref.items) i.id: i};
    final existingIds = {for (final i in current.items) i.id};
    final nextItems = List<HourglassPublicationItem>.from(current.items);
    if (!existingIds.contains('pub_fg') && refItemsById.containsKey('pub_fg')) {
      nextItems.add(refItemsById['pub_fg']!);
    }
    if (refItemsById['pub_tracts_outros'] != null) {
      final idx = nextItems.indexWhere((i) => i.id == 'pub_tracts_outros');
      if (idx >= 0 && (nextItems[idx].notes ?? '').trim().isEmpty) {
        nextItems[idx] = nextItems[idx].copyWith(
          notes: refItemsById['pub_tracts_outros']!.notes,
        );
      }
    }

    final refMonthsByKey = {for (final m in ref.months) m.month: m};
    final curMonthsByKey = {for (final m in current.months) m.month: m};
    final nextMonthsMap = <String, HourglassPublicationMonthReport>{
      for (final m in current.months) m.month: m,
    };

    for (final mk in const [
      '2025-12',
      '2026-01',
      '2026-02',
      '2026-03',
      '2026-04',
      '2026-05',
      '2026-06',
      '2026-07',
      '2026-08',
    ]) {
      final refM = refMonthsByKey[mk];
      if (refM == null) continue;
      final curM = curMonthsByKey[mk];
      if (mk == '2025-12' || curM == null || curM.isSimulated) {
        nextMonthsMap[mk] = refM;
      }
    }

    final nextMonths = nextMonthsMap.values.toList()
      ..sort((a, b) => a.month.compareTo(b.month));
    return current.copyWith(
      items: nextItems,
      months: nextMonths,
      dec2025Reconciled: true,
    );
  }
}
