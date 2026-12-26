import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/database/connection/connection.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Repositório Drift e Transações Locais', () {
    late AppDatabase db;
    late AppRepository repository;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repository = AppRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('Criação de pessoa insere atomicamente no banco e na fila de sincronização', () async {
      final person = await repository.createPerson(
        name: 'Roberto Dias',
        phone: '98888-7777',
        tags: ['pontual', 'revisita'],
      );

      expect(person.id, isNotEmpty);
      expect(person.name, equals('Roberto Dias'));
      expect(person.revision, equals(1));

      // Verifica fila de sincronização
      final pendingOps = await repository.getPendingSyncOperations();
      expect(pendingOps.length, equals(1));
      expect(pendingOps.first.entityType, equals('people'));
      expect(pendingOps.first.entityId, equals(person.id));
      expect(pendingOps.first.operation, equals('INSERT'));
    });

    test('Busca offline por nome, telefone, endereço, notas e tags', () async {
      await repository.createPerson(
        name: 'Marcos Souza',
        phone: '11999990000',
        address: 'Rua das Palmeiras, 45',
        generalNotes: 'Gosta de conversar sobre profecias',
        tags: ['profecia'],
      );
      await repository.createPerson(
        name: 'Clara Silveira',
        phone: '11888880000',
        address: 'Alameda Santos, 100',
        tags: ['jovem'],
      );

      // Busca por nome
      final byName = await repository.searchPeople('Marcos');
      expect(byName.length, equals(1));
      expect(byName.first.name, contains('Marcos'));

      // Busca por telefone
      final byPhone = await repository.searchPeople('99999');
      expect(byPhone.length, equals(1));

      // Busca por anotações
      final byNotes = await repository.searchPeople('profecias');
      expect(byNotes.length, equals(1));

      // Busca por tags
      final byTag = await repository.searchPeople('jovem');
      expect(byTag.length, equals(1));
      expect(byTag.first.name, contains('Clara'));
    });

    test(
      'Exclusão lógica preserva histórico e enfileira deleção sincronizada',
      () async {
        final p = await repository.createPerson(name: 'Lucas');
        expect((await repository.getAllPeople()).length, equals(1));

        await repository.deletePerson(p.id);

        // Não aparece mais na listagem ativa
        expect((await repository.getAllPeople()).length, equals(0));

        // Fila possui INSERT e DELETE
        final pendingOps = await repository.getPendingSyncOperations();
        expect(pendingOps.length, equals(2));
        expect(pendingOps.last.operation, equals('DELETE'));
      },
    );

    test('Estudo com múltiplos participantes associa ambos e avança lição após sessão', () async {
      final p1 = await repository.createPerson(name: 'Mãe');
      final p2 = await repository.createPerson(name: 'Filho');

      final study = await repository.createStudy(
        title: 'Estudo em Família',
        publicationId: 'lff-book',
        language: 'pt',
        currentLesson: 1,
        participantPersonIds: [p1.id, p2.id],
      );

      final participants = await repository.getParticipantsForStudy(study.id);
      expect(participants.length, equals(2));

      // Registra sessão realizada avançando para a lição 2 e parágrafos 1-5 com contagem de assistência
      await repository.createStudySession(
        studyId: study.id,
        dateTime: DateTime.now(),
        lessonCovered: 2,
        paragraphsCovered: '1-5',
        sessionNotes: '[Assistência: 4] Família inteira participou',
        status: 'realizada',
        participantIds: [p1.id, p2.id],
      );

      final updatedStudy = await repository.getStudyById(study.id);
      expect(updatedStudy!.currentLesson, equals(2));
      expect(updatedStudy.currentParagraph, equals(5));

      // Verifica enfileiramento na fila de sincronização para estudo e sessão
      final pending = await repository.getPendingSyncOperations();
      final studyUpdate = pending
          .where(
            (op) =>
                op.entityType == 'bible_studies' && op.operation == 'UPDATE',
          )
          .toList();
      final sessionInsert = pending
          .where(
            (op) =>
                op.entityType == 'study_sessions' && op.operation == 'INSERT',
          )
          .toList();

      expect(studyUpdate.isNotEmpty, isTrue);
      expect(sessionInsert.isNotEmpty, isTrue);
      expect(sessionInsert.first.payload.contains('[Assistência: 4]'), isTrue);

      // Testa busca global de pessoas por lição e título do estudo bíblico
      final searchByLesson = await repository.searchPeople('Lição 2');
      expect(searchByLesson.any((p) => p.id == p1.id), isTrue);

      final searchByStudyTitle = await repository.searchPeople('Família');
      expect(searchByStudyTitle.any((p) => p.id == p2.id), isTrue);
    });

    test('Reagendamento de compromisso marca o anterior como reagendado e vincula o novo via previousAppointmentId', () async {
      final person = await repository.createPerson(name: 'Davi');
      final originalStart = DateTime(2026, 10, 26, 15, 0);
      final originalEnd = originalStart.add(const Duration(minutes: 30));

      final originalAppt = await repository.createAppointment(
        personId: person.id,
        title: 'Revisita Davi',
        startTime: originalStart,
        endTime: originalEnd,
        durationMinutes: 30,
      );

      final newStart = DateTime(2026, 10, 27, 10, 0);
      final newEnd = newStart.add(const Duration(minutes: 45));
      final newAppt = await repository.rescheduleAppointment(
        oldAppointment: originalAppt,
        newStartTime: newStart,
        newEndTime: newEnd,
        durationMinutes: 45,
      );

      expect(newAppt.previousAppointmentId, equals(originalAppt.id));
      expect(newAppt.startTime, equals(newStart));
      expect(newAppt.durationMinutes, equals(45));

      final updatedOldAppt = await repository.getAppointmentById(
        originalAppt.id,
      );
      expect(updatedOldAppt!.status, equals('reagendado'));

      // Verifica fila de sincronização: UPDATE para o antigo e INSERT para o novo
      final pendingOps = await repository.getPendingSyncOperations();
      expect(
        pendingOps.any(
          (op) => op.entityId == originalAppt.id && op.operation == 'UPDATE',
        ),
        isTrue,
      );
      expect(
        pendingOps.any(
          (op) => op.entityId == newAppt.id && op.operation == 'INSERT',
        ),
        isTrue,
      );
    });

    test('Atualização de visita altera anotações, incrementa revisão e enfileira UPDATE', () async {
      final person = await repository.createPerson(name: 'Beatriz');
      final visit = await repository.createVisit(
        personId: person.id,
        dateTime: DateTime(2026, 10, 20, 10, 0),
        contactType: 'conversa_inicial',
        result: 'Mostrou interesse',
      );

      expect(visit.revision, equals(1));

      final visitToUpdate = visit.copyWith(
        notes: const Value('Anotações complementares pós-visita'),
        topicsDiscussed: const Value('Reino de Deus'),
        nextStep: const Value('Levar brochura Viva Para Sempre'),
      );
      await repository.updateVisit(visitToUpdate);

      final updatedVisit = (await repository.getVisitById(visit.id))!;
      expect(updatedVisit.notes, equals('Anotações complementares pós-visita'));
      expect(updatedVisit.topicsDiscussed, equals('Reino de Deus'));
      expect(updatedVisit.nextStep, equals('Levar brochura Viva Para Sempre'));
      expect(updatedVisit.revision, equals(2));

      final pendingOps = await repository.getPendingSyncOperations();
      expect(
        pendingOps.any(
          (op) => op.entityId == visit.id && op.operation == 'UPDATE',
        ),
        isTrue,
      );
    });

    test('Lixeira permite listar itens excluídos, restaurá-los ou excluí-los definitivamente', () async {
      final person = await repository.createPerson(name: 'Item Lixeira');
      await repository.deletePerson(person.id);

      // Listar itens na lixeira
      final deletedItems = await repository.getDeletedItems();
      expect(
        deletedItems.any(
          (item) => item['id'] == person.id && item['type'] == 'people',
        ),
        isTrue,
      );

      // Restaurar item
      await repository.restoreDeletedItem('people', person.id);
      final activePeople = await repository.getAllPeople();
      expect(activePeople.any((p) => p.id == person.id), isTrue);

      // Deletar novamente e excluir definitivamente
      await repository.deletePerson(person.id);
      await repository.permanentlyDeleteItem('people', person.id);

      final deletedAfterPerm = await repository.getDeletedItems();
      expect(deletedAfterPerm.any((item) => item['id'] == person.id), isFalse);
    });

    test('Inicialização via AppDatabaseConnection.connect(inMemory: true) persiste e lê dados', () async {
      final defaultDb = AppDatabase(
        AppDatabaseConnection.connect(inMemory: true),
      );
      final defaultRepo = AppRepository(defaultDb);
      final p = await defaultRepo.createPerson(name: 'Teste Construtor Padrao');
      expect(p.name, equals('Teste Construtor Padrao'));
      final fetched = await defaultRepo.getPersonById(p.id);
      expect(fetched?.name, equals('Teste Construtor Padrao'));
      await defaultDb.close();
    });

    test('createStudy persiste startedAt, lastSessionAt e enfileira payload de sincronização completo', () async {
      final student = await repository.createPerson(name: 'Mateus');
      final started = DateTime(2026, 7, 10, 15, 30);
      final lastSession = DateTime(2026, 10, 20, 14, 0);

      final study = await repository.createStudy(
        title: 'Estudo Histórico Mateus',
        participantPersonIds: [student.id],
        startedAt: started,
        lastSessionAt: lastSession,
        currentLesson: 18,
        currentParagraph: 4,
        status: 'ativo',
        publicationId: 'lff-book',
      );

      expect(study.title, equals('Estudo Histórico Mateus'));
      expect(study.startedAt, equals(started));
      expect(study.lastSessionAt, equals(lastSession));
      expect(study.currentLesson, equals(18));
      expect(study.currentParagraph, equals(4));

      final pendingOps = await repository.getPendingSyncOperations();
      final studyOp = pendingOps.firstWhere((op) => op.entityId == study.id);
      expect(studyOp.entityType, equals('bible_studies'));
      expect(studyOp.operation, equals('INSERT'));
      expect(studyOp.payload, contains('"startedAt"'));
      expect(studyOp.payload, contains('"lastSessionAt"'));
      expect(studyOp.payload, contains('"currentLesson":18'));
    });

    test(
      'createPerson persiste firstContactAt e lastContactAt no primeiro uso',
      () async {
        final firstContact = DateTime(2025, 5, 20);
        final lastContact = DateTime(2026, 10, 15);

        final person = await repository.createPerson(
          name: 'Carlos Oliveira',
          status: 'revisita',
          firstContactAt: firstContact,
          lastContactAt: lastContact,
        );

        expect(person.firstContactAt, equals(firstContact));
        expect(person.lastContactAt, equals(lastContact));

        final fetched = await repository.getPersonById(person.id);
        expect(fetched?.firstContactAt, equals(firstContact));
        expect(fetched?.lastContactAt, equals(lastContact));

        final pendingOps = await repository.getPendingSyncOperations();
        final personOp = pendingOps.firstWhere(
          (op) => op.entityId == person.id,
        );
        expect(personOp.payload, contains('"firstContactAt"'));
        expect(personOp.payload, contains('"lastContactAt"'));
      },
    );

    test('TC-SYNC-ADV-04: createVisit atualiza people e gera atomicamente uma operacao UPDATE para people na syncQueue com baseData', () async {
      final initialPerson = await repository.createPerson(
        name: 'Pessoa Visita Outbox',
        phone: '11999998888',
      );

      // Limpa operações pendentes da criação para isolar o teste
      await db.delete(db.syncQueue).go();

      final visitDate = DateTime(2026, 11, 2, 10, 0);
      final returnDate = DateTime(2026, 11, 9, 10, 0);

      await repository.createVisit(
        personId: initialPerson.id,
        dateTime: visitDate,
        contactType: 'revisita',
        result: 'conversou',
        nextStep: 'Levar folheto sobre o futuro',
        suggestedReturnDate: returnDate,
      );

      final pendingOps = await repository.getPendingSyncOperations();
      expect(pendingOps.length, equals(2));

      // 1. Operação para a visita (INSERT)
      final visitOp = pendingOps.firstWhere((op) => op.entityType == 'visits');
      expect(visitOp.operation, equals('INSERT'));

      // 2. Operação atômica indireta para a pessoa (UPDATE)
      final personOp = pendingOps.firstWhere((op) => op.entityType == 'people');
      expect(personOp.operation, equals('UPDATE'));
      expect(personOp.entityId, equals(initialPerson.id));
      expect(
        personOp.payload,
        contains('"nextActionNote":"Levar folheto sobre o futuro"'),
      );
      expect(personOp.payload, contains('_base'));

      // Verifica que o banco local refletiu o novo lastContactAt e revision
      final updatedPerson = await repository.getPersonById(initialPerson.id);
      expect(updatedPerson?.lastContactAt, equals(visitDate));
      expect(
        updatedPerson?.nextActionNote,
        equals('Levar folheto sobre o futuro'),
      );
      expect(updatedPerson?.revision, equals(initialPerson.revision + 1));
    });

    test('Migração de banco legado v9->v11 com colunas ausentes e NULLs não falha com Null check operator', () async {
      final raw = sql.sqlite3.openInMemory();
      raw.execute('PRAGMA user_version = 9;');
      raw.execute('''
          CREATE TABLE people (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            first_contact_at INTEGER NOT NULL,
            status TEXT,
            tags TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            revision INTEGER
          );
          INSERT INTO people (id, name, first_contact_at, status, tags, created_at, updated_at, revision)
          VALUES ('p1', 'Ana Silva', 1700000000, NULL, NULL, 1700000000, 1700000000, NULL);

          CREATE TABLE app_kv_store (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          );

          CREATE TABLE knowledge_areas (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            sort_order INTEGER,
            is_archived INTEGER,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            revision INTEGER
          );

          CREATE TABLE knowledge_notes (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            content TEXT NOT NULL DEFAULT '',
            tags TEXT,
            is_favorite INTEGER,
            review_level INTEGER,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            revision INTEGER
          );
          INSERT INTO knowledge_notes (id, title, tags, is_favorite, review_level, created_at, updated_at, revision)
          VALUES ('n1', 'Nota Legada', 'Nota Tag', NULL, NULL, 1700000000, 1700000000, NULL);

          CREATE TABLE appointments (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            start_time INTEGER NOT NULL,
            end_time INTEGER NOT NULL,
            duration_minutes INTEGER,
            status TEXT,
            is_provisional INTEGER,
            task_id TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            revision INTEGER
          );

          CREATE TABLE app_languages (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            code TEXT NOT NULL,
            symbol TEXT NOT NULL,
            diacritics TEXT,
            is_default INTEGER,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );

          CREATE TABLE ticuna_tags (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL UNIQUE,
            created_at TEXT NOT NULL
          );
          INSERT INTO ticuna_tags (id, name, created_at)
          VALUES ('t1', 'Teste Legado', '2026-01-01T00:00:00Z');
        ''');

      final upgradedDb = AppDatabase.forTesting(NativeDatabase.opened(raw));
      addTearDown(() async => upgradedDb.close());

      await upgradedDb.customSelect('SELECT 1').get();
      final tags = await upgradedDb.select(upgradedDb.ticunaTags).get();
      expect(tags.single.name, 'teste-legado');
      expect(tags.single.revision, 1);

      final peopleRows = await upgradedDb.select(upgradedDb.people).get();
      expect(peopleRows.single.tags, '[]');
      expect(peopleRows.single.revision, 1);

      final notesRows = await upgradedDb
          .select(upgradedDb.knowledgeNotes)
          .get();
      expect(notesRows.single.tags, '["nota-tag"]');
      expect(notesRows.single.propertiesJson, '{}');
      expect(notesRows.single.revision, 1);
    });
  });
}
