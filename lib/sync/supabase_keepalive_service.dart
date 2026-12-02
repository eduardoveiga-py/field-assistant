import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';
import 'supabase_config.dart';
import 'supabase_sync_service.dart';

enum SupabasePauseRisk { unknown, healthy, warning, critical }

class SupabaseKeepaliveStatus {
  final bool enabled;
  final DateTime? lastConfirmedAt;
  final String? lastMethod;
  final int? daysSinceLastActivity;
  final SupabasePauseRisk riskLevel;
  final String? projectRef;

  const SupabaseKeepaliveStatus({
    required this.enabled,
    this.lastConfirmedAt,
    this.lastMethod,
    this.daysSinceLastActivity,
    required this.riskLevel,
    this.projectRef,
  });

  Uri get dashboardUri {
    final ref = projectRef?.trim();
    if (ref != null && ref.isNotEmpty) {
      return Uri.parse('https://supabase.com/dashboard/project/$ref');
    }
    return Uri.parse('https://supabase.com/dashboard');
  }
}

class SupabaseKeepalivePingResult {
  final bool success;
  final bool usedFallback;
  final bool isLikelyPaused;
  final String message;
  final DateTime? checkedAt;

  const SupabaseKeepalivePingResult({
    required this.success,
    this.usedFallback = false,
    this.isLikelyPaused = false,
    required this.message,
    this.checkedAt,
  });
}

/// Gerencia a prevenção de auto-pausa do Supabase Free Tier (janela de 7 dias),
/// registrando atividade real confirmada e permitindo pings leves sob demanda/startup.
class SupabaseKeepaliveService {
  static const String enabledKvKey = 'supabase_keepalive_enabled';
  static const String lastActivityKvKey = 'supabase_last_confirmed_activity_at';
  static const String lastMethodKvKey =
      'supabase_last_confirmed_activity_method';
  static const Duration minAutoPingInterval = Duration(hours: 12);
  static const Duration warningThreshold = Duration(days: 5);
  static const Duration pauseWindow = Duration(days: 7);

  final Future<dynamic> Function()? _rpcCallerOverride;
  final Future<void> Function()? _fallbackQueryOverride;
  final DateTime Function() _nowProvider;

