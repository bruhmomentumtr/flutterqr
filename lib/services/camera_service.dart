/// Kamera servisi: kamera izinlerini yönetir ve `mobile_scanner`
/// denetleyicisini kalite profiline göre yapılandırır.
///
/// Platform desteği
/// ----------------
/// `mobile_scanner` paketi yalnızca Android, iOS, macOS ve web için
/// kamera implementasyonu sağlar. Windows / Linux'ta
/// `MobileScannerController` çağrıları ya exception atar ya da
/// hiç görüntü üretmez. Bu sınıf, platform desteği olmadığında
/// `CameraStatus.unsupported` döner; UI tarafı bunu kullanıcıya
/// bildirir.
library;

import 'package:flutter/foundation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/camera_quality.dart';
import '../utils/platform_capabilities.dart';

/// Kamera durumu.
enum CameraStatus {
  unknown,
  granted,
  denied,
  permanentlyDenied,

  /// Platform bu özelliği desteklemiyor (örn. Linux/Windows).
  unsupported,
}

class CameraService {
  /// Kamera iznini iste, sonucu döndür.
  ///
  /// Desteklenmeyen platformlarda (Linux/Windows) hata fırlatmaz;
  /// `CameraStatus.unsupported` döner.
  Future<CameraStatus> ensurePermission() async {
    if (!platformCaps.isSupported(PlatformFeature.cameraQr)) {
      return CameraStatus.unsupported;
    }
    final current = await Permission.camera.status;
    if (current.isGranted) return CameraStatus.granted;
    if (current.isPermanentlyDenied) return CameraStatus.permanentlyDenied;

    final result = await Permission.camera.request();
    if (result.isGranted) return CameraStatus.granted;
    if (result.isPermanentlyDenied) return CameraStatus.permanentlyDenied;
    return CameraStatus.denied;
  }

  /// Windows canlı kamera modu (`camera_windows`) için izin kontrolü.
  /// `camera_windows` kendi içinde Media Foundation üzerinden cihaz
  /// erişimi ister; burada platform desteği varsa granted döndürürüz,
  /// asıl izin diyaloğu `availableCameras()` çağrısında sistem
  /// tarafından tetiklenir.
  ///
  /// Desteklenmeyen platformlarda `CameraStatus.unsupported` döner.
  /// Hata durumları (kullanıcı reddi, cihaz yok) widget içinde
  /// `CameraException` ile yakalanır.
  Future<CameraStatus> ensureLiveCamera() async {
    if (!platformCaps.isSupported(PlatformFeature.liveCamera)) {
      return CameraStatus.unsupported;
    }
    return CameraStatus.granted;
  }

  /// Kalite profiline göre bir [MobileScannerController] üretir.
  ///
  /// Desteklenmeyen platformda [UnsupportedError] fırlatır; UI bu
  /// hatayı yakalayarak kullanıcıya mesaj göstermelidir.
  MobileScannerController buildController(CameraQuality quality) {
    if (!platformCaps.isSupported(PlatformFeature.cameraQr)) {
      throw UnsupportedError(
        platformCaps.unsupportedReason(PlatformFeature.cameraQr),
      );
    }
    final detectionSpeed = switch (quality.id) {
      'badCamera' => DetectionSpeed.noDuplicates,
      'lowQuality' => DetectionSpeed.normal,
      _ => DetectionSpeed.normal,
    };

    return MobileScannerController(
      detectionSpeed: detectionSpeed,
      formats: const [BarcodeFormat.qrCode],
      // Çözünürlük/FPS istekleri (cihaz destekliyorsa uygulanır).
      // Not: mobile_scanner 5.x doğrudan çözünürlük parametresi sunmuyor;
      // aşağıdaki yorum satırları referans olarak bırakıldı.
      // resolution: Resolution(quality.width, quality.height),
      // fps: quality.fps,
    );
  }

  /// Tek seferlik tarama için yardımcı. UI tarafında durdurulabilir.
  Future<void> dispose(MobileScannerController controller) async {
    try {
      await controller.stop();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('CameraService.dispose hata: $e');
      }
    }
    try {
      await controller.dispose();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('CameraService.dispose(2) hata: $e');
      }
    }
  }
}
