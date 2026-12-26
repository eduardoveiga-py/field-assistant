import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/app_theme.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_models.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/congregation_accounts_chart.dart';

void main() {
  test(
    'computeNiceAxis produces exact multiples without overlapping edge ticks',
    () {
      final ax1 = CongregationAccounts12mChart.computeNiceAxis(1750);
      expect(ax1.interval, greaterThan(0));
      expect((ax1.maxY / ax1.interval) % 1, 0);
      expect(ax1.maxY, greaterThanOrEqualTo(1750 * 1.15));

      final ax2 = CongregationAccounts12mChart.computeNiceAxis(0);
      expect(ax2.interval, greaterThan(0));
      expect((ax2.maxY / ax2.interval) % 1, 0);
    },
  );

  test(
    'AppTheme defines high-contrast floating SnackBarTheme on all themes',
    () {
      for (final theme in [
        AppTheme.lightTheme,
        AppTheme.darkTheme,
        AppTheme.sunModeTheme,
      ]) {
        expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
        expect(theme.snackBarTheme.backgroundColor, isNotNull);
        expect(theme.snackBarTheme.actionTextColor, isNotNull);
        expect(theme.snackBarTheme.contentTextStyle?.color, Colors.white);
      }
    },
  );

  testWidgets(
    'CongregationAccounts12mChart renders Dez/25..Nov/26 with S-26 balance fallback',
    (tester) async {
      final ledgers = <String, CongregationMonthlyLedger>{
        for (final mk in [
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
        ])
          mk: CongregationMonthlyLedger(
            monthKey: mk,
            donativosCongregacaoCents: 60000,
            despesasGeraisCents: mk == '2026-10' ? 120000 : 50000,
            saldoS26Cents: 95000,
            saldoS30Cents: 95000,
            saldoExtratoBancarioCents: mk == '2026-11' ? 110000 : 0,
          ),
      };
      final state = CongregationAccountsState(monthlyLedgers: ledgers);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: CongregationAccounts12mChart(state: state),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Dez/2025 – Nov/2026'), findsOneWidget);
      expect(find.text('Saldo S-26/S-30'), findsOneWidget);
      expect(find.text('Dez/25'), findsOneWidget);
      expect(find.text('Nov/26'), findsOneWidget);
    },
  );
}
