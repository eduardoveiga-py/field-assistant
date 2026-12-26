import 'dart:convert';
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import '../publications/lff_book_catalog.dart';

/// Item de Prioridade e Progresso de Estudante
class StudentPriorityItem {
  final BibleStudyEntry study;
  final PersonEntry person;
  final double internalScore;
  final double progressPercentage;
  final double lessonsPerWeekVelocity;
  final String velocityLabel;
  final int completedGoalsCount;
  final int successfulSessionsCount;
  final int failedSessionsCount;
  final int manualOrderIndex;
  final DateTime? latestSessionDate;

  const StudentPriorityItem({
    required this.study,
    required this.person,
    required this.internalScore,
    required this.progressPercentage,
    required this.lessonsPerWeekVelocity,
    required this.velocityLabel,
    required this.completedGoalsCount,
    required this.successfulSessionsCount,
    required this.failedSessionsCount,
    this.manualOrderIndex = 0,
    this.latestSessionDate,
  });

  PersonEntry get primaryPerson => person;
  double get progressPercent => progressPercentage;
  String get frequency => study.frequency;
  int? get daysSinceLastSession {
    final dt = latestSessionDate ?? study.lastSessionAt;
    return dt != null ? DateTime.now().difference(dt).inDays : null;
  }

  int get spiritualGoalsMetCount => completedGoalsCount;
  int get manualRank => manualOrderIndex + 1;

  String get priorityTier {
    if (internalScore >= 200.0) return 'Muito Alta';
    if (internalScore >= 120.0) return 'Alta';
    if (internalScore >= 60.0) return 'Média';
    return 'Atenção';
  }

  StudentPriorityItem copyWith({int? manualOrderIndex}) {
    return StudentPriorityItem(
      study: study,
      person: person,
      internalScore: internalScore,
      progressPercentage: progressPercentage,
      lessonsPerWeekVelocity: lessonsPerWeekVelocity,
      velocityLabel: velocityLabel,
      completedGoalsCount: completedGoalsCount,
      successfulSessionsCount: successfulSessionsCount,
      failedSessionsCount: failedSessionsCount,
      manualOrderIndex: manualOrderIndex ?? this.manualOrderIndex,
      latestSessionDate: latestSessionDate,
    );
  }
}

/// Motor Inteligente de Prioridade e Interesse Espiritual
class StudentPriorityEngine {
  static Future<void> _ensureTable(AppDatabase db) async {
    try {
      await db.customStatement('''
        CREATE TABLE IF NOT EXISTS student_manual_order (
          study_id TEXT PRIMARY KEY,
          manual_index INTEGER NOT NULL,
          updated_at INTEGER,
          deleted_at INTEGER,
          revision INTEGER NOT NULL DEFAULT 1
        );
      ''');
      final cols = await db
          .customSelect('PRAGMA table_info(student_manual_order)')
          .get();
      final colNames = cols.map((c) => c.read<String>('name')).toSet();
      if (!colNames.contains('updated_at')) {
        await db.customStatement(
          'ALTER TABLE student_manual_order ADD COLUMN updated_at INTEGER;',
        );
      }
      if (!colNames.contains('deleted_at')) {
        await db.customStatement(
          'ALTER TABLE student_manual_order ADD COLUMN deleted_at INTEGER;',
        );
      }
      if (!colNames.contains('revision')) {
        await db.customStatement(
          'ALTER TABLE student_manual_order ADD COLUMN revision INTEGER NOT NULL DEFAULT 1;',
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao garantir tabela student_manual_order', e, st);
    }
  }

  /// Carrega as ordens manuais salvas no banco
  static Future<Map<String, int>> loadManualOrder(AppDatabase db) async {
    await _ensureTable(db);
    try {
      final rows = await db
          .customSelect(
            'SELECT study_id, manual_index FROM student_manual_order WHERE deleted_at IS NULL',
          )
          .get();
      final map = <String, int>{};
      for (final r in rows) {
        final sId = r.read<String>('study_id');
        final idx = r.read<int>('manual_index');
        map[sId] = idx;
      }
      return map;
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao carregar ordenação manual de estudantes',
        e,
        st,
      );
      return {};
    }
  }

  /// Salva todas as ordens manuais permanentemente no SQLite e enfileira E2EE sync.
  static Future<void> saveAllManualOrders(
    AppDatabase db,
    Map<String, int> manualOrderMap,
  ) async {
    await _ensureTable(db);
    try {
      final now = DateTime.now().toUtc();
      await db.transaction(() async {
        for (final entry in manualOrderMap.entries) {
          final existing = await (db.select(
            db.studentManualOrder,
          )..where((t) => t.studyId.equals(entry.key))).getSingleOrNull();
          if (existing != null &&
              existing.manualIndex == entry.value &&
              existing.deletedAt == null) {
            continue;
          }
          final nextRev = (existing?.revision ?? 0) + 1;
          final row = StudentManualOrderEntry(
            studyId: entry.key,
            manualIndex: entry.value,
            updatedAt: now,
            deletedAt: null,
            revision: nextRev,
          );
          await db.into(db.studentManualOrder).insertOnConflictUpdate(row);
          final payloadMap = SyncTimestamp.normalizeMapDates(row.toJson());
          payloadMap['id'] = entry.key;
          if (existing != null) {
            payloadMap['_base'] = SyncTimestamp.normalizeMapDates(
              existing.toJson(),
            );
          }
          await db
              .into(db.syncQueue)
              .insert(
                SyncQueueCompanion.insert(
                  id: const Uuid().v4(),
                  entityType: 'student_manual_order',
                  entityId: entry.key,
                  operation: existing == null ? 'INSERT' : 'UPDATE',
                  payload: jsonEncode(payloadMap),
                  createdAt: now,
                ),
              );
        }
      });
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao salvar ordenação manual de estudantes',
        e,
        st,
      );
    }
  }

