/// Kamera kalite modları.
///
/// Her mod bir dizi teknik parametre ile eşleşir:
///  - çözünürlük: alıcının kamerasının hedef çözünürlüğü
///  - fps: alıcının kamerasının hedef kare hızı (verici bu hızda QR yeniler)
///  - chunkBytes: tek bir QR kod basamağına sığdırılan ham veri (bayt)
///  - qrErrorLevel: QR hata düzeltme seviyesi (L/M/Q/H)
///  - label/description: UI için insan-okur açıklama
///
/// "badCamera" en yavaş ama en garantili moddur; kötü kameralı cihazlar
/// için tasarlanmıştır.
library;

enum QrErrorLevel { low, medium, quartile, high }

extension QrErrorLevelCodec on QrErrorLevel {
  /// qr_flutter beklenen değer: 'L', 'M', 'Q', 'H'
  String get code {
    switch (this) {
      case QrErrorLevel.low:
        return 'L';
      case QrErrorLevel.medium:
        return 'M';
      case QrErrorLevel.quartile:
        return 'Q';
      case QrErrorLevel.high:
        return 'H';
    }
  }

  /// Yaklaşık kapasite oranı (en yüksek bilgi için en düşük).
  double get recoveryRatio {
    switch (this) {
      case QrErrorLevel.low:
        return 0.07;
      case QrErrorLevel.medium:
        return 0.15;
      case QrErrorLevel.quartile:
        return 0.25;
      case QrErrorLevel.high:
        return 0.30;
    }
  }
}

class CameraQuality {
  const CameraQuality({
    required this.id,
    required this.label,
    required this.description,
    required this.width,
    required this.height,
    required this.fps,
    required this.chunkBytes,
    required this.qrErrorLevel,
  });

  /// Benzersiz kimlik (örn. "normal", "badCamera").
  final String id;

  /// UI'da görünecek isim.
  final String label;

  /// UI'da görünecek açıklama (örn. "en yavaş ama en garantili").
  final String description;

  /// Hedef kamera çözünürlüğü.
  final int width;
  final int height;

  /// Hedef kamera FPS'i. Verici bu hızda QR yeniler.
  final int fps;

  /// Bir QR kareye sığdırılacak en fazla ham veri (bayt).
  final int chunkBytes;

  /// QR hata düzeltme seviyesi.
  final QrErrorLevel qrErrorLevel;

  /// Çözünürlük string'i "WIDTHxHEIGHT" formatında.
  String get resolution => '$width x $height';

  /// Kare süresi (milisaniye) - verici için QR yenileme periyodu.
  int get frameIntervalMs => (1000 / fps).round();

  /// Kullanıcının seçtiği kaliteyi kimliğinden çözer.
  /// (Asıl implementasyon [CameraQualityPresets.fromId] üzerindedir.)
  static CameraQuality fromId(String id) => CameraQualityPresets.fromId(id);
}

/// Hazır kalite profilleri. "badCamera" en garantili moddur.
class CameraQualityPresets {
  /// En kötü kameralar için: 320x240, 3 FPS, en yüksek hata düzeltme.
  /// En yavaş ama en garantili veri aktarımı.
  static const CameraQuality badCamera = CameraQuality(
    id: 'badCamera',
    label: 'En garantili (kötü kamera)',
    description: 'Çok düşük çözünürlük, çok yavaş QR yenileme. '
        'Kamerası zayıf cihazlar için en sağlam seçenek.',
    width: 320,
    height: 240,
    fps: 3,
    chunkBytes: 50,
    qrErrorLevel: QrErrorLevel.high,
  );

  /// Düşük kalite: 640x480, 8 FPS, yüksek hata düzeltme.
  static const CameraQuality lowQuality = CameraQuality(
    id: 'lowQuality',
    label: 'Düşük kalite',
    description: 'Orta seviye cihazlar için dengeli seçenek.',
    width: 640,
    height: 480,
    fps: 8,
    chunkBytes: 80,
    qrErrorLevel: QrErrorLevel.quartile,
  );

  /// Normal: 1280x720, 15 FPS, orta hata düzeltme.
  static const CameraQuality normalQuality = CameraQuality(
    id: 'normalQuality',
    label: 'Normal kalite',
    description: 'Çoğu modern cihaz için varsayılan seçenek.',
    width: 1280,
    height: 720,
    fps: 15,
    chunkBytes: 120,
    qrErrorLevel: QrErrorLevel.medium,
  );

  /// Yüksek kalite: 1920x1080, 24 FPS, düşük hata düzeltme.
  /// İyi kameralı cihazlar için.
  static const CameraQuality highQuality = CameraQuality(
    id: 'highQuality',
    label: 'Yüksek kalite',
    description: 'Hızlı veri aktarımı. Sadece iyi kameralı cihazlarda çalışır.',
    width: 1920,
    height: 1080,
    fps: 24,
    chunkBytes: 200,
    qrErrorLevel: QrErrorLevel.low,
  );

  static const List<CameraQuality> values = [
    badCamera,
    lowQuality,
    normalQuality,
    highQuality,
  ];

  /// Kimlikten kalite döndürür (yardımcı).
  static CameraQuality fromId(String id) => values.firstWhere(
        (q) => q.id == id,
        orElse: () => normalQuality,
      );
}
