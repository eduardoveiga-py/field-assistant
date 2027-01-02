import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/pdf/pdf_annotation_service.dart';
import 'package:ministerio_pessoal/pdf/statement_cutoff_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tinyPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  group('StatementCutoffService', () {
    test('serializes and restores cutoff lines from sourceMeta', () {
      const original = StatementCutoffLine(
        id: 'line-1',
        pageIndex: 2,
        yNorm: 0.24,
        dimSide: StatementDimSide.below,
        label: 'Fim Nov/2026',
      );
      final meta = {
        'statementCutoffs': [original.toJson()],
      };
      final restored = StatementCutoffLine.listFromMeta(meta);
      expect(restored, hasLength(1));
      expect(restored.single.id, 'line-1');
      expect(restored.single.pageIndex, 2);
      expect(restored.single.yNorm, closeTo(0.24, 1e-6));
      expect(restored.single.dimSide, StatementDimSide.below);
      expect(restored.single.label, 'Fim Nov/2026');
    });

    test('computeDimBandsForPage dims before start page, after end page, and merges overlaps', () {
      const lines = [
        StatementCutoffLine(
          id: 'start',
          pageIndex: 1,
          yNorm: 0.30,
          dimSide: StatementDimSide.above,
        ),
        StatementCutoffLine(
          id: 'end',
          pageIndex: 1,
          yNorm: 0.72,
          dimSide: StatementDimSide.below,
        ),
      ];

      final p0 = StatementCutoffService.computeDimBandsForPage(
        pageIndex: 0,
        allLines: lines,
        dimOutsidePages: true,
      );
      expect(p0, hasLength(1));
      expect(p0.single.topNorm, 0.0);
      expect(p0.single.bottomNorm, 1.0);

      final p1 = StatementCutoffService.computeDimBandsForPage(
        pageIndex: 1,
        allLines: lines,
        dimOutsidePages: true,
      );
      expect(p1, hasLength(2));
      expect(p1[0].topNorm, 0.0);
      expect(p1[0].bottomNorm, closeTo(0.30, 1e-6));
      expect(p1[1].topNorm, closeTo(0.72, 1e-6));
      expect(p1[1].bottomNorm, 1.0);

      final p2 = StatementCutoffService.computeDimBandsForPage(
        pageIndex: 2,
        allLines: lines,
        dimOutsidePages: true,
      );
      expect(p2, hasLength(1));
      expect(p2.single.topNorm, 0.0);
      expect(p2.single.bottomNorm, 1.0);

      final p2NoOutside = StatementCutoffService.computeDimBandsForPage(
        pageIndex: 2,
        allLines: lines,
        dimOutsidePages: false,
      );
      expect(p2NoOutside, isEmpty);

      // Overlapping bands merge into a single wash so text is never double-dimmed.
      final overlapping = StatementCutoffService.computeDimBandsForPage(
        pageIndex: 0,
        allLines: const [
          StatementCutoffLine(
            id: 'a',
            pageIndex: 0,
            yNorm: 0.60,
            dimSide: StatementDimSide.above,
          ),
          StatementCutoffLine(
            id: 'b',
            pageIndex: 0,
            yNorm: 0.40,
            dimSide: StatementDimSide.below,
          ),
        ],
        dimOutsidePages: false,
      );
      expect(overlapping, hasLength(1));
      expect(overlapping.single.topNorm, 0.0);
      expect(overlapping.single.bottomNorm, 1.0);
    });

    test('detectTorreDeVigiaPagesFromText finds closing PIX page', () {
      const sample =
          '03-11-2026 Rendimentos R\$ 0,36\f'
          '14-11-2026 Pix enviado Mizael R\$ -50,00\f'
          '30-11-2026 Pix enviado Associacao Torre de Vigia de Biblias e Tratados R\$ -232,00';
      expect(StatementCutoffService.detectTorreDeVigiaPagesFromText(sample), [
        2,
      ]);
    });

    test('applyStatementCutoffsToPdf produces valid PDF bytes', () async {
      final pages = [
        RasterizedPdfPage(
          pageIndex: 0,
          pngBytes: tinyPng,
          widthPx: 210,
          heightPx: 297,
        ),
        RasterizedPdfPage(
          pageIndex: 1,
          pngBytes: tinyPng,
          widthPx: 210,
          heightPx: 297,
        ),
        RasterizedPdfPage(
          pageIndex: 2,
          pngBytes: tinyPng,
          widthPx: 210,
          heightPx: 297,
        ),
      ];
      final out = await StatementCutoffService.applyStatementCutoffsToPdf(
        pages: pages,
        lines: const [
          StatementCutoffLine(
            id: 's',
            pageIndex: 0,
            yNorm: 0.35,
            dimSide: StatementDimSide.above,
            label: 'Início Nov/2026',
          ),
          StatementCutoffLine(
            id: 'e',
            pageIndex: 2,
            yNorm: 0.25,
            dimSide: StatementDimSide.below,
            label: 'Fim Nov/2026',
          ),
        ],
      );
      expect(latin1.decode(out.sublist(0, 5)), '%PDF-');
      expect(out.length, greaterThan(500));
    });
  });
}
