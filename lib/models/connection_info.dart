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
      };

  factory ConnectionInfo.fromJson(Map<String, dynamic> json) {
    return ConnectionInfo(
      deviceId: json['deviceId'] as String,
      qualityId: json['qualityId'] as String,
      width: (json['width'] as num).toInt(),
      height: (json['height'] as num).toInt(),
      fps: (json['fps'] as num).toInt(),
      timestamp: (json['timestamp'] as num).toInt(),
    );
  }
}
