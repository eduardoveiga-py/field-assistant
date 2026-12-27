import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/official_docs/official_doc_models.dart';
import 'package:ministerio_pessoal/official_docs/official_doc_pdf_generator.dart';
import 'package:ministerio_pessoal/official_docs/official_markup_parser.dart';

void main() {
  test('OfficialMarkupParser strips <p> tags, parses ***bold italic*** and --- dividers', () {
    const markup =
        '<p style="text-align:justify;margin-left:12px">Olá ***irmãos amados***!</p>\n'
        '---\n'
        'Linha final.';
    final blocks = OfficialMarkupParser.parseBlocks(markup);
    expect(blocks.length, 3);
    expect(blocks[0].kind, OfficialBlockKind.paragraph);
    expect(blocks[0].plainText, 'Olá irmãos amados!');
    expect(blocks[0].plainText.contains('<p'), isFalse);
    expect(blocks[0].plainText.contains('*'), isFalse);
    final biRun = blocks[0].runs.firstWhere((r) => r.text == 'irmãos amados');
    expect(biRun.bold, isTrue);
    expect(biRun.italic, isTrue);
    expect(blocks[1].kind, OfficialBlockKind.divider);
    expect(blocks[2].plainText, 'Linha final.');
  });

  test('OfficialDocPdfGenerator renders long headers and metadata without throwing for all 7 styles', () async {
    final now = DateTime(2026, 12, 23);
    const header = OfficialHeaderProfile(
      id: 'h1',
      label: 'Teste Longo',
      topSubtitle: 'TESTEMUNHAS DE JEOVÁ • COMISSÃO DE SERVIÇO DA CONGREGAÇÃO',
      mainTitle: 'Congregação Central de Tabatinga do Alto Solimões',
      addressLine1: 'Avenida Marechal Rondon, 1234 — Bairro Centro Histórico, CEP 69640-000',
      addressLine2: 'Tabatinga — Amazonas — Brasil',
      contactEmail: 'congregacao.central.tabatinga@exemplo.org',
      primaryColorHex: '#1D4ED8',
      accentColorHex: '#0F766E',
      isDefault: true,
    );
    const signers = [
      SignerSlot(
        name: 'Eduardo Augusto Pereira Veiga Júnior',
        role: 'Coordenador do Corpo de Anciãos',
      ),
      SignerSlot(name: 'Carlos Henrique da Silva Oliveira', role: 'Secretário'),
      SignerSlot(
        name: 'João Batista Fernandes de Souza',
        role: 'Superintendente de Serviço',
      ),
    ];

    for (final style in OfficialDocLayoutStyle.values) {
      final doc = OfficialDocumentRecord(
        id: 'doc_${style.id}',
        docType: OfficialDocType.generalLetter,
        title: 'Carta de Teste',
        layoutStyleId: style.id,
        locationDate: 'Tabatinga, AM, 23 de dezembro de 2026',
        referenceSubject: 'Assunto bastante extenso para validar quebra de linha sem sobreposição',
        recipientLine:
            'Ao Corpo de Anciãos da Congregação Vizinha de Benjamin Constant',
        bodyMarkup: '<p style="text-align:justify">Prezados ***irmãos***, segue comunicado.</p>\n---\nFim.',
        createdAt: now,
        updatedAt: now,
      );
      final bytes = await OfficialDocPdfGenerator.generatePdfBytes(
        doc: doc,
        header: header,
        signatureGroupTitle: 'Comissão de Serviço da Congregação',
        signers: signers,
      );
      expect(bytes.length, greaterThan(500));
    }
  });
}
