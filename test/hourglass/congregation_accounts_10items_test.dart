import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_models.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_repository.dart';
import 'package:ministerio_pessoal/hourglass/congregation_official_templates.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/s24_receipt_service.dart';
import 'package:ministerio_pessoal/official_docs/official_doc_models.dart';
import 'package:ministerio_pessoal/official_docs/official_doc_pdf_generator.dart';
import 'package:ministerio_pessoal/official_docs/official_logo_examples.dart';
import 'package:ministerio_pessoal/pdf/pdf_annotation_service.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/hourglass_city_addresses_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Timbre badge & diplomaticGold & logos', () {
    test('extractedCode never duplicates CONG. and respects badgeValue', () {
      const noDigits = OfficialHeaderProfile(
        id: 'h1',
        label: 'Teste',
        topSubtitle: 'CONTAS DA CONGREGAÇÃO',
        mainTitle: 'Ticuna - Santo Antônio do Içá AM',
      );
      expect(noDigits.extractedCode, '');

      const withDigits = OfficialHeaderProfile(
        id: 'h2',
        label: 'Teste 2',
        topSubtitle: 'CONGREGAÇÃO (154484)',
      );
      expect(withDigits.extractedCode, '154484');

      const withOverride = OfficialHeaderProfile(
        id: 'h3',
        label: 'Teste 3',
        topSubtitle: 'CONGREGAÇÃO (154484)',
        badgeTitle: 'CONG.',
        badgeValue: '998877',
      );
      expect(withOverride.extractedCode, '998877');
    });

    test('formatBrPhone masks mobile, landline, +55, prefixed text and preserves emails', () {
      expect(
        OfficialHeaderProfile.formatBrPhone('16993434431'),
        '(16) 99343-4431',
      );
      expect(
        OfficialHeaderProfile.formatBrPhone('Telefone: 16993434431'),
        'Telefone: (16) 99343-4431',
      );
      expect(
        OfficialHeaderProfile.formatBrPhone('1633434431'),
        '(16) 3343-4431',
      );
      expect(
        OfficialHeaderProfile.formatBrPhone('5516993434431'),
        '+55 (16) 99343-4431',
      );
      expect(
        OfficialHeaderProfile.formatBrPhone('ticuna@jwpub.org'),
        'ticuna@jwpub.org',
      );
      // Garante idempotência (chamar 3x seguidas nunca adiciona parênteses extras)
      final once = OfficialHeaderProfile.formatBrPhone('Telefone: 16993434431');
      final twice = OfficialHeaderProfile.formatBrPhone(once);
      final thrice = OfficialHeaderProfile.formatBrPhone(twice);
      expect(once, 'Telefone: (16) 99343-4431');
      expect(twice, 'Telefone: (16) 99343-4431');
      expect(thrice, 'Telefone: (16) 99343-4431');
      // Corrige automaticamente parênteses duplicados de PDFs/perfis antigos
      expect(
        OfficialHeaderProfile.formatBrPhone('Telefone: (((16) 99343-4431'),
        'Telefone: (16) 99343-4431',
      );
    });

    test(
      'long wrapping footer quote + phone + email renders cleanly in PDF',
      () async {
        final now = DateTime(2026, 12, 26);
        final pdfBytes = await OfficialDocPdfGenerator.generatePdfBytes(
          doc: OfficialDocumentRecord(
            id: 'd_footer',
            title: 'Resolução Teste Rodapé',
            docType: OfficialDocType.generalLetter,
            layoutStyleId: OfficialDocLayoutStyle.executiveMinimal.id,
            fontSpec: const OfficialFontSpec(),
            includeHeader: true,
            includeSignature: true,
            locationDate: '01/09/2026',
            referenceSubject: 'Resolução Mensal',
            recipientLine: 'Pasta de Aprovações Permanentes',
            bodyMarkup: 'Teste de rodapé longo com quebra de linha.',
            createdAt: now,
            updatedAt: now,
          ),
          header: const OfficialHeaderProfile(
            id: 'hdr_footer',
            label: 'Padrão',
            topSubtitle: 'CONTAS DA CONGREGAÇÃO',
            mainTitle: 'Ticuna - Santo Antônio do Içá AM',
            addressLine1: 'Av. Presidente Médici, 467\nCampinas I\nSanto Antônio do Içá, AM\n69680-000',
            contactPhone: 'Telefone: 16993434431',
            contactEmail: 'ticuna@jwpub.org',
            footerNote: 'Estamos assim evitando que alguém nos critique com relação a essa contribuição generosa da qual estamos cuidando. Pois ‘cuidamos de tudo honestamente, não somente à vista de Jeová, mas também à vista dos homens’ - 2 Cor. 8:20–21',
            showPageNumbers: true,
            badgeTitle: 'CONG.',
            badgeValue: '154484',
          ),
          signatureGroupTitle: 'Pelo Corpo de Anciãos,',
          signers: const [
            SignerSlot(name: 'Danilo Sousa Rick', role: 'Coordenador'),
          ],
        );
        expect(pdfBytes.length, greaterThan(800));
        expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
      },
    );

    test('diplomaticGold, executiveMinimal and both example logos generate valid PDFs', () async {
      final now = DateTime(2026, 12, 26);
      for (final style in [
        OfficialDocLayoutStyle.diplomaticGold,
        OfficialDocLayoutStyle.executiveMinimal,
        OfficialDocLayoutStyle.contemporaryPanel,
        OfficialDocLayoutStyle.editorialModern,
      ]) {
        for (final exId in [
          '',
          OfficialLogoExample.emblemaCircularId,
          OfficialLogoExample.monogramaModernoId,
        ]) {
          final pdfBytes = await OfficialDocPdfGenerator.generatePdfBytes(
            doc: OfficialDocumentRecord(
              id: 'd1',
              title: 'Resolução Teste',
              docType: OfficialDocType.generalLetter,
              layoutStyleId: style.id,
              fontSpec: const OfficialFontSpec(),
              includeHeader: true,
              includeSignature: true,
              locationDate: '26/12/2026',
              referenceSubject: 'Teste',
              recipientLine: 'Permanentes',
              bodyMarkup:
                  'Texto **de teste** para validar cabeçalho e logotipo.',
              createdAt: now,
              updatedAt: now,
            ),
            header: OfficialHeaderProfile(
              id: 'hdr',
              label: 'Padrão',
              topSubtitle: 'CONTAS DA CONGREGAÇÃO',
              mainTitle: 'Ticuna - Santo Antônio do Içá AM',
              badgeTitle: 'CONG.',
              badgeValue: '154484',
              logoExampleId: exId,
            ),
            signatureGroupTitle: 'Pelo Corpo de Anciãos,',
            signers: const [
              SignerSlot(name: 'Danilo', role: 'Coordenador'),
              SignerSlot(name: 'Eduardo', role: 'Secretário'),
            ],
          );
          expect(pdfBytes.length, greaterThan(800));
          expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
        }
      }
    });
  });

  group('Decoupled Timbre × Modelo & flat Permanente ZIP', () {
    test('legacy letterheadConfigJson migrates seamlessly into resolveLetterheadProfiles', () {
      final legacy = CongregationAccountsState(
        letterheadConfigJson: {
          'layoutStyleId': OfficialDocLayoutStyle.executiveMinimal.id,
          'mainTitle': 'CONG. ANTIGA',
          'badgeValue': '123456',
        },
      );
      final profiles = CongregationOfficialTemplates.resolveLetterheadProfiles(
        legacy,
      );
      expect(profiles.length, 1);
      expect(
        profiles.first.layoutStyleId,
        OfficialDocLayoutStyle.executiveMinimal.id,
      );
      expect(profiles.first.mainTitle, 'CONG. ANTIGA');
      expect(profiles.first.badgeValue, '123456');
    });

    test('outros_permanentes slot exists and permanent ZIP is flat (no subfolders)', () async {
      expect(
        CongregationAccountsState.permanentSlots.any(
          (s) => s.key == 'outros_permanentes',
        ),
        isTrue,
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = CongregationAccountsRepository(db: db);

      final dummyPdf = Uint8List.fromList('%PDF-1.4\n%%EOF\n'.codeUnits);
      await repo.addDocument(
        scope: AccountFolderScope.permanent,
        periodKey: 'permanent',
        slotKey: 'resolucao_mensal',
        fileName: 'resolucao.pdf',
        mimeType: 'application/pdf',
        bytes: dummyPdf,
        sourceMeta: {
          'kind': 'template',
          'templateId': 'builtin_resolucaoObraMundial',
        },
      );
      await repo.addDocument(
        scope: AccountFolderScope.permanent,
        periodKey: 'permanent',
        slotKey: 'outros_permanentes',
        fileName: 'ata_extra.pdf',
        mimeType: 'application/pdf',
        bytes: dummyPdf,
      );

      final zipRes = await repo.exportAuditZipBytes(
        monthsFilter: const [],
        includePermanent: true,
        fetchMissingFromCloud: false,
      );
      final archive = ZipDecoder().decodeBytes(zipRes.zipBytes);
      final permPaths = archive.files
          .where((f) => f.name.startsWith('02 Aprovações Permanentes/'))
          .map((f) => f.name)
          .toList();
      expect(permPaths.length, 2);
      for (final p in permPaths) {
        // Exatamente 1 barra: "02 Aprovações Permanentes/<arquivo>"
        expect('/'.allMatches(p).length, 1, reason: 'Path must be flat: $p');
      }
    });
  });

  group('S-24 Receipt Builder', () {
    test(
      'S24ReceiptData serializes, computes total, and renders valid PDF',
      () async {
        const receipt = S24ReceiptData(
          id: 's24_test1',
          monthKey: '2026-12',
          dateBr: '26/12/2026',
          type: S24ReceiptType.donativo,
          worldWorkCents: 15000,
          localCongregationCents: 25050,
          extraLines: [
            (description: 'Construção', amountCents: 5000),
            (description: '', amountCents: 0),
            (description: '', amountCents: 0),
          ],
          filledBy: 'Juliana Silva',
          checkedBy: 'Eduardo Veiga',
        );
        expect(receipt.totalCents, 45050);

        final decoded = S24ReceiptData.fromJson(receipt.toJson());
        expect(decoded.type, S24ReceiptType.donativo);
        expect(decoded.totalCents, 45050);
        expect(decoded.checkedBy, 'Eduardo Veiga');

        final pdfBytes = await S24ReceiptPdfService.generatePdfBytes(receipt);
        expect(pdfBytes.length, greaterThan(600));
        expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
      },
    );
  });

  group('Image rotation 90 CW', () {
    test('rotateImage90 swaps image width and height', () async {
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      c.drawRect(
        const ui.Rect.fromLTWH(0, 0, 40, 20),
        ui.Paint()..color = const ui.Color(0xFF0000FF),
      );
      final img = await rec.endRecording().toImage(40, 20);
      final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer
          .asUint8List();
      img.dispose();

      final rotated = await PdfAnnotationService.rotateImage90(png);
      final codec = await ui.instantiateImageCodec(rotated);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 20);
      expect(frame.image.height, 40);
      frame.image.dispose();
      codec.dispose();
    });
  });

  group('Territory City Addresses View', () {
    testWidgets('lists addresses and filters by search and tag', (
      tester,
    ) async {
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          id: 1,
          name: 'Ticuna',
          number: 154484,
          address: 'Santo Antônio do Içá, AM',
        ),
        territories: [
          HourglassTerritory(id: 10, number: '1', locality: 'Cidade'),
        ],
        territoryAddresses: [
          HourglassTerritoryAddress(
            id: 1,
            territoryId: 10,
            name: 'João Silva',
            line1: 'Rua das Flores, 12',
            city: 'Santo Antônio do Içá',
            phone: '97999990000',
            tags: const ['Ticuna', 'Revisita'],
          ),
          HourglassTerritoryAddress(
            id: 2,
            territoryId: 10,
            name: 'Maria Souza',
            line1: 'Av. Central, 99',
            city: 'Santo Antônio do Içá',
            tags: const ['Português'],
            dnc: true,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: HourglassCityAddressesView(workspace: ws)),
          ),
        ),
      );
      expect(find.text('João Silva'), findsOneWidget);
      expect(find.text('Maria Souza'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilterChip, 'Ticuna'));
      await tester.pumpAndSettle();
      expect(find.text('João Silva'), findsOneWidget);
      expect(find.text('Maria Souza'), findsNothing);
    });
  });
}