  /// Aplica a reordenação manual disparada pela ReorderableListView (onReorder legado)
  static void applyManualReorder({
    required List<StudentPriorityItem> items,
    required int oldIndex,
    required int newIndex,
    required Map<String, int> manualOrderMap,
    AppDatabase? db,
  }) {
    if (newIndex > oldIndex) newIndex -= 1;
    final item = items.removeAt(oldIndex);
    items.insert(newIndex, item);
    for (int i = 0; i < items.length; i++) {
      manualOrderMap[items[i].study.id] = i;
    }
    if (db != null) {
      saveAllManualOrders(db, manualOrderMap);
    }
  }

  /// Aplica a reordenação manual pelo callback moderno onReorderItem
  static void applyManualReorderItem({
    required List<StudentPriorityItem> items,
    required int oldIndex,
    required int newIndex,
    required Map<String, int> manualOrderMap,
    AppDatabase? db,
  }) {
    final item = items.removeAt(oldIndex);
    items.insert(newIndex, item);
    for (int i = 0; i < items.length; i++) {
      manualOrderMap[items[i].study.id] = i;
    }
    if (db != null) {
      saveAllManualOrders(db, manualOrderMap);
    }
  }

  /// Calcula os itens ordenados do mais interessado para o menos interessado
  static List<StudentPriorityItem> calculatePriorities({
    List<BibleStudyEntry>? studies,
    List<BibleStudyEntry>? activeStudies,
    required List<StudyParticipantEntry> participants,
    required List<PersonEntry> people,
    required List<StudySessionEntry> sessions,
    List<AppointmentEntry>? appointments,
    Map<String, int>? manualOrder,
    Map<String, int>? manualOrderMap,
    DateTime? nowOverride,
  }) {
    final effectiveStudies = activeStudies ?? studies ?? [];
    final effectiveManualOrder = manualOrder ?? manualOrderMap ?? const {};
    final now = nowOverride ?? DateTime.now();
    final personMap = {for (var p in people) p.id: p};
    final activeList = effectiveStudies
        .where((s) => s.status == 'ativo' && s.deletedAt == null)
        .toList();

    final List<StudentPriorityItem> items = [];

    for (final study in activeList) {
      // Participante principal do estudo
      final studyParts = participants
          .where((p) => p.studyId == study.id && p.deletedAt == null)
          .toList();
      final primaryPart =
          studyParts.where((p) => p.isPrimary).firstOrNull ??
          studyParts.firstOrNull;
      final person = primaryPart != null
          ? personMap[primaryPart.personId]
          : null;

      if (person == null || person.deletedAt != null) continue;

      // Sessões deste estudo
      final studySessions =
          sessions
              .where((s) => s.studyId == study.id && s.deletedAt == null)
              .toList()
            ..sort((a, b) => b.dateTimeField.compareTo(a.dateTimeField));

      int successful = 0;
      int failed = 0;
      for (final s in studySessions) {
        final st = s.status.toLowerCase();
        if (st == 'realizada') {
          successful++;
        } else if (st == 'cancelada' || st == 'nao_realizada') {
          failed++;
        }
      }

      // 1. Pontuação de Frequência Base
      // Opção 2x por semana pontua significativamente mais
      double score = 0.0;
      final freq = study.frequency.toLowerCase();
      final isTwiceAWeek =
          freq.contains('2') ||
          freq.contains('duas') ||
          freq == 'duas_vezes_semana';
      if (isTwiceAWeek) {
        score +=
            80.0; // Pontuação premium para estudantes que estudam 2x/semana
      } else if (freq == 'semanal') {
        score += 40.0;
      } else {
        score += 20.0;
      }

      // 2. Pontuação por Sessões Realizadas vs Falhas (Canceladas)
      score += (successful * 25.0);
      score -= (failed * 18.0);

      // Taxa de assiduidade
      final totalSessions = successful + failed;
      if (totalSessions > 0) {
        final successRate = successful / totalSessions;
        score += (successRate * 50.0);
      }

      // 3. Velocidade de Consumo de Matéria (Lições e pontos por semana)
      final currentLesson = study.currentLesson ?? 1;
      final currentPoint = study.currentParagraph ?? 1;

      final studyAgeDays = max(1, now.difference(study.startedAt).inDays);
      // Se o estudo é avançado (lição > 1) mas startedAt foi deixado como hoje/recente (< 7 dias),
      // estima a idade com base em 1 lição/semana para evitar velocidade fictícia aberrante
      final studyAgeWeeks = (currentLesson > 1 && studyAgeDays < 7)
          ? max(1.0, (currentLesson - 1).toDouble())
          : max(0.5, studyAgeDays / 7.0);

      // Velocidade estimada em lições por semana
      final double lessonsPerWeekVelocity =
          (currentLesson - 1 + (currentPoint / 6.0)) / studyAgeWeeks;

      // Quem consome matéria mais rápido pontua mais (mesmo que esteja no início do livro!)
      if (lessonsPerWeekVelocity >= 1.5) {
        score += 100.0; // Velocidade excepcional
      } else if (lessonsPerWeekVelocity >= 1.0) {
        score += 70.0; // Ritmo ideal de 1 lição/semana
      } else if (lessonsPerWeekVelocity >= 0.5) {
        score += 40.0; // Ritmo moderado
      } else {
        score += 15.0; // Ritmo lento
      }

      // 4. Cumprimento de Metas Espirituais
      int completedGoals = 0;
      if (person.contactRestrictions != null &&
          person.contactRestrictions!.isNotEmpty) {
        try {
          final decoded = jsonDecode(person.contactRestrictions!);
          if (decoded is List) {
            for (final t in decoded) {
              if (t is Map && t['isCompleted'] == true) {
                completedGoals++;
              }
            }
          }
        } catch (e, st) {
          AppLogger.debug(
            'Falha ao decodificar metas espirituais (${person.id}): $e',
            st,
          );
        }
      }
      // Metas cumpridas aumentam a pontuação
      score += (completedGoals * 35.0);

      // 5. Recência do último contato
      final DateTime? latestSessionDate = studySessions.isNotEmpty
          ? (study.lastSessionAt != null &&
                    study.lastSessionAt!.isAfter(
                      studySessions.first.dateTimeField,
                    )
                ? study.lastSessionAt
                : studySessions.first.dateTimeField)
          : study.lastSessionAt;

      if (latestSessionDate != null) {
        final daysSinceLast = now.difference(latestSessionDate).inDays;
        if (daysSinceLast <= 7) {
          score += 25.0;
        } else if (daysSinceLast > 21) {
          score -= 30.0; // Perda de ritmo / esfriamento
        }
      }

      // Rótulo descritivo de velocidade para a UI
      String velocityLabel;
      if (isTwiceAWeek) {
        velocityLabel = '2x por semana • Avanço intenso';
      } else if (lessonsPerWeekVelocity >= 1.2) {
        velocityLabel = 'Avanço rápido • Assiduidade alta';
      } else if (lessonsPerWeekVelocity >= 0.8) {
        velocityLabel = 'Ritmo constante (~1 lição/sem)';
      } else if (failed > successful) {
        velocityLabel = 'Atenção: Vários cancelamentos';
      } else {
        velocityLabel = 'Ritmo gradual de estudo';
      }

      final progress = LffBookCatalog.calculateProgressPercentage(
        lesson: currentLesson,
        point: currentPoint,
      );

      final manualIndex = effectiveManualOrder[study.id] ?? 999999;

      items.add(
        StudentPriorityItem(
          study: study,
          person: person,
          internalScore: score,
          progressPercentage: progress,
          lessonsPerWeekVelocity: lessonsPerWeekVelocity,
          velocityLabel: velocityLabel,
          completedGoalsCount: completedGoals,
          successfulSessionsCount: successful,
          failedSessionsCount: failed,
          manualOrderIndex: manualIndex,
          latestSessionDate: latestSessionDate,
        ),
      );
    }

    // Se houver ordens manuais definidas pelo usuário, prioriza-as; caso contrário, ordena pelo score interno decrescente
    final hasManualOrders = effectiveManualOrder.isNotEmpty;
    if (hasManualOrders) {
      items.sort((a, b) {
        final cmp = a.manualOrderIndex.compareTo(b.manualOrderIndex);
        if (cmp != 0) return cmp;
        final scoreCmp = b.internalScore.compareTo(a.internalScore);
        if (scoreCmp != 0) return scoreCmp;
        return b.progressPercentage.compareTo(a.progressPercentage);
      });
    } else {
      items.sort((a, b) {
        final scoreCmp = b.internalScore.compareTo(a.internalScore);
        if (scoreCmp != 0) return scoreCmp;
        return b.progressPercentage.compareTo(a.progressPercentage);
      });
    }

    for (int i = 0; i < items.length; i++) {
      items[i] = items[i].copyWith(manualOrderIndex: i);
    }

    return items;
  }
}
