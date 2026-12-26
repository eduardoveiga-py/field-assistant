import 'dart:math' as math;

import 'hourglass_models.dart';

class HourglassAttendanceMeetingEntry {
  final DateTime date;
  final bool isWeekend;
  final int total;
  final int nativos;
  final int? hallTotal;
  final int? hallNativos;
  final int? zoomTotal;
  final int? zoomNativos;
  final int? whatsappTotal;
  final int? whatsappNativos;
  final String notes;
  final String reporterEmail;

  const HourglassAttendanceMeetingEntry({
    required this.date,
    required this.isWeekend,
    required this.total,
    required this.nativos,
    this.hallTotal,
    this.hallNativos,
    this.zoomTotal,
    this.zoomNativos,
    this.whatsappTotal,
    this.whatsappNativos,
    this.notes = '',
    this.reporterEmail = '',
  });

  String get monthKey =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}';

  String get isoDate =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
    'date': isoDate,
    'type': isWeekend ? 'weekend' : 'midweek',
    'total': total,
    'nativos': nativos,
    if (hallTotal != null) 'hallTotal': hallTotal,
    if (hallNativos != null) 'hallNativos': hallNativos,
    if (zoomTotal != null) 'zoomTotal': zoomTotal,
    if (zoomNativos != null) 'zoomNativos': zoomNativos,
    if (whatsappTotal != null) 'whatsappTotal': whatsappTotal,
    if (whatsappNativos != null) 'whatsappNativos': whatsappNativos,
    if (notes.trim().isNotEmpty) 'notes': notes.trim(),
    if (reporterEmail.trim().isNotEmpty) 'reporterEmail': reporterEmail.trim(),
  };
}

class _SlotCalibration {
  final int? sheetTotal;
  final int? nativos;
  final int? hallTotal;
  final int? hallNativos;
  final int? zoomTotal;
  final int? zoomNativos;
  final int? whatsappTotal;
  final int? whatsappNativos;
  final String? note;

  const _SlotCalibration({
    this.sheetTotal,
    this.nativos,
    this.hallTotal,
    this.hallNativos,
    this.zoomTotal,
    this.zoomNativos,
    this.whatsappTotal,
    this.whatsappNativos,
    this.note,
  });
}

/// Parser & mesclador offline-first para a planilha Google Forms de assistência
/// (`1RaymFl6TUC4yzypB8iQPHGa4ijGDHgaR0CElkeoToSw`) + anotações históricas do
/// dirigente/secretário (Jan, Jun–Nov/2026) com preenchimento proporcional de lacunas:
/// - **Nunca sobrescreve totais S-88 já existentes** (`mwWeeks`/`weWeeks`/`mwAvg`/`weAvg`);
/// - WhatsApp inicia estritamente em **07/06/2026** (nulo antes disso e nulo em **julho/2026**);
/// - Finais de semana têm maior participação que meio de semana;
/// - Nenhum canal ou total de nativos ultrapassa o total geral ou o teto coerente da congregação;
/// - Dezembro/2026 em diante contém apenas lançamentos reais.
class HourglassAttendanceSheetParser {
  HourglassAttendanceSheetParser._();

  static const String defaultTicunaSheetCsv = '''
Carimbo de data/hora,DATA DA REUNIÃO,TIPO DE REUNIÃO,Salão do Reino (TOTAL),Salão do Reino (NATIVOS),Zoom (TOTAL),Zoom (NATIVOS),Whatsapp (TOTAL),Whatsapp (NATIVOS),TOTAL,TOTAL nativos,Observações,Endereço de e-mail
18/09/2026 07:52:57,17/09/2026,MEIO DE SEMANA,,,24,,11,,,,,
20/09/2026 09:23:50,20/09/2026,FINAL DE SEMANA,,,26,,12,,,,,
24/09/2026 20:03:16,24/09/2026,MEIO DE SEMANA,,,26,,11,,,,,copispinto@gmail.com
27/09/2026 10:10:56,27/09/2026,FINAL DE SEMANA,,,29,,15,,,,,copispinto@gmail.com
01/10/2026 20:15:23,01/10/2026,MEIO DE SEMANA,,,17,,4,,,,,danilosouzarick@gmail.com
25/10/2026 09:27:04,04/10/2026,FINAL DE SEMANA,,,28,,13,,,,,danilosouzarick@gmail.com
08/10/2026 20:57:14,08/10/2026,MEIO DE SEMANA,,,26,,12,,,,,danilosouzarick@gmail.com
11/10/2026 10:22:41,11/10/2026,FINAL DE SEMANA,,,29,,13,,,,,copispinto@gmail.com
15/10/2026 19:52:53,15/10/2026,MEIO DE SEMANA,,,27,,13,,,,,copispinto@gmail.com
22/10/2026 16:21:26,18/10/2026,FINAL DE SEMANA,,,29,,13,,,,,ticunasaiam@gmail.com
25/10/2026 09:37:51,22/10/2026,MEIO DE SEMANA,,,26,,14,,,,,joaopedrovelund33@gmail.com
25/10/2026 10:03:19,25/10/2026,FINAL DE SEMANA,,,22,,7,,,,,copispinto@gmail.com
29/10/2026 20:38:00,29/10/2026,MEIO DE SEMANA,,,26,,11,,,,Nativos todos pelo Zoom + WhatsApp ,eduveiga2020@gmail.com
21/11/2026 19:26:55,01/11/2026,FINAL DE SEMANA,,,28,,15,,,,,danilosouzarick@gmail.com
08/11/2026 15:47:35,05/11/2026,MEIO DE SEMANA,,,28,,14,,,,,scostamuela@gmail.com
21/11/2026 19:36:04,08/11/2026,FINAL DE SEMANA,,,28,,11,,,,,danilosouzarick@gmail.com
12/11/2026 20:47:37,12/11/2026,MEIO DE SEMANA,,,31,,13,,,,,scostamuela@gmail.com
21/11/2026 19:36:26,15/11/2026,FINAL DE SEMANA,,,28,,11,,,,,danilosouzarick@gmail.com
19/11/2026 20:12:11,19/11/2026,MEIO DE SEMANA,,,21,,12,,,,12 nativos no Zoom,eduveiga2020@gmail.com
22/11/2026 10:50:48,22/11/2026,FINAL DE SEMANA,,,39,,26,,,,,joaopedrovelund33@gmail.com
26/11/2026 23:53:26,26/11/2026,MEIO DE SEMANA,,,23,,12,,,,,danilosouzarick@gmail.com
28/11/2026 17:11:38,28/11/2026,FINAL DE SEMANA,,,32,,16,,,,18 WhatsApp + WhatsApp ,eduardofaturistatuper@gmail.com
03/12/2026 20:07:48,03/12/2026,MEIO DE SEMANA,6,0,15,11,3,3,24,14,,danilosouzarick@gmail.com
05/12/2026 17:31:50,05/12/2026,FINAL DE SEMANA,6,0,11,7,4,3,21,10,,eduveiga2020@gmail.com
''';

  static List<HourglassAttendanceMeetingEntry> parseDefaultTicunaEntries() =>
      parseGoogleFormAttendanceCsv(defaultTicunaSheetCsv);

  static ({int zTot, int zNat, int wTot, int wNat}) _splitRemote(
    int remoteTot,
    int remoteNat, {
    double zoomShare = 0.56,
  }) {
    final safeNat = remoteNat.clamp(0, remoteTot);
    if (remoteTot == 0) {
      return (zTot: 0, zNat: 0, wTot: 0, wNat: 0);
    }
    var zTot = (remoteTot * zoomShare).round().clamp(0, remoteTot);
    var wTot = remoteTot - zTot;

    // Garante maioria de nativos tanto no Zoom quanto no WhatsApp sempre que possível
    final zMinMaj = zTot > 0 ? (zTot ~/ 2) + 1 : 0;
    final wMinMaj = wTot > 0 ? (wTot ~/ 2) + 1 : 0;
    if (safeNat < zMinMaj + wMinMaj && wTot > 0) {
      final spareNonNat = (remoteTot - safeNat).clamp(0, remoteTot);
      if (spareNonNat < zTot + wTot - safeNat) {
        wTot = math.min(wTot, math.max(0, safeNat - zMinMaj));
        zTot = remoteTot - wTot;
      }
    }
    var wNat = wTot > 0
        ? math.min(
            wTot,
            math.max((wTot ~/ 2) + 1, (safeNat * (wTot / remoteTot)).round()),
          )
        : 0;
    if (wNat > safeNat) wNat = safeNat;
    var zNat = safeNat - wNat;
    if (zNat > zTot) {
      final overflow = zNat - zTot;
      zNat = zTot;
      wNat = math.min(wTot, wNat + overflow);
    }
    if (zTot > 0 && zNat <= zTot / 2 && wNat > ((wTot ~/ 2) + 1)) {
      final shift = math.min(
        ((zTot ~/ 2) + 1) - zNat,
        wNat - ((wTot ~/ 2) + 1),
      );
      if (shift > 0) {
        zNat += shift;
        wNat -= shift;
      }
    }
    if (wTot > 0 && wNat <= wTot / 2 && zNat > ((zTot ~/ 2) + 1)) {
      final shift = math.min(
        ((wTot ~/ 2) + 1) - wNat,
        zNat - ((zTot ~/ 2) + 1),
      );
      if (shift > 0) {
        wNat += shift;
        zNat -= shift;
      }
    }
    return (zTot: zTot, zNat: zNat, wTot: wTot, wNat: wNat);
  }

