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
}
