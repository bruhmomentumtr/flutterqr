// LiveCameraScanner widget'ı için smoke test. Gerçek kamera
// başlatma test ortamında mümkün olmadığından sadece widget ağacının
// kurulabildiğini ve beklenen UI elemanlarının göründüğünü doğruluyoruz.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutterqr/widgets/live_camera_scanner.dart';

void main() {
  testWidgets('LiveCameraScanner: kamera yokken yükleniyor gösterir', (
    WidgetTester tester,
  ) async {
    String? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveCameraScanner(
            onDecoded: (value) => captured = value,
          ),
        ),
      ),
    );

    // İlk frame: kamera henüz başlatılmadı → CircularProgressIndicator
    // ve yardım metni görünür.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      find.textContaining('Kameraya QR kodunu gösterin'),
      findsOneWidget,
    );
    expect(captured, isNull);
  });

  testWidgets(
      'LiveCameraScanner: allowMultiple=true çoklu mod bayrak olarak geçer',
      (WidgetTester tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveCameraScanner(
            allowMultiple: true,
            onDecoded: calls.add,
          ),
        ),
      ),
    );

    expect(find.textContaining('Kameraya QR kodunu gösterin'), findsOneWidget);
    expect(calls, isEmpty);
  });
}
