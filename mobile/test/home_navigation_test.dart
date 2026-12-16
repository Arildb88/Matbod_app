import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matbod/api.dart';
import 'package:matbod/main.dart';

class _HomeApi extends MatbodApi {
  _HomeApi() : super(Uri.parse('https://matbod.example.org'));

  final additions = <Json>[];

  @override
  Future<Json> post(String path, [Json body = const {}]) async {
    expect(path, '/stores/1/stock/add');
    additions.add(body);
    return {'name': body['name'], 'quantity': body['quantity']};
  }

  @override
  Future<Json> get(String path) async => switch (path) {
    '/stores' => {
      'email': 'test@example.org',
      'stores': [
        {'id': 1, 'name': 'Demobod', 'owner': 1},
      ],
    },
    '/stores/1/snapshot' => {
      'products': [],
      'batches': [],
      'lists': [],
      'items': [],
      'lowStock': [],
    },
    _ => throw StateError('Unexpected API route: $path'),
  };
}

void main() {
  testWidgets('the Matbod title opens Bod from both other tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          api: _HomeApi(),
          onLogout: ({bool revoke = true}) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final tab in ['Lister', 'Husstand']) {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(tab),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Legg inn'), findsNothing);

      await tester.tap(find.widgetWithText(TextButton, 'Matbod'));
      await tester.pumpAndSettle();
      expect(find.text('Legg inn'), findsOneWidget);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Legg inn offers a manual form that saves without a barcode', (
    tester,
  ) async {
    final api = _HomeApi();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Legg inn'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registrer manuelt'));
    await tester.pumpAndSettle();

    final form = find.byType(AlertDialog);
    expect(find.text('Strekkode (valgfritt)'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Varenavn'),
      'Hjemmelaget suppe',
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Antall'), '3');
    await tester.tap(
      find.descendant(of: form, matching: find.text('Legg inn')),
    );
    await tester.pumpAndSettle();

    expect(api.additions.single, {
      'operationKey': isA<String>(),
      'name': 'Hjemmelaget suppe',
      'quantity': 3,
      'minimum': 0,
      'expiresOn': null,
    });
    expect(form, findsNothing);
    expect(find.text('La inn 3 × Hjemmelaget suppe.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
