// `ImageQrScanner` widget'ı için smoke test. Tüm platformlarda
// (Android/iOS/macOS dahil) widget ağacı kurulabilir mi, dosya seçici
// butonu görünür mü kontrol eder. `flutter_zxing` ile gerçek görüntü
// çözümleme test edilmez — bu zaten paketin kendi testlerinin işi.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutterqr/widgets/image_qr_scanner.dart';

void main() {
  testWidgets('ImageQrScanner: dosya seçici butonu görünüyor', (
    WidgetTester tester,
  ) async {
    String? captured;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImageQrScanner(
            onDecoded: (value) => captured = value,
          ),
        ),
      ),
    );

    // Default: dosya seçici düğmesi + yardım metni.
    expect(find.text('QR Görüntüsünü Seç'), findsOneWidget);
    expect(
      find.textContaining('ZXing'),
      findsOneWidget,
    );
    expect(captured, isNull);
  });

  testWidgets(
      'ImageQrScanner: allowMultiple=true çoklu dosya modunda çalışır',
      (WidgetTester tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImageQrScanner(
            allowMultiple: true,
            onDecoded: calls.add,
          ),
        ),
      ),
    );

    expect(find.text('QR Görüntüsünü Seç'), findsOneWidget);
    expect(calls, isEmpty);
  });
}