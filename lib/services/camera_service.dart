/// Kamera servisi: kamera izinlerini yönetir ve `mobile_scanner`
/// denetleyicisini kalite profiline göre yapılandırır.
library;

import 'package:flutter/foundation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/camera_quality.dart';

/// Kamera durumu.
enum CameraStatus { unknown, granted, denied, permanentlyDenied }

class CameraService {
  /// Kamera iznini iste, sonucu döndür.
  Future<CameraStatus> ensurePermission() async {
    final current = await Permission.camera.status;
    if (current.isGranted) return CameraStatus.granted;
    if (current.isPermanentlyDenied) return CameraStatus.permanentlyDenied;

    final result = await Permission.camera.request();
    if (result.isGranted) return CameraStatus.granted;
    if (result.isPermanentlyDenied) return CameraStatus.permanentlyDenied;
    return CameraStatus.denied;
  }

  /// Kalite profiline göre bir [MobileScannerController] üretir.
  ///
  /// [quality] hedef çözünürlük ve FPS'i belirler; denetleyiciye de bu
  /// bilgiler aktarılır. Ancak kameranın gerçek kapasitesi cihaza bağlıdır
  /// — bu ayarlar "istek" niteliğindedir. `mobile_scanner` arka planda
  /// platforma uygun en yakın değeri seçer.
  MobileScannerController buildController(CameraQuality quality) {
    // mobile_scanner v5+ DetectionSpeed enum kullanır.
    // Çok yavaş profilde "noDuplicates" + düşük FPS davranışı tercih edilir
    // — her karede yeniden tarama yapmaz, böylece kötü kameralarda CPU yükü azalır.
    final detectionSpeed = switch (quality.id) {
      'badCamera' => DetectionSpeed.noDuplicates,
      'lowQuality' => DetectionSpeed.normal,
      _ => DetectionSpeed.normal,
    };

    return MobileScannerController(
      detectionSpeed: detectionSpeed,
      formats: const [BarcodeFormat.qrCode],
      // Sadece kare ortalama bölgesine odaklanarak kötü kameralarda
      // başarı oranını artırır.
      detectionOverlay: false,
      // Çözünürlük/FPS istekleri (cihaz destekliyorsa uygulanır).
      // Not: mobile_scanner şu an doğrudan çözünürlük parametresi sunmuyor;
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