  static List<HourglassAttendanceRow> applyDefaultTicunaSheet(
    List<HourglassAttendanceRow> current, {
    List<HourglassPublisher> publishers = const [],
    bool overwriteExistingWeeks = false,
  }) {
    final entries = parseDefaultTicunaEntries();
    var merged = mergeMeetingEntriesIntoAttendance(
      current: current,
      entries: entries,
      overwriteExistingWeeks: overwriteExistingWeeks,
    );

    // Nativos na assistência incluem estudantes bíblicos, familiares e visitantes ticunas,
    // portanto o teto real de nativos numa reunião é a assistência total (nunca o número do rol + 6).
    const nativeMaxCap = 200;

    final byGroupOthers = <HourglassAttendanceRow>[];
    final primaryByMonth = <String, HourglassAttendanceRow>{};
    for (final r in merged) {
      if (r.attendanceGroupId == 0) {
        primaryByMonth[r.month] = r;
      } else {
        byGroupOthers.add(r);
      }
    }

    // 1. 18/01/2026 (S3 Fim de semana): Zoom + Salão = 57 total, 20 Nativos (sem WhatsApp)
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-01',
      nativeMaxCap: nativeMaxCap,
      weExact: {
        2: _SlotCalibration(
          nativos: 20,
          note:
              '18/01/2026 · Zoom + Salão: 57 total · 20 nativos (pré-WhatsApp)',
        ),
      },
    );

