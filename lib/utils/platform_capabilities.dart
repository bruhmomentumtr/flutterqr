/// Platform-yetenek tablosu: hangi platformda hangi özellik var?
///
/// Şu an için tek "feature" kamera/QR tarama. Ama ileride Bluetooth,
/// NFC, USB gibi eklenirse buraya genişletilebilir.
///
/// Neden bu gerekli?
/// -----------------
/// `mobile_scanner` paketi Android, iOS, macOS ve web için kamera
/// implementasyonu sağlıyor; **Windows ve Linux için implementasyon
/// yok**. Proje Windows'ta derlenebilir (mobile_scanner plugin'i o
/// platformda sessizce atlanır) ama uygulama çalıştırıldığında
/// `MobileScannerController.start()` çağrısı ya başarısız olur ya da
/// kamera görüntüsü gelmez.
///
/// `permission_handler` da Linux'ta desteği yoktur (Windows'ta webcam
/// capability manifest'te olmadığı için çalışmaz).
///
/// Sonuç: Linux'ta kamera yok, Windows'ta manifest'te capability yok.
/// Bu sınıf, UI'ın desteklenmeyen platformda kullanıcıya doğru mesajı
/// göstermesini sağlar.
library;

import 'package:flutter/foundation.dart';

/// Desteklenen platform-yetenek seti.
enum PlatformFeature {
  /// Canlı kamera ile QR tarama (mobile_scanner gerektirir).
  ///
  /// Mobil/macOS/web'de tam destek; Windows/Linux'ta `mobile_scanner`
  /// mevcut olmadığı için `false` döner. Bu platformlarda [liveCamera]
  /// (yalnızca Windows) veya [imageQr] kullanılabilir.
  cameraQr,

  /// Windows masaüstünde `camera_windows` paketi ile canlı kamera
  /// önizleme. Frame streaming olmadığı için periyodik `takePicture()`
  /// snapshot + ZXing decode ile QR çözülür.
  ///
  /// Şu an yalnızca Windows'ta `true`. Linux için resmi federated
  /// camera implementation'ı yok; orada [imageQr] devreye girer.
  liveCamera,

  /// Image/bytes tabanlı QR çözümleme (flutter_zxing gerektirir).
  ///
  /// Tüm masaüstü platformlar dahil Beta destek mevcut. Kullanıcı
  /// bir QR görüntüsünü dosya olarak seçer, ZXing-C++ ile çözülür.
  imageQr,
}

/// Tek bir özelliğin mevcut platformda kullanılabilirliğini sorgula.
class PlatformCapabilities {
  const PlatformCapabilities();

  /// [feature] mevcut platformda çalışıyor mu?
  bool isSupported(PlatformFeature feature) {
    switch (feature) {
      case PlatformFeature.cameraQr:
        return _cameraQrSupported;
      case PlatformFeature.liveCamera:
        return _liveCameraSupported;
      case PlatformFeature.imageQr:
        return _imageQrSupported;
    }
  }

  bool get _cameraQrSupported {
    if (kIsWeb) return true;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return true;
      case TargetPlatform.windows:
      case TargetPlatform.linux:
      case TargetPlatform.fuchsia:
        return false;
    }
  }

  /// Image-based tarama `flutter_zxing` paketi sayesinde tüm
  /// masaüstü platformlarda (Windows/Linux dahil) çalışır. Paket
  /// pubspec.yaml'da listelenir; eğer resolve edilmemişse bu metot
  /// yanlış değer dönderebilir — bu durumda UI fallback gösterir.
  bool get _imageQrSupported {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        return true;
      case TargetPlatform.fuchsia:
        return false;
    }
  }

  /// `camera_windows` paketi flutter.dev tarafından yayınlanmış
  /// federated implementation. Yalnızca Windows'ta aktive olur;
  /// diğer platformlarda compile-time'da hata vermemesi için
  /// runtime'da false dönüyoruz.
  bool get _liveCameraSupported {
    if (kIsWeb) return false;
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
        return true;
      default:
        return false;
    }
  }

  /// Kullanıcıya gösterilecek, bu özelliğin neden çalışmadığını
  /// açıklayan kısa mesaj.
  String unsupportedReason(PlatformFeature feature) {
    if (isSupported(feature)) return '';
    switch (feature) {
      case PlatformFeature.cameraQr:
        if (kIsWeb) return 'Web önizlemesinde kamera kullanılamıyor.';
        switch (defaultTargetPlatform) {
          case TargetPlatform.windows:
            return 'mobile_scanner Windows için desteklenmiyor. '
                'camera_windows canlı kamera sağlar.';
          case TargetPlatform.linux:
            return 'Linux için canlı kamera paketi mevcut değil. '
                'QR görüntüsünü dosya olarak seçebilirsiniz.';
          case TargetPlatform.fuchsia:
            return 'Fuchsia için kamera altyapısı henüz eklenmedi.';
          default:
            return 'Bu platformda kamera desteklenmiyor.';
        }
      case PlatformFeature.liveCamera:
        if (kIsWeb) return 'Web önizlemesinde kamera kullanılamıyor.';
        switch (defaultTargetPlatform) {
          case TargetPlatform.linux:
            return 'Linux için canlı kamera paketi yok. '
                'QR görüntüsünü dosya olarak seçin.';
          default:
            return 'Canlı kamera bu platformda yok. '
                'QR görüntüsünü dosya olarak seçin.';
        }
      case PlatformFeature.imageQr:
        return 'Image-based QR çözümleme mevcut değil.';
    }
  }

  /// Verilen özellik için "kullanıcı nasıl aktarım yapabilir" kısa
  /// talimatı. UI footer'ında kullanılır. Öncelik sırası:
  /// liveCamera > cameraQr > imageQr.
  String scannerHint() {
    if (_liveCameraSupported) {
      return 'Canlı kamera (camera_windows) ile QR tarama.';
    }
    if (_cameraQrSupported) {
      return 'Canlı kamera ile QR tarama.';
    }
    if (_imageQrSupported) {
      return 'QR görüntüsünü dosya olarak seçin (image-based).';
    }
    return 'Bu platformda tarama desteklenmiyor.';
  }

  /// Aktif platformun kısa etiketi (UI için).
  String get currentPlatformLabel {
    if (kIsWeb) return 'Web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.iOS:
        return 'iOS';
      case TargetPlatform.macOS:
        return 'macOS';
      case TargetPlatform.windows:
        return 'Windows';
      case TargetPlatform.linux:
        return 'Linux';
      case TargetPlatform.fuchsia:
        return 'Fuchsia';
    }
  }
}

/// Singleton — UI tarafı doğrudan kullanır.
const platformCaps = PlatformCapabilities();
