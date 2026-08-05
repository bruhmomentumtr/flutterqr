// Basit smoke testler — `flutter test` ve CI için.
// `flutter create` bu dosyayı default counter-app testi ile yeniden
// yazmasın diye FlutterQrApp'i gerçekten test ediyoruz.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutterqr/main.dart';

void main() {
  setUp(() {
    // SharedPreferences için in-memory mock.
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Uygulama ana ekranı render ediyor', (WidgetTester tester) async {
    await tester.pumpWidget(const FlutterQrApp());
    // İlk frame için yeterli; AsyncValue vb. için pumpAndSettle
    // çağrılmaz çünkü kamera başlatılması gibi yan etkiler beklemek
    // sonsuz döngüye girebilir.
    await tester.pump();

    // Başlık ve iki ana eylem butonu görünür olmalı.
    expect(find.text('FlutterQR'), findsWidgets);
    expect(find.text('Veri Gönder'), findsOneWidget);
    expect(find.text('Veri Al'), findsOneWidget);
    // Footer metni iki satıra bölündü; sadece başlangıç kısmını kontrol et.
    expect(
      find.textContaining("Verici, alıcının kamera FPS"),
      findsOneWidget,
    );
  });

  testWidgets('Ayarlar ekranına gidilebiliyor', (WidgetTester tester) async {
    await tester.pumpWidget(const FlutterQrApp());
    await tester.pump();

    // AppBar'daki ayarlar ikonuna tıkla.
    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();

    expect(find.text('Ayarlar'), findsWidgets);
    expect(find.text('Sistem temasını izle'), findsOneWidget);
    expect(find.text('Titreşimli geri bildirim'), findsOneWidget);
  });
}