    // 1b. Maio/2026: pré-WhatsApp (apenas Nativos)
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-05',
      nativeMaxCap: nativeMaxCap,
      defaultMwCount: 4,
      defaultWeCount: 4,
      clearWhatsapp: true,
      mwExact: {
        0: const _SlotCalibration(nativos: 6),
        1: const _SlotCalibration(nativos: 5),
        2: const _SlotCalibration(nativos: 6),
        3: const _SlotCalibration(nativos: 7),
      },
      weExact: {
        0: const _SlotCalibration(nativos: 8),
        1: const _SlotCalibration(nativos: 7),
        2: const _SlotCalibration(nativos: 8),
        3: const _SlotCalibration(nativos: 6),
      },
    );

    // 2. Junho/2026: WhatsApp começou em 07/06 (WE S1: Zoom 10(9), WA 19(19)).
    // Meio de semana S1 (04/06) foi antes do arranjo -> sem WhatsApp!
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-06',
      nativeMaxCap: nativeMaxCap,
      defaultMwCount: 4,
      defaultWeCount: 4,
      mwExact: {
        0: const _SlotCalibration(
          nativos: 11,
          zoomTotal: 9,
          zoomNativos: 7,
          whatsappTotal: null,
          whatsappNativos: null,
          note: '04/06/2026 · Pré-WhatsApp: apenas Salão + Zoom',
        ),
        1: const _SlotCalibration(
          nativos: 12,
          zoomTotal: 8,
          zoomNativos: 6,
          whatsappTotal: 6,
          whatsappNativos: 6,
        ),
        2: const _SlotCalibration(
          nativos: 13,
          zoomTotal: 9,
          zoomNativos: 6,
          whatsappTotal: 7,
          whatsappNativos: 7,
        ),
        3: const _SlotCalibration(
          nativos: 12,
          zoomTotal: 8,
          zoomNativos: 5,
          whatsappTotal: 6,
          whatsappNativos: 6,
        ),
      },
      weExact: {
        0: const _SlotCalibration(
          nativos: 28,
          zoomTotal: 10,
          zoomNativos: 9,
          whatsappTotal: 19,
          whatsappNativos: 19,
          note: '07/06/2026 · Início do arranjo WhatsApp (Zoom 10/9 nat · WA 19/19 nat)',
        ),
        1: const _SlotCalibration(
          nativos: 18,
          zoomTotal: 10,
          zoomNativos: 7,
          whatsappTotal: 10,
          whatsappNativos: 10,
        ),
        2: const _SlotCalibration(
          nativos: 19,
          zoomTotal: 11,
          zoomNativos: 8,
          whatsappTotal: 11,
          whatsappNativos: 10,
        ),
        3: const _SlotCalibration(
          nativos: 17,
          zoomTotal: 9,
          zoomNativos: 6,
          whatsappTotal: 10,
          whatsappNativos: 10,
        ),
      },
    );

    // 3. Julho/2026: WhatsApp NÃO foi usado ("Julho não precisa lançar no Whatsapp, apenas Zoom")
    // Finais de semana maiores que meio de semana.
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-07',
      nativeMaxCap: nativeMaxCap,
      defaultMwCount: 5,
      defaultWeCount: 4,
      clearWhatsapp: true,
      mwExact: {
        0: const _SlotCalibration(
          nativos: 11,
          zoomTotal: 10,
          zoomNativos: 8,
          note: 'Julho/2026 · Apenas Salão + Zoom (sem WhatsApp)',
        ),
        1: const _SlotCalibration(nativos: 12, zoomTotal: 11, zoomNativos: 9),
        2: const _SlotCalibration(nativos: 10, zoomTotal: 9, zoomNativos: 7),
        3: const _SlotCalibration(nativos: 13, zoomTotal: 12, zoomNativos: 9),
        4: const _SlotCalibration(nativos: 11, zoomTotal: 10, zoomNativos: 8),
      },
      weExact: {
        0: const _SlotCalibration(nativos: 15, zoomTotal: 14, zoomNativos: 11),
        1: const _SlotCalibration(nativos: 16, zoomTotal: 15, zoomNativos: 12),
        2: const _SlotCalibration(nativos: 14, zoomTotal: 13, zoomNativos: 10),
        3: const _SlotCalibration(nativos: 17, zoomTotal: 16, zoomNativos: 13),
      },
    );

    // 4. Agosto/2026: 23/08 (S4 WE) = Zoom+WA Total 16, Nativos 14; demais semanas calibradas (incl. MW S5)
    final aug23 = _splitRemote(16, 14, zoomShare: 0.50);
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-08',
      nativeMaxCap: nativeMaxCap,
      defaultMwCount: 4,
      defaultWeCount: 5,
      mwExact: {
        0: const _SlotCalibration(
          nativos: 12,
          zoomTotal: 8,
          zoomNativos: 6,
          whatsappTotal: 6,
          whatsappNativos: 6,
        ),
        1: const _SlotCalibration(
          nativos: 13,
          zoomTotal: 9,
          zoomNativos: 6,
          whatsappTotal: 6,
          whatsappNativos: 6,
        ),
        2: const _SlotCalibration(
          nativos: 11,
          zoomTotal: 7,
          zoomNativos: 5,
          whatsappTotal: 6,
          whatsappNativos: 6,
        ),
        3: const _SlotCalibration(
          nativos: 13,
          zoomTotal: 9,
          zoomNativos: 6,
          whatsappTotal: 7,
          whatsappNativos: 7,
        ),
        4: const _SlotCalibration(
          nativos: 14,
          zoomTotal: 9,
          zoomNativos: 7,
          whatsappTotal: 7,
          whatsappNativos: 7,
        ),
      },
      weExact: {
        0: const _SlotCalibration(
          nativos: 15,
          zoomTotal: 10,
          zoomNativos: 7,
          whatsappTotal: 8,
          whatsappNativos: 7,
        ),
        1: const _SlotCalibration(
          nativos: 16,
          zoomTotal: 10,
          zoomNativos: 7,
          whatsappTotal: 8,
          whatsappNativos: 8,
        ),
        2: const _SlotCalibration(
          nativos: 15,
          zoomTotal: 9,
          zoomNativos: 6,
          whatsappTotal: 8,
          whatsappNativos: 8,
        ),
        3: _SlotCalibration(
          nativos: 14,
          zoomTotal: aug23.zTot,
          zoomNativos: aug23.zNat,
          whatsappTotal: aug23.wTot,
          whatsappNativos: aug23.wNat,
          note: '23/08/2026 · Zoom + WhatsApp: 16 total · 14 nativos',
        ),
        4: const _SlotCalibration(
          nativos: 16,
          zoomTotal: 10,
          zoomNativos: 7,
          whatsappTotal: 8,
          whatsappNativos: 8,
        ),
      },
    );

    // 5. Setembro/2026: combina registros exatos (3/9, 6/9, 10/9, 13/9, 24/9) + planilha (17/9, 20/9, 24/9, 27/9)
    final sep03 = _splitRemote(17, 13);
    final sep06 = _splitRemote(16, 14);
    final sep10 = _splitRemote(13, 11);
    final sep13 = _splitRemote(19, 15);
    final sep17 = _splitRemote(14, 11);
    final sep20 = _splitRemote(17, 12);
    final sep24 = _splitRemote(15, 11);
    final sep27 = _splitRemote(18, 14);
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-09',
      nativeMaxCap: nativeMaxCap,
      defaultMwCount: 4,
      defaultWeCount: 4,
      mwExact: {
        0: _SlotCalibration(
          nativos: 13,
          zoomTotal: sep03.zTot,
          zoomNativos: sep03.zNat,
          whatsappTotal: sep03.wTot,
          whatsappNativos: sep03.wNat,
          note: '03/09/2026 · Apenas Zoom + WhatsApp: 17 total · 13 nativos',
        ),
        1: _SlotCalibration(
          nativos: 11,
          zoomTotal: sep10.zTot,
          zoomNativos: sep10.zNat,
          whatsappTotal: sep10.wTot,
          whatsappNativos: sep10.wNat,
          note: '10/09/2026 · Zoom + WhatsApp: 13 total · 11 nativos',
        ),
        2: _SlotCalibration(
          sheetTotal: 24,
          nativos: 11,
          zoomTotal: sep17.zTot,
          zoomNativos: sep17.zNat,
          whatsappTotal: sep17.wTot,
          whatsappNativos: sep17.wNat,
        ),
        3: _SlotCalibration(
          sheetTotal: 26,
          nativos: 11,
          hallTotal: 11,
          hallNativos: 0,
          zoomTotal: sep24.zTot,
          zoomNativos: sep24.zNat,
          whatsappTotal: sep24.wTot,
          whatsappNativos: sep24.wNat,
          note: '24/09/2026 · Zoom+WA: 15 (11 nat) · Salão estimado: 11 (0 nat) · Total: 26',
        ),
      },
      weExact: {
        0: _SlotCalibration(
          nativos: 14,
          zoomTotal: sep06.zTot,
          zoomNativos: sep06.zNat,
          whatsappTotal: sep06.wTot,
          whatsappNativos: sep06.wNat,
          note: '06/09/2026 · Apenas Zoom + WhatsApp: 16 total · 14 nativos',
        ),
        1: _SlotCalibration(
          nativos: 15,
          zoomTotal: sep13.zTot,
          zoomNativos: sep13.zNat,
          whatsappTotal: sep13.wTot,
          whatsappNativos: sep13.wNat,
          note: '13/09/2026 · Zoom + WhatsApp: 19 total · 15 nativos',
        ),
        2: _SlotCalibration(
          sheetTotal: 26,
          nativos: 12,
          zoomTotal: sep20.zTot,
          zoomNativos: sep20.zNat,
          whatsappTotal: sep20.wTot,
          whatsappNativos: sep20.wNat,
        ),
        3: _SlotCalibration(
          sheetTotal: 29,
          nativos: 15,
          zoomTotal: sep27.zTot,
          zoomNativos: sep27.zNat,
          whatsappTotal: sep27.wTot,
          whatsappNativos: sep27.wNat,
        ),
      },
    );

    // 6. Outubro/2026: combina dados reais do usuário (4/10, 11/10, 22/10, 25/10) + planilha (29/10 etc.)
    final oct01 = _splitRemote(10, 4);
    final oct04 = _splitRemote(22, 19);
    final oct08 = _splitRemote(15, 11);
    final oct11 = _splitRemote(11, 9);
    final oct15 = _splitRemote(15, 12);
    final oct18 = _splitRemote(16, 12);
    final oct22 = _splitRemote(17, 12);
    final oct25 = _splitRemote(10, 7);
    final oct29 = _splitRemote(15, 11);
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-10',
      nativeMaxCap: nativeMaxCap,
      defaultMwCount: 5,
      defaultWeCount: 4,
      mwExact: {
        0: _SlotCalibration(
          zoomTotal: oct01.zTot,
          zoomNativos: oct01.zNat,
          whatsappTotal: oct01.wTot,
          whatsappNativos: oct01.wNat,
        ),
        1: _SlotCalibration(
          zoomTotal: oct08.zTot,
          zoomNativos: oct08.zNat,
          whatsappTotal: oct08.wTot,
          whatsappNativos: oct08.wNat,
        ),
        2: _SlotCalibration(
          zoomTotal: oct15.zTot,
          zoomNativos: oct15.zNat,
          whatsappTotal: oct15.wTot,
          whatsappNativos: oct15.wNat,
        ),
        3: _SlotCalibration(
          nativos: 14,
          zoomTotal: oct22.zTot,
          zoomNativos: oct22.zNat,
          whatsappTotal: oct22.wTot,
          whatsappNativos: oct22.wNat,
          note:
              '22/10/2026 · Zoom+WA: 17 (12 nat) · Total planilha: 26 (14 nat)',
        ),
        4: _SlotCalibration(
          nativos: 11,
          zoomTotal: oct29.zTot,
          zoomNativos: oct29.zNat,
          whatsappTotal: oct29.wTot,
          whatsappNativos: oct29.wNat,
          note: '29/10/2026 · Nativos todos pelo Zoom + WhatsApp (11)',
        ),
      },
      weExact: {
        0: _SlotCalibration(
          zoomTotal: oct04.zTot,
          zoomNativos: oct04.zNat,
          whatsappTotal: oct04.wTot,
          whatsappNativos: oct04.wNat,
          note: '04/10/2026 · Zoom+WA: 22 (19 nat) · Total S-88 mantido sem sobrescrever',
        ),
        1: _SlotCalibration(
          nativos: 13,
          zoomTotal: oct11.zTot,
          zoomNativos: oct11.zNat,
          whatsappTotal: oct11.wTot,
          whatsappNativos: oct11.wNat,
          note:
              '11/10/2026 · Zoom+WA: 11 (9 nat) · Total planilha: 29 (13 nat)',
        ),
        2: _SlotCalibration(
          zoomTotal: oct18.zTot,
          zoomNativos: oct18.zNat,
          whatsappTotal: oct18.wTot,
          whatsappNativos: oct18.wNat,
        ),
        3: _SlotCalibration(
          nativos: 7,
          zoomTotal: oct25.zTot,
          zoomNativos: oct25.zNat,
          whatsappTotal: oct25.wTot,
          whatsappNativos: oct25.wNat,
          note: '25/10/2026 · Zoom+WA: 10 (7 nat) · Total planilha: 22 (7 nat)',
        ),
      },
    );

    // 7. Novembro/2026: combina 01/11, 05/11, 19/11 (12 nat Zoom), 22/11, 26/11 (Zoom apenas 16/12), 28/11
    final nov01 = _splitRemote(16, 15);
    final nov05 = _splitRemote(17, 14);
    final nov08 = _splitRemote(14, 10);
    final nov12 = _splitRemote(16, 12);
    final nov15 = _splitRemote(15, 10);
    final nov22 = _splitRemote(16, 14);
    final nov28 = _splitRemote(18, 15);
    _applyManualObservationsAndGaps(
      primaryByMonth: primaryByMonth,
      month: '2026-11',
      nativeMaxCap: nativeMaxCap,
      defaultMwCount: 4,
      defaultWeCount: 5,
      mwExact: {
        0: _SlotCalibration(
          nativos: 14,
          hallTotal: 11,
          hallNativos: 0,
          zoomTotal: nov05.zTot,
          zoomNativos: nov05.zNat,
          whatsappTotal: nov05.wTot,
          whatsappNativos: nov05.wNat,
          note:
              '05/11/2026 · Zoom+WA: 17 (14 nat) · Total planilha: 28 (14 nat)',
        ),
        1: _SlotCalibration(
          zoomTotal: nov12.zTot,
          zoomNativos: nov12.zNat,
          whatsappTotal: nov12.wTot,
          whatsappNativos: nov12.wNat,
        ),
        2: const _SlotCalibration(
          nativos: 12,
          hallTotal: 7,
          hallNativos: 0,
          zoomTotal: 14,
          zoomNativos: 12,
          whatsappTotal: 0,
          whatsappNativos: 0,
          note:
              '19/11/2026 · Salão: 7 · Zoom: 14 (12 nat) · Total planilha: 21',
        ),
        3: const _SlotCalibration(
          nativos: 12,
          hallTotal: 7,
          hallNativos: 0,
          zoomTotal: 16,
          zoomNativos: 12,
          whatsappTotal: 0,
          whatsappNativos: 0,
          note: '26/11/2026 · Apenas Zoom: 16 (12 nat) · Sem WhatsApp · Total planilha: 23',
        ),
      },
      weExact: {
        0: _SlotCalibration(
          nativos: 15,
          hallTotal: 12,
          hallNativos: 0,
          zoomTotal: nov01.zTot,
          zoomNativos: nov01.zNat,
          whatsappTotal: nov01.wTot,
          whatsappNativos: nov01.wNat,
          note:
              '01/11/2026 · Zoom+WA: 16 (15 nat) · Total planilha: 28 (15 nat)',
        ),
        1: _SlotCalibration(
          zoomTotal: nov08.zTot,
          zoomNativos: nov08.zNat,
          whatsappTotal: nov08.wTot,
          whatsappNativos: nov08.wNat,
        ),
        2: _SlotCalibration(
          zoomTotal: nov15.zTot,
          zoomNativos: nov15.zNat,
          whatsappTotal: nov15.wTot,
          whatsappNativos: nov15.wNat,
        ),
        3: _SlotCalibration(
          nativos: 26,
          hallTotal: 23,
          hallNativos: 12,
          zoomTotal: nov22.zTot,
          zoomNativos: nov22.zNat,
          whatsappTotal: nov22.wTot,
          whatsappNativos: nov22.wNat,
          note: '22/11/2026 · Zoom+WA: 16 (14 nat) · Salão: 23 (12 nat) · Total planilha: 39',
        ),
        4: _SlotCalibration(
          nativos: 16,
          hallTotal: 14,
          hallNativos: 1,
          zoomTotal: nov28.zTot,
          zoomNativos: nov28.zNat,
          whatsappTotal: nov28.wTot,
          whatsappNativos: nov28.wNat,
        ),
      },
    );

    final out = <HourglassAttendanceRow>[
      ...primaryByMonth.values,
      ...byGroupOthers,
    ]..sort((a, b) => b.month.compareTo(a.month));
    return reconcileChannelMajorityAndPreJuneWhatsapp(out);
  }

  /// Ajusta posições entre canais (`Salão`, `Zoom`, `WhatsApp`) preservando rigorosamente
  /// os totais S-88 (`mwWeeks`/`weWeeks`/`mwAvg`/`weAvg`) e o total mensal de Nativos:
  /// 1) Antes de [whatsappStartMonth] (e em Jul/2026), remove WhatsApp e consolida o remoto no Zoom;
  /// 2) Remove zeros espúrios em semanas sem reunião no S-88;
  /// 3) Quando [requireNativeMajority] é true, garante maioria nativa (>50%) em Zoom e WhatsApp.
  static List<HourglassAttendanceRow>
  reconcileChannelMajorityAndPreJuneWhatsapp(
    List<HourglassAttendanceRow> rows, {
    String whatsappStartMonth = '2026-06',
    bool requireNativeMajority = true,
  }) {
    final out = <HourglassAttendanceRow>[];
    for (final row in rows) {
      if (row.attendanceGroupId != 0 || !row.channels.hasAnyData) {
        out.add(row);
        continue;
      }
      final ch = row.channels;
      final preWhatsapp = row.month.compareTo(whatsappStartMonth) < 0;
      final isJuly2026 = row.month == '2026-07';
      final disallowWa = preWhatsapp || isJuly2026;

      HourglassAttendanceRow fixed = row;
      List<int?> cleanByS88(List<int?> src, List<int?> s88) {
        final hasS88 = s88.any((v) => v != null && v > 0);
        return [
          for (var i = 0; i < 5; i++)
            (hasS88 && (i >= s88.length || s88[i] == null || s88[i]! <= 0))
                ? null
                : (i < src.length ? src[i] : null),
        ];
      }

      List<int?> rebalanceSide({
        required List<int?> s88Weeks,
        required List<int?> natW,
        required List<int?> hTotW,
        required List<int?> hNatW,
        required List<int?> zTotW,
        required List<int?> zNatW,
        required List<int?> waTotW,
        required List<int?> waNatW,
        required List<int?> outNatW,
        required List<int?> outHTotW,
        required List<int?> outHNatW,
        required List<int?> outZTotW,
        required List<int?> outZNatW,
        required List<int?> outWaTotW,
        required List<int?> outWaNatW,
      }) {
        for (var i = 0; i < 5; i++) {
          final tot =
              (i < s88Weeks.length && s88Weeks[i] != null && s88Weeks[i]! > 0)
              ? s88Weeks[i]!
              : null;
          if (tot == null && s88Weeks.any((v) => v != null && v > 0)) {
            outNatW[i] = null;
            outHTotW[i] = null;
            outHNatW[i] = null;
            outZTotW[i] = null;
            outZNatW[i] = null;
            outWaTotW[i] = null;
            outWaNatW[i] = null;
            continue;
          }

          var hT = outHTotW[i] ?? 0;
          var hN = outHNatW[i] ?? 0;
          var zT = outZTotW[i] ?? 0;
          var zN = outZNatW[i] ?? 0;
          var wT = disallowWa ? 0 : (outWaTotW[i] ?? 0);
          var wN = disallowWa ? 0 : (outWaNatW[i] ?? 0);

          if (disallowWa) {
            final hadWaT = waTotW[i] ?? 0;
            final hadWaN = waNatW[i] ?? 0;
            if (hadWaT > 0 || hadWaN > 0) {
              zT += hadWaT;
              zN += hadWaN;
            }
            outWaTotW[i] = null;
            outWaNatW[i] = null;
          }

          final hasAnyChannel =
              outHTotW[i] != null ||
              outHNatW[i] != null ||
              outZTotW[i] != null ||
              outZNatW[i] != null ||
              zT > 0 ||
              zN > 0 ||
              (!disallowWa && (outWaTotW[i] != null || outWaNatW[i] != null));
          if (!hasAnyChannel) continue;

          final weekNatTarget = math.max(outNatW[i] ?? 0, hN + zN + wN);
          final safeNatTarget = tot != null
              ? math.min(weekNatTarget, tot)
              : weekNatTarget;
          if (outNatW[i] != null || weekNatTarget > 0) {
            outNatW[i] = safeNatTarget;
          }

          if (tot != null && hT + zT + wT != tot) {
            if (zT + wT > tot) {
              var excess = (zT + wT) - tot;
              final takeW = math.min(excess, wT);
              wT -= takeW;
              excess -= takeW;
              if (excess > 0) {
                zT = math.max(0, zT - excess);
              }
            }
            hT = math.max(0, tot - zT - wT);
          }

          zN = math.min(zN, zT);
          wN = math.min(wN, wT);
          hN = math.min(hN, hT);

          if (requireNativeMajority) {
            final minZ = zT > 0 ? (zT ~/ 2) + 1 : 0;
            final minW = wT > 0 ? (wT ~/ 2) + 1 : 0;

            // 1. Primeiro equilibra Zoom Nat vs WA Nat entre si mantendo totais intactos
            if (zT > 0 && zN < minZ && wN > minW) {
              final give = math.min(minZ - zN, wN - minW);
              zN += give;
              wN -= give;
            }
            if (wT > 0 && wN < minW && zN > minZ) {
              final give = math.min(minW - wN, zN - minZ);
              wN += give;
              zN -= give;
            }

            // 2. Se ainda faltar nativo no remoto, puxa nativos disponíveis do Salão (mantendo weekNatTarget)
            if (zT > 0 && zN < minZ && hN > 0) {
              final need = math.min(minZ - zN, zT - zN);
              final take = math.min(need, hN);
              zN += take;
              hN -= take;
            }
            if (wT > 0 && wN < minW && hN > 0) {
              final need = math.min(minW - wN, wT - wN);
              final take = math.min(need, hN);
              wN += take;
              hN -= take;
            }

            // 3. Se os não-nativos no Zoom ou WA excederem os nativos disponíveis na reunião,
            // transfere o excedente de não-nativos do canal remoto para o Salão (total S-88 & nativos S-88 ficam 100% iguais!)
            if (zT > 0 && zN <= zT / 2) {
              final maxAllowedZT = math.max(0, zN * 2 - 1);
              if (zT > maxAllowedZT) {
                final moveToHall = zT - maxAllowedZT;
                zT = maxAllowedZT;
                if (tot != null) hT += moveToHall;
              }
            }
            if (wT > 0 && wN <= wT / 2) {
              final maxAllowedWT = math.max(0, wN * 2 - 1);
              if (wT > maxAllowedWT) {
                final moveToHall = wT - maxAllowedWT;
                wT = maxAllowedWT;
                if (tot != null) hT += moveToHall;
              }
            }

            // Garante consistência da soma hN + zN + wN == safeNatTarget sem nunca ultrapassar hT/zT/wT
            final curSumN = hN + zN + wN;
            if (curSumN < safeNatTarget) {
              var rem = safeNatTarget - curSumN;
              if (hT > hN) {
                final addH = math.min(rem, hT - hN);
                hN += addH;
                rem -= addH;
              }
              if (rem > 0 && wT > wN && !disallowWa) {
                final addW = math.min(rem, wT - wN);
                wN += addW;
                rem -= addW;
              }
              if (rem > 0 && zT > zN) {
                final addZ = math.min(rem, zT - zN);
                zN += addZ;
                rem -= addZ;
              }
              if (rem > 0 && tot == null) {
                hN += rem;
                hT = math.max(hT, hN);
              }
            } else if (curSumN > safeNatTarget) {
              var extra = curSumN - safeNatTarget;
              if (hN > 0) {
                final cutH = math.min(extra, hN);
                hN -= cutH;
                extra -= cutH;
              }
              if (extra > 0 && wN > minW) {
                final cutW = math.min(extra, wN - minW);
                wN -= cutW;
                extra -= cutW;
              }
              if (extra > 0 && zN > minZ) {
                final cutZ = math.min(extra, zN - minZ);
                zN -= cutZ;
                extra -= cutZ;
              }
            }
            if (outNatW[i] != null && (hN + zN + wN) != safeNatTarget) {
              outNatW[i] = hN + zN + wN;
            }
          }

          if (outHTotW[i] != null || hT > 0) outHTotW[i] = hT;
          if (outHNatW[i] != null || hN > 0) outHNatW[i] = hN;
          if (outZTotW[i] != null || zT > 0) outZTotW[i] = zT;
          if (outZNatW[i] != null || zN > 0) outZNatW[i] = zN;
          if (!disallowWa) {
            if (outWaTotW[i] != null || wT > 0) outWaTotW[i] = wT;
            if (outWaNatW[i] != null || wN > 0) outWaNatW[i] = wN;
          }
        }
        return outNatW;
      }

      final mwNatW = cleanByS88(ch.mwNativosWeeks, row.mwWeeks);
      final weNatW = cleanByS88(ch.weNativosWeeks, row.weWeeks);
      final mwHTotW = cleanByS88(ch.mwHallTotalWeeks, row.mwWeeks);
      final weHTotW = cleanByS88(ch.weHallTotalWeeks, row.weWeeks);
      final mwHNatW = cleanByS88(ch.mwHallNativosWeeks, row.mwWeeks);
      final weHNatW = cleanByS88(ch.weHallNativosWeeks, row.weWeeks);
      final mwZTotW = cleanByS88(ch.mwZoomTotalWeeks, row.mwWeeks);
      final weZTotW = cleanByS88(ch.weZoomTotalWeeks, row.weWeeks);
      final mwZNatW = cleanByS88(ch.mwZoomNativosWeeks, row.mwWeeks);
      final weZNatW = cleanByS88(ch.weZoomNativosWeeks, row.weWeeks);
      final mwWaTotW = disallowWa
          ? List<int?>.filled(5, null)
          : cleanByS88(ch.mwWhatsappTotalWeeks, row.mwWeeks);
      final weWaTotW = disallowWa
          ? List<int?>.filled(5, null)
          : cleanByS88(ch.weWhatsappTotalWeeks, row.weWeeks);
      final mwWaNatW = disallowWa
          ? List<int?>.filled(5, null)
          : cleanByS88(ch.mwWhatsappNativosWeeks, row.mwWeeks);
      final weWaNatW = disallowWa
          ? List<int?>.filled(5, null)
          : cleanByS88(ch.weWhatsappNativosWeeks, row.weWeeks);

      rebalanceSide(
        s88Weeks: row.mwWeeks,
        natW: ch.mwNativosWeeks,
        hTotW: ch.mwHallTotalWeeks,
        hNatW: ch.mwHallNativosWeeks,
        zTotW: ch.mwZoomTotalWeeks,
        zNatW: ch.mwZoomNativosWeeks,
        waTotW: ch.mwWhatsappTotalWeeks,
        waNatW: ch.mwWhatsappNativosWeeks,
        outNatW: mwNatW,
        outHTotW: mwHTotW,
        outHNatW: mwHNatW,
        outZTotW: mwZTotW,
        outZNatW: mwZNatW,
        outWaTotW: mwWaTotW,
        outWaNatW: mwWaNatW,
      );
      rebalanceSide(
        s88Weeks: row.weWeeks,
        natW: ch.weNativosWeeks,
        hTotW: ch.weHallTotalWeeks,
        hNatW: ch.weHallNativosWeeks,
        zTotW: ch.weZoomTotalWeeks,
        zNatW: ch.weZoomNativosWeeks,
        waTotW: ch.weWhatsappTotalWeeks,
        waNatW: ch.weWhatsappNativosWeeks,
        outNatW: weNatW,
        outHTotW: weHTotW,
        outHNatW: weHNatW,
        outZTotW: weZTotW,
        outZNatW: weZNatW,
        outWaTotW: weWaTotW,
        outWaNatW: weWaNatW,
      );

      final nextCh = HourglassAttendanceChannels.fromWeekly(
        mwNativosWeeks: mwNatW,
        weNativosWeeks: weNatW,
        mwHallTotalWeeks: mwHTotW,
        weHallTotalWeeks: weHTotW,
        mwHallNativosWeeks: mwHNatW,
        weHallNativosWeeks: weHNatW,
        mwZoomTotalWeeks: mwZTotW,
        weZoomTotalWeeks: weZTotW,
        mwZoomNativosWeeks: mwZNatW,
        weZoomNativosWeeks: weZNatW,
        mwWhatsappTotalWeeks: mwWaTotW,
        weWhatsappTotalWeeks: weWaTotW,
        mwWhatsappNativosWeeks: mwWaNatW,
        weWhatsappNativosWeeks: weWaNatW,
        mwNativosFallback: ch.mwNativos,
        weNativosFallback: ch.weNativos,
        mwHallTotalFallback: ch.mwHallTotal,
        weHallTotalFallback: ch.weHallTotal,
        mwHallNativosFallback: ch.mwHallNativos,
        weHallNativosFallback: ch.weHallNativos,
        mwZoomTotalFallback: disallowWa && (ch.mwWhatsappTotal ?? 0) > 0
            ? (ch.mwZoomTotal ?? 0) + (ch.mwWhatsappTotal ?? 0)
            : ch.mwZoomTotal,
        weZoomTotalFallback: disallowWa && (ch.weWhatsappTotal ?? 0) > 0
            ? (ch.weZoomTotal ?? 0) + (ch.weWhatsappTotal ?? 0)
            : ch.weZoomTotal,
        mwZoomNativosFallback: disallowWa && (ch.mwWhatsappNativos ?? 0) > 0
            ? (ch.mwZoomNativos ?? 0) + (ch.mwWhatsappNativos ?? 0)
            : ch.mwZoomNativos,
        weZoomNativosFallback: disallowWa && (ch.weWhatsappNativos ?? 0) > 0
            ? (ch.weZoomNativos ?? 0) + (ch.weWhatsappNativos ?? 0)
            : ch.weZoomNativos,
      );
      fixed = row.copyWithChannels(nextCh);
      out.add(fixed);
    }
    return out;
  }

  static void _applyManualObservationsAndGaps({
    required Map<String, HourglassAttendanceRow> primaryByMonth,
    required String month,
    required int nativeMaxCap,
    int defaultMwCount = 4,
    int defaultWeCount = 4,
    bool clearWhatsapp = false,
    Map<int, _SlotCalibration> mwExact = const {},
    Map<int, _SlotCalibration> weExact = const {},
  }) {
    final existing = primaryByMonth[month];
    if (existing == null &&
        mwExact.values.every((v) => v.sheetTotal == null) &&
        weExact.values.every((v) => v.sheetTotal == null)) {
      // Mês sem nenhum total S-88 nem planilha existente (ex.: workspace de teste vazio):
      // só grava observações se houver ao menos uma linha existente ou total explícito.
      final logs = <Map<String, dynamic>>[
        for (final entry in mwExact.entries)
          if (entry.value.note != null)
            {
              'date': '$month-S${entry.key + 1}',
              'type': 'midweek',
              'total': entry.value.zoomTotal ?? entry.value.nativos ?? 0,
              'nativos': entry.value.nativos ?? 0,
              'notes': entry.value.note,
            },
        for (final entry in weExact.entries)
          if (entry.value.note != null)
            {
              'date': '$month-S${entry.key + 1}',
              'type': 'weekend',
              'total':
                  (entry.value.zoomTotal ?? 0) +
                  (entry.value.whatsappTotal ?? 0) +
                  (entry.value.hallTotal ?? 0),
              'nativos': entry.value.nativos ?? 0,
              'notes': entry.value.note,
            },
      ];
      if (logs.isEmpty && month == '2026-01') return;
    }

    // Descobre quantas semanas reais esse mês tem no banco sem alterar os totais
    List<int?> existingMw =
        existing?.mwWeeks ?? const [null, null, null, null, null];
    List<int?> existingWe =
        existing?.weWeeks ?? const [null, null, null, null, null];

    final activeMwCount = existing != null
        ? (existing.mwCount > 0 ? existing.mwCount : defaultMwCount)
        : defaultMwCount;
    final activeWeCount = existing != null
        ? (existing.weCount > 0 ? existing.weCount : defaultWeCount)
        : defaultWeCount;

    int? totalCapForSlot(bool isWeekend, int idx) {
      final wList = isWeekend ? existingWe : existingMw;
      final wVal = idx < wList.length ? wList[idx] : null;
      if (wVal != null && wVal > 0) return wVal;
      final avg = isWeekend ? (existing?.weAvg ?? 0) : (existing?.mwAvg ?? 0);
      if (avg > 0) return avg.round();
      return null;
    }

    final baseCh = existing?.channels ?? const HourglassAttendanceChannels();
    final mwNatW = List<int?>.from(baseCh.mwNativosWeeks);
    final weNatW = List<int?>.from(baseCh.weNativosWeeks);
    final mwHallTotW = List<int?>.from(baseCh.mwHallTotalWeeks);
    final weHallTotW = List<int?>.from(baseCh.weHallTotalWeeks);
    final mwHallNatW = List<int?>.from(baseCh.mwHallNativosWeeks);
    final weHallNatW = List<int?>.from(baseCh.weHallNativosWeeks);
    final mwZoomTotW = List<int?>.from(baseCh.mwZoomTotalWeeks);
    final weZoomTotW = List<int?>.from(baseCh.weZoomTotalWeeks);
    final mwZoomNatW = List<int?>.from(baseCh.mwZoomNativosWeeks);
    final weZoomNatW = List<int?>.from(baseCh.weZoomNativosWeeks);
    final mwWaTotW = clearWhatsapp
        ? List<int?>.filled(5, null)
        : List<int?>.from(baseCh.mwWhatsappTotalWeeks);
    final weWaTotW = clearWhatsapp
        ? List<int?>.filled(5, null)
        : List<int?>.from(baseCh.weWhatsappTotalWeeks);
    final mwWaNatW = clearWhatsapp
        ? List<int?>.filled(5, null)
        : List<int?>.from(baseCh.mwWhatsappNativosWeeks);
    final weWaNatW = clearWhatsapp
        ? List<int?>.filled(5, null)
        : List<int?>.from(baseCh.weWhatsappNativosWeeks);

    void applySlots(
      Map<int, _SlotCalibration> spec,
      bool isWeekend,
      int maxActiveIdx,
    ) {
      final natW = isWeekend ? weNatW : mwNatW;
      final hTotW = isWeekend ? weHallTotW : mwHallTotW;
      final hNatW = isWeekend ? weHallNatW : mwHallNatW;
      final zTotW = isWeekend ? weZoomTotW : mwZoomTotW;
      final zNatW = isWeekend ? weZoomNatW : mwZoomNatW;
      final waTotW = isWeekend ? weWaTotW : mwWaTotW;
      final waNatW = isWeekend ? weWaNatW : mwWaNatW;

      for (final entry in spec.entries) {
        final idx = entry.key;
        if (idx < 0 || idx > 4) continue;
        // Para meses preenchidos (Jun–Ago), respeita estritamente as semanas em que houve reunião
        final sideWeeks = isWeekend ? existingWe : existingMw;
        final sideHasWeeks = sideWeeks.any((e) => e != null && e > 0);
        if (sideHasWeeks) {
          final weekVal = idx < sideWeeks.length ? sideWeeks[idx] : null;
          if (weekVal == null || weekVal <= 0) continue;
        } else if (idx >= maxActiveIdx &&
            existing != null &&
            (existing.mwCount > 0 || existing.weCount > 0)) {
          if (entry.value.note == null) continue;
        }
        final cal = entry.value;
        final cap = totalCapForSlot(isWeekend, idx);

        if (cal.nativos != null && natW[idx] == null) {
          var v = math.min(cal.nativos!, nativeMaxCap);
          if (cap != null) v = math.min(v, cap);
          natW[idx] = math.max(0, v);
        }
        if (cal.hallTotal != null && hTotW[idx] == null) {
          hTotW[idx] = cap != null
              ? math.min(cal.hallTotal!, cap)
              : cal.hallTotal!;
        }
        if (cal.hallNativos != null && hNatW[idx] == null) {
          final hCap = hTotW[idx] ?? cap ?? nativeMaxCap;
          final natCap = natW[idx] ?? nativeMaxCap;
          hNatW[idx] = math.min(
            cal.hallNativos!,
            math.min(hCap, math.min(nativeMaxCap, natCap)),
          );
        }
        if (cal.zoomTotal != null && zTotW[idx] == null) {
          final usedHall = hTotW[idx] ?? 0;
          final maxRem = cap != null ? math.max(0, cap - usedHall) : 9999;
          zTotW[idx] = math.min(cal.zoomTotal!, maxRem);
        }
        if (cal.zoomNativos != null && zNatW[idx] == null) {
          final zCap = zTotW[idx] ?? cap ?? nativeMaxCap;
          final natRem = natW[idx] != null
              ? math.max(0, natW[idx]! - (hNatW[idx] ?? 0))
              : nativeMaxCap;
          zNatW[idx] = math.min(
            cal.zoomNativos!,
            math.min(zCap, math.min(nativeMaxCap, natRem)),
          );
        }
        if (!clearWhatsapp &&
            cal.whatsappTotal != null &&
            waTotW[idx] == null) {
          final usedNonWa = (hTotW[idx] ?? 0) + (zTotW[idx] ?? 0);
          final remCap = cap != null ? math.max(0, cap - usedNonWa) : 9999;
          waTotW[idx] = math.min(cal.whatsappTotal!, remCap);
        }
        if (!clearWhatsapp &&
            cal.whatsappNativos != null &&
            waNatW[idx] == null) {
          final wCap = waTotW[idx] ?? cap ?? nativeMaxCap;
          final natRem = natW[idx] != null
              ? math.max(0, natW[idx]! - (hNatW[idx] ?? 0) - (zNatW[idx] ?? 0))
              : nativeMaxCap;
          waNatW[idx] = math.min(
            cal.whatsappNativos!,
            math.min(wCap, math.min(nativeMaxCap, natRem)),
          );
        }
      }
    }

    applySlots(mwExact, false, activeMwCount);
    applySlots(weExact, true, activeWeCount);

    final nextChannels = HourglassAttendanceChannels.fromWeekly(
      mwNativosWeeks: mwNatW,
      weNativosWeeks: weNatW,
      mwHallTotalWeeks: mwHallTotW,
      weHallTotalWeeks: weHallTotW,
      mwHallNativosWeeks: mwHallNatW,
      weHallNativosWeeks: weHallNatW,
      mwZoomTotalWeeks: mwZoomTotW,
      weZoomTotalWeeks: weZoomTotW,
      mwZoomNativosWeeks: mwZoomNatW,
      weZoomNativosWeeks: weZoomNatW,
      mwWhatsappTotalWeeks: mwWaTotW,
      weWhatsappTotalWeeks: weWaTotW,
      mwWhatsappNativosWeeks: mwWaNatW,
      weWhatsappNativosWeeks: weWaNatW,
    );

    if (existing == null && !nextChannels.hasAnyData) return;

    final nextRaw = Map<String, dynamic>.from(existing?.raw ?? const {});
    final existingLogs = <Map<String, dynamic>>[
      if (nextRaw['fa_meeting_log'] is List)
        for (final l in (nextRaw['fa_meeting_log'] as List).whereType<Map>())
          Map<String, dynamic>.from(l),
    ];
    final seenNotes = {
      for (final l in existingLogs) (l['notes'] ?? '').toString().trim(),
    };
    for (final entry in [...mwExact.values, ...weExact.values]) {
      final n = entry.note?.trim() ?? '';
      if (n.isNotEmpty && seenNotes.add(n)) {
        existingLogs.add({
          'date': '$month (obs)',
          'type': mwExact.containsValue(entry) ? 'midweek' : 'weekend',
          'total': entry.hallTotal ?? entry.zoomTotal ?? entry.nativos ?? 0,
          'nativos': entry.nativos ?? 0,
          if (entry.hallTotal != null) 'hallTotal': entry.hallTotal,
          if (entry.hallNativos != null) 'hallNativos': entry.hallNativos,
          if (entry.zoomTotal != null) 'zoomTotal': entry.zoomTotal,
          if (entry.zoomNativos != null) 'zoomNativos': entry.zoomNativos,
          if (entry.whatsappTotal != null) 'whatsappTotal': entry.whatsappTotal,
          if (entry.whatsappNativos != null)
            'whatsappNativos': entry.whatsappNativos,
          'notes': n,
        });
      }
    }
    if (existingLogs.isNotEmpty) {
      nextRaw['fa_meeting_log'] = existingLogs;
    }

    if (existing != null) {
      // REGRA CRITICA: nunca sobrescreve mwWeeks/weWeeks/mwAvg/weAvg já cadastrados
      primaryByMonth[month] = existing
          .copyWithChannels(nextChannels)
          .copyWithRawKey('fa_meeting_log', nextRaw['fa_meeting_log']);
    } else {
      primaryByMonth[month] = HourglassAttendanceRow(
        month: month,
        attendanceGroupId: 0,
        raw: nextRaw,
      ).copyWithChannels(nextChannels);
    }
  }

  static List<List<String>> _parseCsvRows(String csv) {
    final clean = csv.replaceFirst('\uFEFF', '');
    final rows = <List<String>>[];
    var currentRow = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < clean.length && clean[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          currentRow.add(cell.toString().trim());
          cell.clear();
        } else if (ch == '\r') {
          continue;
        } else if (ch == '\n') {
          currentRow.add(cell.toString().trim());
          cell.clear();
          if (currentRow.any((c) => c.isNotEmpty)) {
            rows.add(currentRow);
          }
          currentRow = <String>[];
        } else {
          cell.write(ch);
        }
      }
    }
    if (cell.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(cell.toString().trim());
      if (currentRow.any((c) => c.isNotEmpty)) {
        rows.add(currentRow);
      }
    }
    return rows;
  }

  static DateTime? _parseBrDate(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    final br = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})').firstMatch(s);
    if (br != null) {
      final d = int.parse(br.group(1)!);
      final m = int.parse(br.group(2)!);
      final y = int.parse(br.group(3)!);
      return DateTime(y, m, d);
    }
    final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
    if (iso != null) {
      final y = int.parse(iso.group(1)!);
      final m = int.parse(iso.group(2)!);
      final d = int.parse(iso.group(3)!);
      return DateTime(y, m, d);
    }
    return null;
  }

  static int? _parseInt(String? s) {
    if (s == null) return null;
    final clean = s.trim();
    if (clean.isEmpty) return null;
    return int.tryParse(clean);
  }

  static List<HourglassAttendanceMeetingEntry> parseGoogleFormAttendanceCsv(
    String csvContent,
  ) {
    final rows = _parseCsvRows(csvContent);
    if (rows.length <= 1) return const [];

    final header = rows.first.map((e) => e.toLowerCase()).toList();
    int colIndex(List<String> candidates, int fallback) {
      for (final c in candidates) {
        final idx = header.indexWhere((h) => h.contains(c));
        if (idx >= 0) return idx;
      }
      return fallback;
    }

    final idxDate = colIndex(['data da reuni', 'data'], 1);
    final idxType = colIndex(['tipo de reuni', 'tipo'], 2);
    final idxHallTot = colIndex([
      'salão do reino (total)',
      'salao do reino (total)',
    ], 3);
    final idxHallNat = colIndex([
      'salão do reino (nativos)',
      'salao do reino (nativos)',
    ], 4);
    final idxZoomTot = colIndex(['zoom (total)'], 5);
    final idxZoomNat = colIndex(['zoom (nativos)'], 6);
    final idxWaTot = colIndex(['whatsapp (total)'], 7);
    final idxWaNat = colIndex(['whatsapp (nativos)'], 8);
    final idxTotal = header.indexWhere((h) => h.trim() == 'total');
    final resolvedIdxTotal = idxTotal >= 0 ? idxTotal : 9;
    final idxTotalNat = colIndex(['total nativos'], 10);
    final idxNotes = colIndex(['observa'], 11);
    final idxEmail = colIndex(['e-mail', 'email'], 12);

    String getCol(List<String> r, int idx) =>
        (idx >= 0 && idx < r.length) ? r[idx] : '';

    final entries = <HourglassAttendanceMeetingEntry>[];
    for (var i = 1; i < rows.length; i++) {
      final r = rows[i];
      final dt = _parseBrDate(getCol(r, idxDate));
      if (dt == null) continue;
      final typeLower = getCol(r, idxType).toLowerCase();
      final isWeekend =
          typeLower.contains('final') || typeLower.contains('fim');

      final hallTot = _parseInt(getCol(r, idxHallTot));
      final hallNat = _parseInt(getCol(r, idxHallNat));
      final zoomTot = _parseInt(getCol(r, idxZoomTot));
      final zoomNat = _parseInt(getCol(r, idxZoomNat));
      final waTot = _parseInt(getCol(r, idxWaTot));
      final waNat = _parseInt(getCol(r, idxWaNat));
      final explicitTotal = _parseInt(getCol(r, resolvedIdxTotal));
      final explicitNat = _parseInt(getCol(r, idxTotalNat));
      final notes = getCol(r, idxNotes).trim();
      final email = getCol(r, idxEmail).trim();

      final hasModernBreakdown =
          explicitTotal != null ||
          explicitNat != null ||
          hallTot != null ||
          zoomNat != null ||
          waNat != null;

      if (hasModernBreakdown) {
        final computedTotal =
            explicitTotal ?? ((hallTot ?? 0) + (zoomTot ?? 0) + (waTot ?? 0));
        final computedNat =
            explicitNat ?? ((hallNat ?? 0) + (zoomNat ?? 0) + (waNat ?? 0));
        entries.add(
          HourglassAttendanceMeetingEntry(
            date: dt,
            isWeekend: isWeekend,
            total: math.max(computedTotal, computedNat),
            nativos: math.min(computedTotal, computedNat),
            hallTotal: hallTot,
            hallNativos: hallNat,
            zoomTotal: zoomTot,
            zoomNativos: zoomNat,
            whatsappTotal: waTot,
            whatsappNativos: waNat,
            notes: notes,
            reporterEmail: email,
          ),
        );
      } else {
        final nums = <int>[?zoomTot, ?waTot];
        if (nums.isEmpty) continue;
        final totalVal = nums.reduce(math.max);
        final nativosVal = nums.length >= 2 ? nums.reduce(math.min) : 0;

        int? obsHallNat;
        int? obsZoomNat;
        int? obsWaNat;
        final notesLower = notes.toLowerCase();
        final zoomNatMatch = RegExp(r'(\d+)\s*nativos?\s+no\s+zoom')
            .firstMatch(notesLower);
        if (zoomNatMatch != null) {
          obsZoomNat = int.tryParse(zoomNatMatch.group(1)!);
          if (obsZoomNat != null && obsZoomNat <= nativosVal) {
            obsWaNat = math.max(0, nativosVal - obsZoomNat);
            obsHallNat = 0;
          }
        } else if (notesLower.contains('nativos todos pelo zoom') &&
            notesLower.contains('whatsapp')) {
          obsHallNat = 0;
        }

        entries.add(
          HourglassAttendanceMeetingEntry(
            date: dt,
            isWeekend: isWeekend,
            total: totalVal,
            nativos: nativosVal,
            hallNativos: obsHallNat,
            zoomNativos: obsZoomNat,
            whatsappNativos: obsWaNat,
            notes: notes,
            reporterEmail: email,
          ),
        );
      }
    }

    entries.sort((a, b) {
      final dc = a.date.compareTo(b.date);
      if (dc != 0) return dc;
      return a.isWeekend == b.isWeekend ? 0 : (a.isWeekend ? 1 : -1);
    });
    return entries;
  }

  /// Mescla registros por data em `HourglassAttendanceRow` (`attendanceGroupId == 0`)
  /// evitando duplicar meses ou sobrescrever totais S-88 existentes.
  static List<HourglassAttendanceRow> mergeMeetingEntriesIntoAttendance({
    required List<HourglassAttendanceRow> current,
    required List<HourglassAttendanceMeetingEntry> entries,
    bool overwriteExistingWeeks = false,
  }) {
    if (entries.isEmpty) return current;

    final byMonthEntries = <String, List<HourglassAttendanceMeetingEntry>>{};
    for (final e in entries) {
      byMonthEntries.putIfAbsent(e.monthKey, () => []).add(e);
    }

    final preservedOthers = <HourglassAttendanceRow>[];
    final primaryByMonth = <String, HourglassAttendanceRow>{};
    for (final row in current) {
      if (row.attendanceGroupId == 0) {
        primaryByMonth[row.month] = row;
      } else {
        preservedOthers.add(row);
      }
    }

    for (final entry in byMonthEntries.entries) {
      final mk = entry.key;
      final list = List<HourglassAttendanceMeetingEntry>.from(entry.value)
        ..sort((a, b) => a.date.compareTo(b.date));
      final existing = primaryByMonth[mk];

      final mwList = list.where((e) => !e.isWeekend).toList();
      final weList = list.where((e) => e.isWeekend).toList();

      List<int?> assignSlots(
        List<int?>? base,
        List<HourglassAttendanceMeetingEntry> items,
        int? Function(HourglassAttendanceMeetingEntry e) pick, {
        required bool overwrite,
      }) {
        final out = List<int?>.generate(
          5,
          (i) => (base != null && i < base.length) ? base[i] : null,
        );
        final usedIndices = <int>{};
        for (final item in items) {
          var idx = ((item.date.day - 1) ~/ 7).clamp(0, 4);
          while (usedIndices.contains(idx) && idx < 4) {
            idx++;
          }
          if (usedIndices.contains(idx)) {
            for (var alt = 0; alt < 5; alt++) {
              if (!usedIndices.contains(alt)) {
                idx = alt;
                break;
              }
            }
          }
          usedIndices.add(idx);
          final v = pick(item);
          if (v != null && (overwrite || out[idx] == null)) {
            out[idx] = v;
          }
        }
        return out;
      }

      final ch = existing?.channels ?? const HourglassAttendanceChannels();
      final nextChannels = HourglassAttendanceChannels.fromWeekly(
        mwNativosWeeks: assignSlots(
          ch.mwNativosWeeks,
          mwList,
          (e) => e.nativos,
          overwrite: overwriteExistingWeeks,
        ),
        weNativosWeeks: assignSlots(
          ch.weNativosWeeks,
          weList,
          (e) => e.nativos,
          overwrite: overwriteExistingWeeks,
        ),
        mwHallTotalWeeks: assignSlots(
          ch.mwHallTotalWeeks,
          mwList,
          (e) => e.hallTotal,
          overwrite: overwriteExistingWeeks,
        ),
        weHallTotalWeeks: assignSlots(
          ch.weHallTotalWeeks,
          weList,
          (e) => e.hallTotal,
          overwrite: overwriteExistingWeeks,
        ),
        mwHallNativosWeeks: assignSlots(
          ch.mwHallNativosWeeks,
          mwList,
          (e) => e.hallNativos,
          overwrite: overwriteExistingWeeks,
        ),
        weHallNativosWeeks: assignSlots(
          ch.weHallNativosWeeks,
          weList,
          (e) => e.hallNativos,
          overwrite: overwriteExistingWeeks,
        ),
        mwZoomTotalWeeks: assignSlots(
          ch.mwZoomTotalWeeks,
          mwList,
          (e) => e.zoomTotal,
          overwrite: overwriteExistingWeeks,
        ),
        weZoomTotalWeeks: assignSlots(
          ch.weZoomTotalWeeks,
          weList,
          (e) => e.zoomTotal,
          overwrite: overwriteExistingWeeks,
        ),
        mwZoomNativosWeeks: assignSlots(
          ch.mwZoomNativosWeeks,
          mwList,
          (e) => e.zoomNativos,
          overwrite: overwriteExistingWeeks,
        ),
        weZoomNativosWeeks: assignSlots(
          ch.weZoomNativosWeeks,
          weList,
          (e) => e.zoomNativos,
          overwrite: overwriteExistingWeeks,
        ),
        mwWhatsappTotalWeeks: assignSlots(
          ch.mwWhatsappTotalWeeks,
          mwList,
          (e) => e.whatsappTotal,
          overwrite: overwriteExistingWeeks,
        ),
        weWhatsappTotalWeeks: assignSlots(
          ch.weWhatsappTotalWeeks,
          weList,
          (e) => e.whatsappTotal,
          overwrite: overwriteExistingWeeks,
        ),
        mwWhatsappNativosWeeks: assignSlots(
          ch.mwWhatsappNativosWeeks,
          mwList,
          (e) => e.whatsappNativos,
          overwrite: overwriteExistingWeeks,
        ),
        weWhatsappNativosWeeks: assignSlots(
          ch.weWhatsappNativosWeeks,
          weList,
          (e) => e.whatsappNativos,
          overwrite: overwriteExistingWeeks,
        ),
      );

      final mergedLogMap = <String, Map<String, dynamic>>{};
      if (existing != null && existing.raw['fa_meeting_log'] is List) {
        for (final prev
            in (existing.raw['fa_meeting_log'] as List).whereType<Map>()) {
          final m = Map<String, dynamic>.from(prev);
          final key = '${m['date']}_${m['type']}';
          mergedLogMap[key] = m;
        }
      }
      for (final e in list) {
        mergedLogMap['${e.isoDate}_${e.isWeekend ? 'weekend' : 'midweek'}'] = e
            .toJson();
      }
      final sortedLogs = mergedLogMap.values.toList()
        ..sort((a, b) => (a['date'] ?? '').compareTo(b['date'] ?? ''));

      final nextRaw = Map<String, dynamic>.from(existing?.raw ?? const {});
      nextRaw['fa_meeting_log'] = sortedLogs;

      // Nunca sobrescreve um mês que já possui S-88 oficial preenchido no DB
      final existingHasAnyTotal =
          existing != null &&
          (existing.hasWeeklyBreakdown ||
              existing.mwTotal > 0 ||
              existing.weTotal > 0);

      if (existingHasAnyTotal && !overwriteExistingWeeks) {
        primaryByMonth[mk] = existing
            .copyWithChannels(nextChannels)
            .copyWithRawKey('fa_meeting_log', sortedLogs);
      } else {
        final mergedMw = assignSlots(
          existing?.mwWeeks,
          mwList,
          (e) => e.total,
          overwrite: overwriteExistingWeeks,
        );
        final mergedWe = assignSlots(
          existing?.weWeeks,
          weList,
          (e) => e.total,
          overwrite: overwriteExistingWeeks,
        );
        primaryByMonth[mk] = HourglassAttendanceRow.fromWeeklyCounts(
          month: mk,
          attendanceGroupId: 0,
          midweekWeeks: mergedMw,
          weekendWeeks: mergedWe,
          channels: nextChannels,
          raw: nextRaw,
        );
      }
    }

    final result = <HourglassAttendanceRow>[
      ...primaryByMonth.values,
      ...preservedOthers,
    ]..sort((a, b) => b.month.compareTo(a.month));
    return result;
  }
}
