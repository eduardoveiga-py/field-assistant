import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/ui/widgets/collapsible_filter_header.dart';

void main() {
  testWidgets(
    'CollapsibleFilterHeader toggles manually and reacts to scroll direction',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollapsibleFilterHeader(
              hasActiveFilters: true,
              activeFilterSummary: 'Busca ativa',
              header: const SizedBox(
                height: 60,
                child: Text('BARRA DE PESQUISA'),
              ),
              child: ListView.builder(
                itemCount: 40,
                itemBuilder: (_, i) =>
                    SizedBox(height: 60, child: Text('Item $i')),
              ),
            ),
          ),
        ),
      );

      expect(find.text('BARRA DE PESQUISA'), findsOneWidget);

      // Scroll down hides the header
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.text('BARRA DE PESQUISA'), findsNothing);
      expect(find.text('Busca ativa'), findsOneWidget);

      // Scroll up reveals the header
      await tester.drag(find.byType(ListView), const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(find.text('BARRA DE PESQUISA'), findsOneWidget);

      // Manual toggle hides and shows again
      await tester.tap(find.byKey(const ValueKey('btn_toggle_filters')));
      await tester.pumpAndSettle();
      expect(find.text('BARRA DE PESQUISA'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('btn_toggle_filters')));
      await tester.pumpAndSettle();
      expect(find.text('BARRA DE PESQUISA'), findsOneWidget);
    },
  );
}