  SupabaseKeepaliveService({
    @visibleForTesting this._rpcCallerOverride,
    @visibleForTesting this._fallbackQueryOverride,
    @visibleForTesting DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? (() => DateTime.now().toUtc());

  static String? extractProjectRef(String? supabaseUrl) {
    if (supabaseUrl == null || supabaseUrl.trim().isEmpty) return null;
    final uri = Uri.tryParse(supabaseUrl.trim());
    if (uri == null) return null;
    final host = uri.host.trim().toLowerCase();
    if (!host.endsWith('.supabase.co')) return null;
    final parts = host.split('.');
    if (parts.isEmpty || parts.first.isEmpty) return null;
    return parts.first;
  }

  static Future<bool> isEnabled(AppDatabase db) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(enabledKvKey))).getSingleOrNull();
    if (row == null) return true;
    return row.value.trim().toLowerCase() != 'false';
  }

  static Future<void> setEnabled(AppDatabase db, bool enabled) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: enabledKvKey,
            value: enabled ? 'true' : 'false',
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static Future<void> recordConfirmedActivity(
    AppDatabase db, {
    DateTime? at,
    String method = 'sync',
  }) async {
    final ts = (at ?? DateTime.now()).toUtc();
    await db.transaction(() async {
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: lastActivityKvKey,
              value: ts.toIso8601String(),
              updatedAt: drift.Value(ts),
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: lastMethodKvKey,
              value: method,
              updatedAt: drift.Value(ts),
            ),
          );
    });
  }

  Future<SupabaseKeepaliveStatus> getStatus(
    AppDatabase db, {
    String? supabaseUrlOverride,
  }) async {
    final enabled = await isEnabled(db);
    final activityRow = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(lastActivityKvKey))).getSingleOrNull();
    final methodRow = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(lastMethodKvKey))).getSingleOrNull();

    final lastConfirmed = activityRow != null
        ? DateTime.tryParse(activityRow.value)?.toUtc()
        : null;

    var resolvedUrl = supabaseUrlOverride?.trim() ?? '';
    if (resolvedUrl.isEmpty && SupabaseConfig.isConfigured) {
      resolvedUrl = SupabaseConfig.url;
    }
    if (resolvedUrl.isEmpty) {
      resolvedUrl = (await SupabaseSyncService.getRuntimeUrl()) ?? '';
    }

    int? daysSince;
    SupabasePauseRisk risk = SupabasePauseRisk.unknown;
    if (lastConfirmed != null) {
      final diff = _nowProvider().difference(lastConfirmed);
      daysSince = diff.isNegative ? 0 : diff.inDays;
      if (diff >= pauseWindow) {
        risk = SupabasePauseRisk.critical;
      } else if (diff >= warningThreshold) {
        risk = SupabasePauseRisk.warning;
      } else {
        risk = SupabasePauseRisk.healthy;
      }
    }

    return SupabaseKeepaliveStatus(
      enabled: enabled,
      lastConfirmedAt: lastConfirmed,
      lastMethod: methodRow?.value,
      daysSinceLastActivity: daysSince,
      riskLevel: risk,
      projectRef: extractProjectRef(resolvedUrl),
    );
  }

  static bool _looksLikePausedError(String errorLower) {
    return errorLower.contains('paused') ||
        errorLower.contains('540') ||
        errorLower.contains('project is paused') ||
        errorLower.contains('project paused');
  }

  static bool _looksLikeMissingRpc(String errorLower) {
    return errorLower.contains('keepalive_ping') &&
        (errorLower.contains('pgrst202') ||
            errorLower.contains('could not find the function') ||
            errorLower.contains('does not exist') ||
            errorLower.contains('404'));
  }

  Future<SupabaseKeepalivePingResult> pingNow(
    AppDatabase db, {
    SupabaseClient? clientOverride,
  }) async {
    SupabaseClient? client = clientOverride;
    if (client == null && _rpcCallerOverride == null) {
      if (!SupabaseSyncService.isInitialized) {
        return const SupabaseKeepalivePingResult(
          success: false,
          message:
              'Supabase não inicializado neste dispositivo (operando offline).',
        );
      }
      client = Supabase.instance.client;
    }

    final now = _nowProvider();
    try {
      final rpcResult = _rpcCallerOverride != null
          ? await _rpcCallerOverride()
          : await client!.rpc('keepalive_ping');

      if (rpcResult is Map && rpcResult['ok'] == false) {
        return const SupabaseKeepalivePingResult(
          success: false,
          message: 'O servidor respondeu keepalive_ping com ok=false.',
        );
      }

      await recordConfirmedActivity(db, at: now, method: 'rpc_keepalive');
      return SupabaseKeepalivePingResult(
        success: true,
        message: 'Keep-alive confirmado no servidor PostgreSQL!',
        checkedAt: now,
      );
    } catch (e, st) {
      final lower = e.toString().toLowerCase();
      if (_looksLikePausedError(lower)) {
        AppLogger.warning('Projeto Supabase possivelmente pausado', e, st);
        return const SupabaseKeepalivePingResult(
          success: false,
          isLikelyPaused: true,
          message: 'O projeto Supabase parece pausado por inatividade. Abra o Dashboard do Supabase e clique em "Resume project" (seus dados locais seguem 100% seguros).',
        );
      }

      if (_looksLikeMissingRpc(lower)) {
        try {
          if (_fallbackQueryOverride != null) {
            await _fallbackQueryOverride();
          } else if (client != null) {
            await client.from('encrypted_records').select('route').limit(1);
          } else {
            rethrow;
          }
          await recordConfirmedActivity(
            db,
            at: now,
            method: 'light_query_fallback',
          );
          return SupabaseKeepalivePingResult(
            success: true,
            usedFallback: true,
            message: 'Atividade confirmada via consulta leve (aplique a migration keepalive_ping no Supabase para suportar ping anônimo no cron).',
            checkedAt: now,
          );
        } catch (fallbackErr, fallbackSt) {
          AppLogger.warning(
            'Falha também no fallback leve do keep-alive Supabase',
            fallbackErr,
            fallbackSt,
          );
          final fbLower = fallbackErr.toString().toLowerCase();
          return SupabaseKeepalivePingResult(
            success: false,
            isLikelyPaused: _looksLikePausedError(fbLower),
            message:
                'Não foi possível confirmar atividade no Supabase: $fallbackErr',
          );
        }
      }

      AppLogger.warning('Falha no keep-alive Supabase', e, st);
      return SupabaseKeepalivePingResult(
        success: false,
        message: 'Falha ao enviar keep-alive ao Supabase: $e',
      );
    }
  }

  /// Dispara um ping leve automático se o recurso estiver ativo e a última
  /// atividade confirmada tiver ocorrido há >= [minAutoPingInterval].
  Future<SupabaseKeepalivePingResult?> pingIfDue(
    AppDatabase db, {
    SupabaseClient? clientOverride,
  }) async {
    final enabled = await isEnabled(db);
    if (!enabled) return null;

    final status = await getStatus(db);
    if (status.lastConfirmedAt != null) {
      final elapsed = _nowProvider().difference(status.lastConfirmedAt!);
      if (elapsed < minAutoPingInterval) {
        return null;
      }
    }
    return pingNow(db, clientOverride: clientOverride);
  }
}
