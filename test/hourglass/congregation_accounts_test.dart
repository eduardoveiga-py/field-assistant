import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_models.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('computeSaldoLimiteBand follows S-27b § 8 formula (2x to 3x avg)', () {
    final band = CongregationAccountsState.computeSaldoLimiteBand(
      expenses12mCents: 1200000, // R$ 12.000,00
      expectedAdjustmentsCents: 240000, // R$ 2.400,00
    );
    // [C] = (12.000 + 2.400) / 12 = R$ 1.200,00
    expect(band.monthlyAverageCents, 120000);
    expect(band.min2xCents, 240000);
    expect(band.max3xCents, 360000);
  });

  test('official resolution and audit announcement texts match Appendix F § 1 and § 54', () {
    final res = CongregationAccountsState.buildMonthlyResolutionText(
      congregationName: 'Central',
      monthlyAmountCents: 35000,
      serviceYear: 2027,
    );
    expect(
      res,
      contains(
        'A congregação Central decidiu fazer um donativo mensal para a obra mundial',
      ),
    );
    expect(res, contains('R\$ 350,00'));
    expect(res, contains('ano de serviço de 2027'));
    expect(res, contains('Instruções para as Contas da Congregação (S-27b)'));

    final ann = CongregationAccountsState.buildAuditAnnouncementText(
      periodLabel: 'Set–Nov 2026',
    );
    expect(
      ann,
      'Gostaríamos de informar que a auditoria das contas da congregação do período de Set–Nov 2026 foi feita.',
    );
  });

  test('segregation of duties detects Secretary, Accounts Servant and consecutive auditor (§ 53)', () {
    const conflict = CongregationQuarterAudit(
      quarterKey: '2026-09_2026-11',
      label: 'Set–Nov 2026',
      auditorName: 'João',
      previousAuditorName: 'João',
      secretaryName: 'João',
      accountsServantName: 'Pedro',
    );
    expect(conflict.segregationWarnings.length, 2);

    const conflictServant = CongregationQuarterAudit(
      quarterKey: '2026-09_2026-11',
      label: 'Set–Nov 2026',
      auditorName: 'Pedro',
      previousAuditorName: 'Carlos',
      secretaryName: 'João',
      accountsServantName: 'Pedro',
    );
    expect(
      conflictServant.segregationWarnings.any(
        (w) => w.contains('Servo de Contas'),
      ),
      isTrue,
    );

    const ok = CongregationQuarterAudit(
      quarterKey: '2026-09_2026-11',
      label: 'Set–Nov 2026',
      auditorName: 'Marcos',
      previousAuditorName: 'Carlos',
      secretaryName: 'João',
      accountsServantName: 'Pedro',
    );
    expect(ok.segregationWarnings, isEmpty);
  });

  test('completeness requires S-25b only on quarter-end months (Feb, May, Aug, Nov)', () {
    const state = CongregationAccountsState(
      currentMonths: ['2026-11', '2026-10'],
    );
    final nov = state.evaluateMonthCompleteness('2026-11');
    final oct = state.evaluateMonthCompleteness('2026-10');
    expect(nov.totalRequired, 9); // 8 monthly required + S-25b
    expect(
      oct.totalRequired,
      8,
    ); // 8 monthly required (cartas_agradecimento is optional)
    expect(nov.missingRequiredSlots.any((s) => s.key == 's25b'), isTrue);
    expect(oct.missingRequiredSlots.any((s) => s.key == 's25b'), isFalse);

    final perm = state.evaluatePermanentCompleteness();
    expect(perm.totalRequired, 4); // 4 required + 2 optional per § 51
  });

  test('repository saves docs, archives to 7-year service year folder, restores, and exports structured ZIP', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final repo = CongregationAccountsRepository(db: db);
    await repo.saveState(
      const CongregationAccountsState(
        congregationName: 'Betânia Teste',
        secretaryName: 'João Silva',
        accountsServantName: 'Pedro Souza',
        approvedPayers: ['Carlos', 'Pedro Souza'], // intentional conflict check
        expenses12mCents: 1200000,
        currentMonths: ['2026-11', '2026-10'],
      ),
    );

    final fakePdf = Uint8List.fromList(utf8.encode('%PDF-1.4\nfake\n'));
    await repo.addDocument(
      scope: AccountFolderScope.currentMonth,
      periodKey: '2026-11',
      slotKey: 's26',
      fileName: 'S26_Nov_2026.pdf',
      mimeType: 'application/pdf',
      bytes: fakePdf,
      signed: true,
    );
    await repo.addDocument(
      scope: AccountFolderScope.permanent,
      periodKey: 'permanent',
      slotKey: 'resolucao_mensal',
      fileName: 'Resolucao_2027.pdf',
      mimeType: 'application/pdf',
      bytes: fakePdf,
    );

    // Export ZIP
    final zipResult = await repo.exportAuditZipBytes(
      monthsFilter: ['2026-11'],
      includePermanent: true,
    );
    expect(zipResult.includedFiles, 2);
    expect(zipResult.missingMandatoryItems, isNotEmpty);

    final decoded = ZipDecoder().decodeBytes(zipResult.zipBytes);
    final paths = decoded.files.map((f) => f.name).toList();
    expect(paths, contains('00_RELATORIO_COMPLETUDE.txt'));
    expect(
      paths,
      contains(
        '01_Arquivo_Corrente/2026-11/01_S-26_Folha_de_Contas/S26_Nov_2026.pdf',
      ),
    );
    expect(
      paths,
      contains(
        '02_Aprovacoes_Permanentes/03_Resolucao_Anual_Obra_Mundial/Resolucao_2027.pdf',
      ),
    );

    final reportEntry = decoded.findFile('00_RELATORIO_COMPLETUDE.txt')!;
    final reportText = utf8.decode(reportEntry.content);
    expect(reportText, contains('Betânia Teste'));
    expect(reportText, contains('NÃO pode constar na lista de aprovados'));

    // Archive month to 7 years (Nov 2026 -> AS 2027)
    final moved = await repo.archiveMonthTo7Years('2026-11');
    expect(moved, 1);
    final archivedState = await repo.loadState();
    expect(archivedState.docsForMonth('2026-11'), isEmpty);
    expect(archivedState.archivedServiceYears, contains('AS_2027'));

    // Restore back to Arquivo Corrente
    final restored = await repo.restoreMonthFromArchive('AS_2027/2026-11');
    expect(restored, 1);
    final restoredState = await repo.loadState();
    expect(restoredState.docsForMonth('2026-11').length, 1);
  });
}
