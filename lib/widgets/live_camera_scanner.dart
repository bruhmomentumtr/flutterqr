/// Windows masaüstü için canlı kamera tarayıcı.
///
/// `camera_windows` paketi (flutter.dev tarafından yayınlanmış resmi
/// federated implementation) canlı önizleme sağlıyor; ancak
/// `startImageStream` desteği yok — "Streaming of frames is not yet
/// implemented" (bkz. flutter/packages#97542).
///
/// Bu widget bu sınırlamayı şöyle aşıyor:
///   1. `CameraController` ile ilk kamerayı başlatır
///   2. `CameraPreview` ile kullanıcıya canlı önizleme gösterir
///   3. Bir Timer ile periyodik olarak `takePicture()` çağırır
///   4. Snapshot'ı ZXing-C++ (`flutter_zxing`) ile çözer
///   5. QR bulunursa [onDecoded] callback'i çağrılır ve
///      tarama durdurulur (idempotent — tek sonuç).
///
/// Tasarım kısıtı: `takePicture()` her çağrıda diske yazma + decode
/// tetikler; bu yüzden pratik FPS 3-5 civarıdır. Verici taraf da QR'ı
/// ~200ms'de bir yenilediği için bu hız yeterlidir.
library;

import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_zxing/flutter_zxing.dart';

/// Canlı kamera + periyodik snapshot + ZXing decode.
///
/// [onDecoded] ilk başarılı decode'da çağrılır, sonra tarama
/// otomatik durur. [allowMultiple] true ise her başarılı decode'da
/// callback çağrılır, tarama devam eder.
class LiveCameraScanner extends StatefulWidget {
  const LiveCameraScanner({
    super.key,
    required this.onDecoded,
    this.allowMultiple = false,
    this.pollInterval = const Duration(milliseconds: 250),
  });

  final void Function(String value) onDecoded;
  final bool allowMultiple;

  /// Snapshot polling aralığı. Çok küçük olursa kamera+decode yarış
  /// durumuna girer; çok büyük olursa QR kaçırılabilir. 200-300ms
  /// makul bir denge.
  final Duration pollInterval;

  @override
  State<LiveCameraScanner> createState() => _LiveCameraScannerState();
}

class _LiveCameraScannerState extends State<LiveCameraScanner>
    with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  Timer? _pollTimer;

  String? _statusMessage;
  bool _isError = false;
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      _stopPolling();
      c.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _init();
    }
  }

  Future<void> _init() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        _fail('Sistemde kullanılabilir kamera bulunamadı.');
        return;
      }
      // Çözümleme için ilk kamera yeterli; kullanıcı seçim UI'ı
      // ileride eklenebilir.
      final cam = _cameras.first;
      final controller = CameraController(
        cam,
        // medium = 720p. takePicture yoluyla snapshot alacağımız için
        // yüksek çözünürlük gerekmez; küçük resim daha hızlı decode
        // edilir.
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) return;
      setState(() => _controller = controller);
      _startPolling();
    } on CameraException catch (e) {
      _fail('Kamera başlatılamadı: ${e.code} — ${e.description ?? ''}');
    } catch (e) {
      _fail('Beklenmeyen hata: $e');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _isError = true;
    });
    if (kDebugMode) {
      debugPrint('LiveCameraScanner: $message');
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(widget.pollInterval, (_) => _captureOnce());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _captureOnce() async {
    if (_stopped) return;
    final c = _controller;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) {
      return;
    }
    XFile? file;
    try {
      file = await c.takePicture();
    } on CameraException catch (e) {
      _fail('Snapshot alınamadı: ${e.code}');
      return;
    } catch (e) {
      _fail('Snapshot hata: $e');
      return;
    }
    final path = file.path;
    Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('LiveCameraScanner: readAsBytes hata: $e');
      }
      return;
    } finally {
      // Geçici snapshot'ı temizle (diske yazıldı, geri al).
      try {
        await File(path).delete();
      } catch (_) {
        // görmezden gel — tmp klasörü sonunda temizlenecek
      }
    }
    final decoded = _decodeBytes(bytes);
    if (decoded == null) return;
    if (!mounted) return;
    if (!widget.allowMultiple) {
      _stopped = true;
      _stopPolling();
    }
    widget.onDecoded(decoded);
  }

  /// `flutter_zxing` senkron çalışır; QR formatı kısıtlanır.
  String? _decodeBytes(Uint8List bytes) {
    try {
      final result = zx.readBarcode(
        bytes,
        DecodeParams(format: Format.qrCode),
      );
      if (result.isValid && result.text != null && result.text!.isNotEmpty) {
        return result.text;
      }
      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('LiveCameraScanner: decode hata: $e');
      }
      return null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopPolling();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: AspectRatio(
              aspectRatio: controller?.value.aspectRatio ?? 4 / 3,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: controller == null || !controller.value.isInitialized
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : CameraPreview(controller),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Kameraya QR kodunu gösterin. Tarama otomatik yapılır.',
            style: TextStyle(fontStyle: FontStyle.italic),
            textAlign: TextAlign.center,
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _isError
                    ? Theme.of(context).colorScheme.errorContainer
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  color: _isError
                      ? Theme.of(context).colorScheme.onErrorContainer
                      : Theme.of(context).colorScheme.onSurface,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// Uint8List `dart:typed_data`'tan gelir; `dart:io.File.readAsBytes()`
// bu tipi döner.
