import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/sync/supabase_keepalive_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'isEnabled inicia habilitado por padrão e persiste alternância',
    () async {
      expect(await SupabaseKeepaliveService.isEnabled(db), isTrue);
      await SupabaseKeepaliveService.setEnabled(db, false);
      expect(await SupabaseKeepaliveService.isEnabled(db), isFalse);
      await SupabaseKeepaliveService.setEnabled(db, true);
      expect(await SupabaseKeepaliveService.isEnabled(db), isTrue);
    },
  );

  test('extractProjectRef extrai identificador do projeto Supabase', () {
    expect(
      SupabaseKeepaliveService.extractProjectRef(
        'https://xyzabc123.supabase.co',
      ),
      'xyzabc123',
    );
    expect(
      SupabaseKeepaliveService.extractProjectRef('https://example.com'),
      isNull,
    );
    expect(SupabaseKeepaliveService.extractProjectRef(''), isNull);
  });

  test('getStatus classifica risco healthy, warning e critical pela janela de 7 dias', () async {
    final now = DateTime.utc(2026, 6, 15, 12, 0);
    final service = SupabaseKeepaliveService(nowProvider: () => now);

    // Sem registro prévio -> unknown
    final initial = await service.getStatus(
      db,
      supabaseUrlOverride: 'https://demo123.supabase.co',
    );
    expect(initial.riskLevel, SupabasePauseRisk.unknown);
    expect(initial.projectRef, 'demo123');
    expect(
      initial.dashboardUri.toString(),
      'https://supabase.com/dashboard/project/demo123',
    );

    // 2 dias atrás -> healthy
    await SupabaseKeepaliveService.recordConfirmedActivity(
      db,
      at: now.subtract(const Duration(days: 2)),
      method: 'rpc_keepalive',
    );
    final healthy = await service.getStatus(db);
    expect(healthy.riskLevel, SupabasePauseRisk.healthy);
    expect(healthy.daysSinceLastActivity, 2);

    // 5 dias atrás -> warning
    await SupabaseKeepaliveService.recordConfirmedActivity(
      db,
      at: now.subtract(const Duration(days: 5)),
    );
    final warning = await service.getStatus(db);
    expect(warning.riskLevel, SupabasePauseRisk.warning);
    expect(warning.daysSinceLastActivity, 5);

    // 7 dias atrás -> critical
    await SupabaseKeepaliveService.recordConfirmedActivity(
      db,
      at: now.subtract(const Duration(days: 7)),
    );
    final critical = await service.getStatus(db);
    expect(critical.riskLevel, SupabasePauseRisk.critical);
    expect(critical.daysSinceLastActivity, 7);
  });

  test('pingNow confirma RPC keepalive_ping, usa fallback leve quando PGRST202 e detecta projeto pausado', () async {
    final now = DateTime.utc(2026, 7, 1, 9, 0);
    var rpcMode = 'ok';
    var fallbackCalled = false;

    final service = SupabaseKeepaliveService(
      nowProvider: () => now,
      rpcCallerOverride: () async {
        if (rpcMode == 'ok') {
          return {'ok': true};
        }
        if (rpcMode == 'missing') {
          throw Exception(
            'PGRST202: Could not find the function public.keepalive_ping',
          );
        }
        if (rpcMode == 'paused') {
          throw Exception('HTTP 540: Project is paused');
        }
        throw Exception('timeout');
      },
      fallbackQueryOverride: () async {
        fallbackCalled = true;
      },
    );

    final okRes = await service.pingNow(db);
    expect(okRes.success, isTrue);
    expect(okRes.usedFallback, isFalse);
    final stAfterOk = await service.getStatus(db);
    expect(stAfterOk.lastMethod, 'rpc_keepalive');

    rpcMode = 'missing';
    final fbRes = await service.pingNow(db);
    expect(fbRes.success, isTrue);
    expect(fbRes.usedFallback, isTrue);
    expect(fallbackCalled, isTrue);
    final stAfterFb = await service.getStatus(db);
    expect(stAfterFb.lastMethod, 'light_query_fallback');

    rpcMode = 'paused';
    final pausedRes = await service.pingNow(db);
    expect(pausedRes.success, isFalse);
    expect(pausedRes.isLikelyPaused, isTrue);
    expect(pausedRes.message, contains('Resume project'));
  });

  test(
    'pingIfDue respeita intervalo mínimo de 12h e flag desativada',
    () async {
      var now = DateTime.utc(2026, 8, 1, 10, 0);
      var rpcCalls = 0;

      final service = SupabaseKeepaliveService(
        nowProvider: () => now,
        rpcCallerOverride: () async {
          rpcCalls++;
          return {'ok': true};
        },
      );

      // 1º ping ocorre normalmente
      final first = await service.pingIfDue(db);
      expect(first?.success, isTrue);
      expect(rpcCalls, 1);

      // 4h depois -> throttled (não envia novamente)
      now = now.add(const Duration(hours: 4));
      final throttled = await service.pingIfDue(db);
      expect(throttled, isNull);
      expect(rpcCalls, 1);

      // 13h depois -> envia novamente
      now = now.add(const Duration(hours: 9));
      final second = await service.pingIfDue(db);
      expect(second?.success, isTrue);
      expect(rpcCalls, 2);

      // Se desativado pelo usuário, não envia
      await SupabaseKeepaliveService.setEnabled(db, false);
      now = now.add(const Duration(hours: 20));
      final disabled = await service.pingIfDue(db);
      expect(disabled, isNull);
      expect(rpcCalls, 2);
    },
  );
}
