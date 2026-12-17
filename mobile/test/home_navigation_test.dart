import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
  final lists = <Json>[];
  final items = <Json>[];
  final stores = <Json>[
    {'id': 1, 'name': 'Demobod', 'owner': 1},
  ];
  int expiryWarningDays = 10;

  @override
  Future<Json> post(String path, [Json body = const {}]) async {
    if (path == '/stores') {
      final id = stores.length + 1;
      stores.add({'id': id, 'name': body['name'], 'owner': 1});
      return {'id': id};
    }
    if (path == '/stores/1/product-images/catalog') return {};
    if (path == '/profile/expiry-warning') {
      expiryWarningDays = body['days'] as int;
      return {'expiryWarningDays': expiryWarningDays};
    }
    if (path == '/stores/1/stock/take') {
      withdrawals.add(body);
      final product = products.singleWhere(
        (p) => body['productId'] != null
            ? p['id'] == body['productId']
            : p['barcode'] == body['barcode'],
      );
      product['quantity'] = (product['quantity'] as int) - 1;
      return {'name': product['name'], 'quantity': 1};
    }
    if (path == '/stores/1/stock/delete') {
      final product = products.singleWhere((p) => p['id'] == body['productId']);
      expect(body['quantity'], product['quantity']);
      products.remove(product);
      return {'name': product['name'], 'quantity': body['quantity']};
    }
    if (path == '/stores/1/stock/quantity') {
      final product = products.singleWhere((p) => p['id'] == body['productId']);
      expect(body['expectedQuantity'], product['quantity']);
      product['quantity'] = body['quantity'];
      return {'name': product['name'], 'quantity': body['quantity']};
    }
    if (path == '/stores/1/minimum') {
      final product = products.singleWhere((p) => p['id'] == body['id']);
      product['minimum'] = body['minimum'];
      return {};
    }
    if (path == '/stores/1/stock/expiry') {
      final batch = batches.singleWhere(
        (batch) => batch['id'] == body['batchId'],
      );
      expect(body['productId'], batch['productId']);
      expect(body['expectedExpiresOn'], batch['expiresOn']);
      batch['expiresOn'] = body['expiresOn'];
      return {};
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
    if (body['shoppingItem'] case final Json shopping) {
      items.removeWhere((item) => item['id'] == shopping['id']);
    }
    if (product != null) {
      product['quantity'] =
          (product['quantity'] as int) + (body['quantity'] as int);
    }
    return {
      'name': body['name'] ?? product?['name'],
      'quantity': body['quantity'],
    };
  }

  @override
  Future<Json> get(String path) async => switch (path) {
    '/stores' => {
      'email': 'test@example.org',
      'expiryWarningDays': expiryWarningDays,
      'stores': stores,
    },
    '/stores/1/snapshot' => {
      'products': products,
      'batches': batches,
      'lists': lists,
      'items': items,
      'lowStock': [],
    },
    '/stores/2/snapshot' => {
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
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('Slett vare distinguishes one unit from deleting all stock', (
    tester,
  ) async {
    final api = _HomeApi();
    api.products.add({'id': 1, 'name': 'Kaffe', 'quantity': 3, 'minimum': 0});
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaffe'));
    await tester.pumpAndSettle();
    final delete = find.text('Slett vare');
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(api.products.single['quantity'], 3);
    await tester.tap(find.text('Slett én'));
    await tester.pumpAndSettle();
    expect(api.withdrawals.single['productId'], 1);
    expect(api.products.single['quantity'], 2);
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Slett alle'));
    await tester.pumpAndSettle();
    expect(api.products, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'shopping scan receives one product and the pantry can edit its quantity',
    (tester) async {
      const barcode = '4006381333931';
      final api = _HomeApi();
      api.products.add({
        'id': 1,
        'name': 'Kaffe',
        'quantity': 1,
        'minimum': 0,
        'barcode': barcode,
      });
      api.lists.add({'id': 5, 'name': 'Innkjøp', 'automatic': 0});
      api.items.add({'id': 6, 'name': 'Kaffe', 'quantity': 1, 'listId': 5});
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
        ),
      );
      await tester.pumpAndSettle();
      final nav = find.byType(NavigationBar);
      await tester.tap(find.descendant(of: nav, matching: find.text('Lister')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skann til bod'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skriv inn strekkode'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), barcode);
      await tester.tap(find.text('Bruk kode'));
      await tester.pumpAndSettle();
      expect(api.additions.single['barcode'], barcode);
      expect(api.additions.single['quantity'], 1);
      expect((api.additions.single['shoppingItem'] as Json)['id'], 6);
      expect(find.text('Listen er tom'), findsOneWidget);
      await tester.tap(find.descendant(of: nav, matching: find.text('Bod')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaffe'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Endre vare'));
      await tester.tap(find.text('Endre vare'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Endre antall'));
      await tester.pumpAndSettle();
      final quantity = find.widgetWithText(TextField, 'Nytt antall på lager');
      expect(tester.widget<TextField>(quantity).controller!.text, '2');
      await tester.enterText(quantity, '4');
      await tester.tap(find.text('Lagre'));
      await tester.pumpAndSettle();
      expect(api.products.single['quantity'], 4);
      await tester.tap(find.text('Endre vare'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Minimum på lager'));
      await tester.pumpAndSettle();
      final minimum = find.widgetWithText(TextField, 'Minimum på lager');
      expect(tester.widget<TextField>(minimum).controller!.text, '0');
      await tester.enterText(minimum, '3');
      await tester.tap(find.text('Lagre'));
      await tester.pumpAndSettle();
      expect(api.products.single['minimum'], 3);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Bod can create and switch between pantries', (tester) async {
    final api = _HomeApi();
    api.products.add({'id': 1, 'name': 'Kaffe', 'quantity': 2, 'minimum': 0});
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kaffe'), findsOneWidget);
    await tester.tap(find.text('Boder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Opprett bod'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Vaskerom');
    await tester.tap(find.text('Lagre'));
    await tester.pumpAndSettle();
    expect(find.text('Vaskerom'), findsOneWidget);
    expect(find.text('Kaffe'), findsNothing);
    await tester.tap(find.text('Boder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Demobod'));
    await tester.pumpAndSettle();
    expect(find.text('Kaffe'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Ta ut accepts a manually entered barcode without a scanner', (
    tester,
  ) async {
    final api = _HomeApi();
    api.products.add({
      'id': 1,
      'name': 'Melk',
      'quantity': 2,
      'minimum': 0,
      'barcode': '0036000291452',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ta ut'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skriv inn strekkode'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '03 60');
    await tester.tap(find.text('Bruk kode'));
    await tester.pumpAndSettle();
    expect(find.text('Skriv inn en gyldig strekkode.'), findsOneWidget);
    expect(api.withdrawals, isEmpty);
    await tester.enterText(field, '036000291452');
    await tester.tap(find.text('Bruk kode'));
    await tester.pumpAndSettle();
    expect(api.withdrawals.single['barcode'], '0036000291452');
    expect(api.products.single['quantity'], 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('empty products appear only when needed on the automatic list', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _HomeApi();
    final low = {
      'id': 2,
      'name': 'Kaffe',
      'quantity': 0,
      'minimum': 2,
      'restockChecked': 1,
    };
    api.products.addAll([
      {'id': 1, 'name': 'Appelsin', 'quantity': 0, 'minimum': 0},
      low,
      {'id': 3, 'name': 'Melk', 'quantity': 2, 'minimum': 0},
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    final heading = find.text('Utsolgt');
    expect(find.text('Appelsin'), findsNothing);
    expect(find.text('Melk'), findsOneWidget);
    expect(find.text('Kaffe'), findsOneWidget);
    expect(find.text('Krysset av i handlelisten'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Kaffe')).dy,
      greaterThan(tester.getTopLeft(heading).dy),
    );

    low['quantity'] = 2;
    await tester.tap(find.byTooltip('Oppdater'));
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
    expect(find.text('Kaffe'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('inventory search matches name and barcode prefixes', (
    tester,
  ) async {
    final api = _HomeApi();
    api.products.addAll([
      {
        'id': 1,
        'name': 'Appelsin',
        'quantity': 1,
        'minimum': 0,
        'barcode': '4012345678901',
      },
      {
        'id': 2,
        'name': 'Artisjokk',
        'quantity': 1,
        'minimum': 0,
        'barcode': '0036000291452',
      },
      {
        'id': 3,
        'name': 'Melk',
        'quantity': 1,
        'minimum': 0,
        'barcode': '7030000000000',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onLogout: ({bool revoke = true}) async {}),
      ),
    );
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('product-search'));
    expect(find.byTooltip('Søk med kamera'), findsOneWidget);
    await tester.enterText(search, 'a');
    await tester.pump();
    expect(find.text('Appelsin'), findsOneWidget);
    expect(find.text('Artisjokk'), findsOneWidget);
    expect(find.text('Melk'), findsNothing);
    await tester.enterText(search, 'Ar');
    await tester.pump();
    expect(find.text('Appelsin'), findsNothing);
    expect(find.text('Artisjokk'), findsOneWidget);
    await tester.enterText(search, '40');
    await tester.pump();
    expect(find.text('Appelsin'), findsOneWidget);
    expect(find.text('Artisjokk'), findsNothing);
    await tester.enterText(search, '036000291452');
    await tester.pump();
    expect(find.text('Artisjokk'), findsOneWidget);
    expect(find.text('Appelsin'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('background scans require opt-in and ask before changing stock', (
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
    expect(find.text('Skann vare'), findsNothing);
    final dialog = find.byType(AlertDialog);
    final take = find.descendant(of: dialog, matching: find.text('Ta ut én'));
    final add = find.descendant(of: dialog, matching: find.text('Legg inn'));

    Future<void> scan({bool withSuffix = true}) async {
      const digits = [
        LogicalKeyboardKey.digit0,
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
        LogicalKeyboardKey.digit6,
        LogicalKeyboardKey.digit7,
        LogicalKeyboardKey.digit8,
        LogicalKeyboardKey.digit9,
      ];
      for (final char in barcode.split('')) {
        final key = digits[int.parse(char)];
        await tester.sendKeyDownEvent(key, character: char);
        await tester.sendKeyUpEvent(key);
      }
      if (withSuffix) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } else {
        await tester.pump(const Duration(milliseconds: 450));
      }
      await tester.pumpAndSettle();
    }

    Future<void> openSettings() async {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Husstand'),
        ),
      );
      await tester.pumpAndSettle();
      if (find.text('Ekstern strekkodeskanner').evaluate().isEmpty) {
        await tester.tap(find.text('Innstillinger'));
        await tester.pumpAndSettle();
      }
    }

    Future<void> openBod() async {
      await tester.tap(find.widgetWithText(TextButton, 'Matbod'));
      await tester.pumpAndSettle();
    }

    await scan();
    expect(dialog, findsNothing);
    await openSettings();
    final scannerSwitch = find.widgetWithText(
      SwitchListTile,
      'Ekstern strekkodeskanner',
    );
    expect(tester.widget<SwitchListTile>(scannerSwitch).value, isFalse);
    await tester.tap(scannerSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(scannerSwitch).value, isTrue);
    await openBod();

    final search = find.byKey(
      const ValueKey('product-search'),
      skipOffstage: false,
    );
    await tester.enterText(search, 'Mel');
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    await scan(withSuffix: false);
    expect(take, findsOneWidget);
    expect(add, findsOneWidget);
    expect(tester.widget<TextField>(search).controller!.text, barcode);
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
    expect(api.withdrawals, isEmpty);
    expect(api.additions, isEmpty);
    await tester.tap(take);
    await tester.pumpAndSettle();
    expect(api.withdrawals.single['barcode'], barcode);

    await tester.enterText(search, '');
    await tester.enterText(search, barcode);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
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
    await openSettings();
    await tester.tap(scannerSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(scannerSwitch).value, isFalse);
    await openBod();
    await scan();
    expect(dialog, findsNothing);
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
    final today = DateTime.now();
    String offsetDate(int months) {
      final target = DateTime(today.year, today.month + months);
      final lastDay = DateTime(target.year, target.month + 1, 0).day;
      return displayDate(
        DateTime(
          target.year,
          target.month,
          today.day.clamp(1, lastDay),
        ).toIso8601String().split('T').first,
      );
    }

    for (final (label, months) in [('+6 måneder', 6), ('+1 år', 12)]) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text(offsetDate(months)), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Fjern dato'));
    await tester.tap(find.text('Fjern dato'));
    await tester.pumpAndSettle();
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
    for (final (id, days, ignored) in [(1, -1, 0), (2, 10, 0), (3, 11, 0)]) {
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
    final soon = find.text('Går snart ut · ${displayDate(date(10))}');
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
    final edit = find.text('Endre vare');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final expiredBatch = find.widgetWithText(ListTile, displayDate(date(-1)));
    final clear = find.descendant(
      of: expiredBatch,
      matching: find.byTooltip('Fjern utløpsdato'),
    );
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(api.batches.first['expiresOn'], isNull);
    expect(api.batches[1]['expiresOn'], date(10));
    expect(expired, findsNothing);
    final navigation = find.byType(NavigationBar);
    await tester.tap(
      find.descendant(of: navigation, matching: find.text('Husstand')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Innstillinger'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Datovarsler'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Dager før utløpsdato'),
      '9',
    );
    await tester.tap(find.text('Lagre'));
    await tester.pumpAndSettle();
    expect(api.expiryWarningDays, 9);
    await tester.tap(
      find.descendant(of: navigation, matching: find.text('Bod')),
    );
    await tester.pumpAndSettle();
    expect(expired, findsOneWidget);
    expect(soon, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
