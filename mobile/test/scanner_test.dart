import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matbod/api.dart';
import 'package:matbod/scanner.dart';

void main() {
  test('private LAN can use HTTP, public hosts require HTTPS', () {
    expect(
      MatbodApi.parseAddress('http://192.168.0.10:8080/').toString(),
      'http://192.168.0.10:8080',
    );
    expect(
      () => MatbodApi.parseAddress('http://example.net'),
      throwsA(isA<ApiError>()),
    );
  });

  testWidgets(
    'HID scans submit automatically and repeated scans are independent',
    (tester) async {
      final scanned = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ScannerPage(
            taking: true,
            source: ScanSource.external,
            onScan: (_, code) async {
              scanned.add(code);
              return 'Tok ut 1 vare';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> scan(LogicalKeyboardKey suffix) async {
        for (final digit in [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
        ]) {
          await tester.sendKeyDownEvent(digit, character: digit.keyLabel);
          await tester.sendKeyUpEvent(digit);
        }
        await tester.sendKeyEvent(suffix);
        await tester.pumpAndSettle();
      }

      await scan(LogicalKeyboardKey.enter);
      await scan(LogicalKeyboardKey.tab);
      expect(scanned, ['123', '123']);
      await tester.enterText(find.byType(TextField), '4006381333931');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(scanned, ['123', '123', '4006381333931']);
      expect(find.text('Tok ut 1 vare'), findsOneWidget);
    },
  );
}
