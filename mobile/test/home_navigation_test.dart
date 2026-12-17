import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matbod/api.dart';
import 'package:matbod/main.dart';

class _HomeApi extends MatbodApi {
  _HomeApi() : super(Uri.parse('https://matbod.example.org'));

  final additions = <Json>[];
  final withdrawals = <Json>[];
  final products = <Json>[];
  final batches = <Json>[];

  @override
  Future<Json> post(String path, [Json body = const {}]) async {
    if (path == '/stores/1/stock/take') {
      withdrawals.add(body);
      final product = products.singleWhere(
        (p) => p['barcode'] == body['barcode'],
      );
      product['quantity'] = (product['quantity'] as int) - 1;
      return {'name': product['name'], 'quantity': 1};
    }
    if (path == '/stores/1/stock/ignore-expiry') {
      final batch = batches.singleWhere(
        (batch) => batch['id'] == body['batchId'],
      );
      batch['ignoreExpiry'] = body['ignoreExpiry'] == true ? 1 : 0;
      return {};
    }
    expect(path, '/stores/1/stock/add');
    additions.add(body);
    final product = products
        .where((p) => p['barcode'] == body['barcode'])
        .firstOrNull;
    return {
      'name': body['name'] ?? product?['name'],
      'quantity': body['quantity'],
    };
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
      'products': products,
      'batches': batches,
      'lists': [],
      'items': [],
      'lowStock': [],
    },
    _ => throw StateError('Unexpected API route: $path'),
  };
}

void main() {
  testWidgets('quick scan asks before changing stock and hides take at zero', (
    tester,
  ) async {
    const barcode = '4006381333931';
    final api = _HomeApi();
    api.products.add({
      'id': 1,
      'name': 'Melk',
      'quantity': 1,
      'minimum': 0,
      'barcode': barcode,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skann vare'));
    await tester.pumpAndSettle();
    final input = find.widgetWithText(TextField, 'Inndata fra skanner');
    final dialog = find.byType(AlertDialog);
    final take = find.descendant(of: dialog, matching: find.text('Ta ut én'));
    final add = find.descendant(of: dialog, matching: find.text('Legg inn'));

    Future<void> scan() async {
      await tester.enterText(input, barcode);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
    }

    await scan();
    expect(take, findsOneWidget);
    expect(add, findsOneWidget);
    expect(api.withdrawals, isEmpty);
    expect(api.additions, isEmpty);
    await tester.tap(take);
    await tester.pumpAndSettle();
    expect(api.withdrawals.single['barcode'], barcode);

    await scan();
    expect(take, findsNothing);
    expect(add, findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Antall'), findsOneWidget);
    expect(find.text('Velg utløpsdato'), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(api.additions.single['barcode'], barcode);
    expect(api.additions.single['quantity'], 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
    await tester.ensureVisible(find.text('Ignorer dato'));
    await tester.tap(find.text('Ignorer dato'));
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
      'ignoreExpiry': true,
    });
    expect(form, findsNothing);
    expect(find.text('La inn 3 × Hjemmelaget suppe.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('inventory warns about dates and can hide one batch warning', (
    tester,
  ) async {
    final api = _HomeApi();
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    String date(int days) =>
        today.add(Duration(days: days)).toIso8601String().split('T').first;
    api.products.add({'id': 1, 'name': 'Melk', 'quantity': 3, 'minimum': 0});
    for (final (id, days, ignored) in [(1, -1, 0), (2, 7, 0), (3, 8, 0)]) {
      api.batches.add({
        'id': id,
        'productId': 1,
        'quantity': 1,
        'expiresOn': date(days),
        'ignoreExpiry': ignored,
      });
    }
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    final expired = find.text('Utgått på dato · ${displayDate(date(-1))}');
    final soon = find.text('Går snart ut · ${displayDate(date(7))}');
    expect(expired, findsOneWidget);
    expect(soon, findsOneWidget);
    await tester.tap(find.text('Melk'));
    await tester.pumpAndSettle();
    final option = find.byKey(const ValueKey('expiry-1'));
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(expired, findsNothing);
    expect(soon, findsOneWidget);
    expect(tester.widget<CheckboxListTile>(option).value, isTrue);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(expired, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
