/// El sıkışma (handshake) sırasında değiş tokuş edilen eş (peer) bilgisi.
///
/// Her iki cihaz da kendi `ConnectionInfo`'sunu karşı tarafa aktarır.
/// Karşı taraf kendi kamera çözünürlüğünü ve FPS'ini öğrenir ve veri
/// aktarım hızını buna göre ayarlar.
library;

import 'camera_quality.dart';

class ConnectionInfo {
  const ConnectionInfo({
    required this.deviceId,
    required this.qualityId,
    required this.width,
    required this.height,
    required this.fps,
    required this.timestamp,
    this.useEncryption = false,
    this.saltB64,
  });

  /// Tek seferlik oturum/cihaz kimliği (UUID).
  final String deviceId;

  /// Kalite profili kimliği (örn. "badCamera", "normalQuality").
  final String qualityId;

  /// Cihazın seçtiği hedef kamera çözünürlüğü.
  final int width;
  final int height;

  /// Cihazın seçtiği hedef FPS.
  final int fps;

  /// Üretildiği zaman (ms epoch). Yeniden denemelerde eşleşmeyi kolaylaştırır.
  final int timestamp;

  /// Eğer `true` ise aktarım AES-256-GCM ile şifrelenir; alıcı
  /// PIN doğrulamalı PBKDF2 anahtar türetir.
  final bool useEncryption;

  /// Salt (16-byte base64). `useEncryption == true` ise zorunlu.
  /// Hem şifreli hem salt'sız aktarımda PIN'in türetilemeyeceği için
  /// salt handshake'te paylaşılır.
  final String? saltB64;

  String get resolution => '$width x $height';

  /// Kare başına QR yenileme periyodu (ms).
  int get frameIntervalMs => (1000 / fps).round();

  /// Verici için, karşı tarafın kalitesinden türetilen veri parçası boyutu.
  int get chunkBytes => CameraQualityPresets.fromId(qualityId).chunkBytes;

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'qualityId': qualityId,
        'width': width,
        'height': height,
        'fps': fps,
        'timestamp': timestamp,
        if (useEncryption) 'useEncryption': true,
        if (saltB64 != null) 'saltB64': saltB64,
      };

  factory ConnectionInfo.fromJson(Map<String, dynamic> json) {
    return ConnectionInfo(
      deviceId: json['deviceId'] as String,
      qualityId: json['qualityId'] as String,
      width: (json['width'] as num).toInt(),
      height: (json['height'] as num).toInt(),
      fps: (json['fps'] as num).toInt(),
      timestamp: (json['timestamp'] as num).toInt(),
      useEncryption: (json['useEncryption'] as bool?) ?? false,
      saltB64: json['saltB64'] as String?,
    );
  }
}
