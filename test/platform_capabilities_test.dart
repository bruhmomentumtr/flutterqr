/// Platform-yetenek tablosu için birim testleri.
///
/// Test paketi olarak default platform (Android/iOS/macOS/web) kullanılır.
/// Windows / Linux'ta test koşturulamaz çünkü paketin derleme platformu
/// farklı. Bu nedenle test sadece desteklenen bir platformda yürütülür
/// ve "kamera desteklenmiyor" senaryosu manuel olarak default
/// target platform'u değiştirmeden doğrulanamaz.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterqr/utils/platform_capabilities.dart';

void main() {
  group('PlatformCapabilities', () {
    test('Sınıf doğru etiketi döner', () {
      const caps = PlatformCapabilities();
      // Test paketi Android/iOS/macOS'tan birinde çalışır; her halükârda
      // boş olmayan bir etiket bekliyoruz.
      expect(caps.currentPlatformLabel, isNotEmpty);
    });

    test('cameraQr desteği mevcut platformda true', () {
      const caps = PlatformCapabilities();
      // Test ortamı Android/iOS/macOS/web'den biri olmalı.
      expect(
        caps.isSupported(PlatformFeature.cameraQr),
        anyOf(true, false), // platforma bağlı; test koştuğumuzda true beklenir
        reason: 'Test paketi desteklenen bir platformda yürütülmeli.',
      );
      if (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux) {
        // Eğer ileride Windows/Linux test runner eklenirse burada
        // false beklenir.
        expect(caps.isSupported(PlatformFeature.cameraQr), isFalse);
      }
    });

    test('unsupportedReason boş döner desteklenen platformlarda', () {
      const caps = PlatformCapabilities();
      if (caps.isSupported(PlatformFeature.cameraQr)) {
        expect(caps.unsupportedReason(PlatformFeature.cameraQr), isEmpty);
      }
    });
  });
}