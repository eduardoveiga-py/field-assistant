import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/pdf/pdf_annotation_service.dart';
import 'package:ministerio_pessoal/pdf/saved_signatures_store.dart';
import 'package:ministerio_pessoal/sync/synced_kv_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

// 1x1 transparent PNG válido
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  test('user_saved_signatures_v1 is marked syncable in SyncedKvBridge', () {
    expect(SyncedKvBridge.isSyncableKey(SavedSignaturesStore.kvKey), isTrue);
  });

  test('SavedSignaturesStore supports add, load, rename, and delete', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    expect(await SavedSignaturesStore.loadAll(db), isEmpty);

    final created = await SavedSignaturesStore.addSignature(
      db,
      name: 'Assinatura Secretário',
      pngBytes: _tinyPng,
      isInitials: false,
    );
    await SavedSignaturesStore.addSignature(
      db,
      name: 'Rubrica Rápida',
      pngBytes: _tinyPng,
      isInitials: true,
    );

    final loaded = await SavedSignaturesStore.loadAll(db);
    expect(loaded.length, 2);
    expect(loaded.any((s) => s.name == 'Assinatura Secretário'), isTrue);
    expect(loaded.any((s) => s.isInitials), isTrue);

    await SavedSignaturesStore.renameSignature(
      db,
      id: created.id,
      newName: 'Assinatura Oficial',
    );
    final renamed = await SavedSignaturesStore.loadAll(db);
    expect(renamed.any((s) => s.name == 'Assinatura Oficial'), isTrue);

    await SavedSignaturesStore.deleteSignature(db, created.id);
    final afterDelete = await SavedSignaturesStore.loadAll(db);
    expect(afterDelete.length, 1);
    expect(afterDelete.first.name, 'Rubrica Rápida');
  });

  test('PdfAnnotationService stamps signature and text producing valid %PDF- bytes', () async {
    final page = RasterizedPdfPage(
      pageIndex: 0,
      pngBytes: _tinyPng,
      widthPx: 1240,
      heightPx: 1754,
    );
    final pdfBytes = await PdfAnnotationService.buildSignedPdfFromPages(
      pages: [page],
      annotations: [
        PdfOverlayAnnotation(
          id: 'sig-1',
          pageIndex: 0,
          kind: PdfOverlayKind.signature,
          posX: 0.55,
          posY: 0.78,
          widthScale: 0.28,
          aspectRatio: 2.5,
          imageBytes: _tinyPng,
        ),
        const PdfOverlayAnnotation(
          id: 'txt-1',
          pageIndex: 0,
          kind: PdfOverlayKind.text,
          posX: 0.12,
          posY: 0.80,
          text: 'Rubricado — 25/12/2026',
          fontSizePt: 11,
          bold: true,
        ),
      ],
    );
    expect(pdfBytes.length, greaterThan(200));
    final header = ascii.decode(pdfBytes.sublist(0, 5), allowInvalid: true);
    expect(header, '%PDF-');
  });

  test(
    'buildConfrontoAnnotationsOnS26Page2 stamps items 1..9 cleanly on page 2',
    () async {
      final annotations =
          PdfAnnotationService.buildConfrontoAnnotationsOnS26Page2(
            filledDate: '01/12/2026',
            item1Formatted: 'R\$ 1.494,96',
            item2Formatted: 'R\$ 0,00',
            item3Formatted: 'R\$ 0,00',
            item4Formatted: 'R\$ 1.494,96',
            item5Rows: const [
              (reference: 'Betel #1234', amountFormatted: 'R\$ 232,00'),
              (reference: 'Despesa pend.', amountFormatted: 'R\$ 50,00'),
            ],
            item6Formatted: 'R\$ 282,00',
            item7Formatted: 'R\$ 0,00',
            item8Formatted: 'R\$ 0,00',
            item9Formatted: 'R\$ 1.212,96',
          );
      expect(annotations.every((a) => a.pageIndex == 1), isTrue);
      expect(annotations.any((a) => a.id == 's26_date'), isTrue);
      expect(annotations.any((a) => a.id == 's26_i9'), isTrue);
      // 1 date + 4 top + 2*2 pending + 4 bottom = 13 annotations
      expect(annotations.length, 13);

      final pages = [
        RasterizedPdfPage(
          pageIndex: 0,
          pngBytes: _tinyPng,
          widthPx: 1240,
          heightPx: 1754,
        ),
        RasterizedPdfPage(
          pageIndex: 1,
          pngBytes: _tinyPng,
          widthPx: 1240,
          heightPx: 1754,
        ),
      ];
      final pdfBytes = await PdfAnnotationService.stampConfrontoOnS26Pages(
        pages: pages,
        annotations: annotations,
      );
      expect(ascii.decode(pdfBytes.sublist(0, 5), allowInvalid: true), '%PDF-');

      await expectLater(
        () => PdfAnnotationService.stampConfrontoOnS26Pages(
          pages: [pages.first],
          annotations: annotations,
        ),
        throwsStateError,
      );
    },
  );

  test('stampConfrontoOnS26 defaults to last page for 3-page October S-26 and honors targetPageIndex', () async {
    final pages = [
      RasterizedPdfPage(
        pageIndex: 0,
        pngBytes: _tinyPng,
        widthPx: 1240,
        heightPx: 1754,
      ),
      RasterizedPdfPage(
        pageIndex: 1,
        pngBytes: _tinyPng,
        widthPx: 1240,
        heightPx: 1754,
      ),
      RasterizedPdfPage(
        pageIndex: 2,
        pngBytes: _tinyPng,
        widthPx: 1240,
        heightPx: 1754,
      ),
    ];
    final pdfBytes = await PdfAnnotationService.stampConfrontoOnS26(
      sourcePdfBytes: Uint8List(0),
      preRasterizedPages: pages,
      filledDate: '01/11/2026',
      item1Formatted: 'R\$ 1.000,00',
      item2Formatted: 'R\$ 0,00',
      item3Formatted: 'R\$ 0,00',
      item4Formatted: 'R\$ 1.000,00',
      item5Rows: const [],
      item6Formatted: 'R\$ 0,00',
      item7Formatted: 'R\$ 0,00',
      item8Formatted: 'R\$ 0,00',
      item9Formatted: 'R\$ 1.000,00',
    );
    expect(ascii.decode(pdfBytes.sublist(0, 5), allowInvalid: true), '%PDF-');

    final annotationsPage3 =
        PdfAnnotationService.buildConfrontoAnnotationsOnS26Page2(
          filledDate: '01/11/2026',
          item1Formatted: 'R\$ 1.000,00',
          item2Formatted: 'R\$ 0,00',
          item3Formatted: 'R\$ 0,00',
          item4Formatted: 'R\$ 1.000,00',
          item5Rows: const [],
          item6Formatted: 'R\$ 0,00',
          item7Formatted: 'R\$ 0,00',
          item8Formatted: 'R\$ 0,00',
          item9Formatted: 'R\$ 1.000,00',
          pageIndex: 2,
        );
    expect(annotationsPage3.every((a) => a.pageIndex == 2), isTrue);
    await expectLater(
      () => PdfAnnotationService.stampConfrontoOnS26Pages(
        pages: pages,
        annotations: annotationsPage3,
        targetPageIndex: 5,
      ),
      throwsRangeError,
    );
  });

  test('stampSecretaryRubricaWithReport stamps sleek badge on every page using auto whitespace placement', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final pages = [
      RasterizedPdfPage(
        pageIndex: 0,
        pngBytes: _tinyPng,
        widthPx: 1240,
        heightPx: 1754,
      ),
      RasterizedPdfPage(
        pageIndex: 1,
        pngBytes: _tinyPng,
        widthPx: 1240,
        heightPx: 1754,
      ),
    ];
    final res = await PdfAnnotationService.stampSecretaryRubricaWithReport(
      pages: pages,
      signaturePngBytes: _tinyPng,
      signerName: 'Eduardo Veiga',
      roleLabel: 'Secretário',
      statusLabel: 'Rubricado',
      dateBr: '30/11/2026',
      placement: RubricaPlacement.auto,
    );
    expect(res.placements.length, 2);
    expect(
      ascii.decode(res.pdfBytes.sublist(0, 5), allowInvalid: true),
      '%PDF-',
    );
  });
}
