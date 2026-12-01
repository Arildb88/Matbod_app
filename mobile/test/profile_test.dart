import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matbod/api.dart';
import 'package:matbod/profile.dart';

class ProfileApi extends MatbodApi {
  ProfileApi() : super(Uri.parse('https://matbod.example.net'));

  final requests = <(String, Json)>[];

  @override
  Future<Json> get(String path) async {
    expect(path, '/profile');
    return {
      'email': 'owner@example.net',
      'hasPassword': true,
      'providers': [],
      'linked': [],
    };
  }

  @override
  Future<Json> post(String path, [Json body = const {}]) async {
    requests.add((path, body));
    return {};
  }
}

void main() {
  testWidgets(
    'profile validates a new password and confirms account deletion',
    (tester) async {
      final api = ProfileApi();
      var deleted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => ProfilePage(
                      api: api,
                      onDeleted: () async {
                        deleted = true;
                      },
                    ),
                  ),
                ),
                child: const Text('Åpne profil'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Åpne profil'));
      await tester.pumpAndSettle();
      expect(find.text('owner@example.net'), findsOneWidget);

      await tester.tap(find.text('Endre passord'));
      await tester.pumpAndSettle();
      for (final (index, value) in [
        'old-pass',
        'new-password',
        'mistyped',
      ].indexed) {
        await tester.enterText(find.byType(TextFormField).at(index), value);
      }
      await tester.tap(find.text('Lagre passord'));
      await tester.pumpAndSettle();
      expect(find.text('Passordene må være like.'), findsOneWidget);
      expect(api.requests, isEmpty);
      await tester.enterText(find.byType(TextFormField).last, 'new-password');
      await tester.tap(find.text('Lagre passord'));
      await tester.pumpAndSettle();
      expect(api.requests.single.$1, '/profile/password');

      await tester.tap(find.text('Slett konto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Avbryt'));
      await tester.pumpAndSettle();
      expect(api.requests.length, 1);
      await tester.tap(find.text('Slett konto'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'new-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Slett konto'));
      await tester.pumpAndSettle();
      expect(api.requests.last.$1, '/profile/delete');
      expect(api.requests.last.$2, {
        'password': 'new-password',
        'confirm': true,
      });
      expect(deleted, true);
    },
  );
}
