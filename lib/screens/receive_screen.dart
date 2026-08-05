/// Alıcı (receive) ekranı.
///
/// Akış:
///  1. Kalite seçim diyaloğu açılır (her bağlantıda, "en garantili" öntanımlı).
///  2. Alıcının kendi handshake QR'ı gösterilir.
///  3. Kullanıcı "Verici beni taradı" düğmesine basar.
///  4. Alıcı, vericinin ack QR'ını tarar. Eğer verici şifreleme istiyorsa
///     PIN dialog'u açılır.
///  5. Veri kareleri taranır ve birleştirilir (DT/FC).
///  6. Alınan metin ve dosyalar gösterilir; dosyalar Downloads dizinine
///     yazılmıştır.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/camera_quality.dart';
import '../services/camera_service.dart';
import '../services/transfer_engine.dart';
import '../utils/platform_capabilities.dart';
import '../widgets/image_qr_scanner.dart';
import '../widgets/live_camera_scanner.dart';
import '../widgets/quality_picker.dart';
import '../widgets/qr_display.dart';
import '../widgets/status_panel.dart';
import '../settings/app_settings.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  final CameraService _cameraService = CameraService();

  TransferEngine? _engine;
  MobileScannerController? _scannerController;

  bool _hapticEnabled = true;
  bool _autoCopy = true;

  @override
  void initState() {
    super.initState();
    _hapticEnabled = AppSettings.instance.hapticEnabled;
    _autoCopy = AppSettings.instance.autoCopyReceived;
  }

  @override
  void dispose() {
    _engine?.dispose();
    if (_scannerController != null) {
      _cameraService.dispose(_scannerController!);
    }
    super.dispose();
  }

  void _haptic() {
    if (!_hapticEnabled) return;
    HapticFeedback.lightImpact();
  }

  Future<void> _startConnection() async {
    // liveCamera modunda mobile_scanner hiç kullanılmaz; permission'a
    // gerek yok. Direkt geç.
    if (!platformCaps.isSupported(PlatformFeature.liveCamera)) {
      final status = await _cameraService.ensurePermission();
      if (!mounted) return;
      if (status == CameraStatus.unsupported) {
        // Masaüstünde image-based tarama kullanılabilir; bilgilendir.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Canlı kamera yok; QR görüntüsünü dosya olarak seçeceksiniz.\n'
              '${platformCaps.scannerHint()}',
            ),
            duration: const Duration(seconds: 5),
          ),
        );
      }
      if (status != CameraStatus.granted &&
          status != CameraStatus.unsupported) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              status == CameraStatus.permanentlyDenied
                  ? 'Kamera izni kalıcı olarak reddedildi. '
                      'Ayarlardan izin verin.'
                  : 'Kamera izni verilmedi.',
            ),
          ),
        );
        return;
      }
    } else {
      // Windows liveCamera modu — izin yok, kamera başlatılır.
      if (!mounted) return;
    }

    final pick = await showQualityPickerDialog(context);
    if (!mounted) return;
    if (pick == null) return;

    final engine = TransferEngine(
      role: Role.receiver,
      localQuality: pick.quality,
    );

    setState(() {
      _engine = engine;
    });

    engine.addListener(_onEngineChanged);
    engine.startReceiving();
  }

  void _onEngineChanged() {
    if (!mounted) return;
    final engine = _engine;
    if (engine == null) return;

    final phase = engine.phase;
    if (phase == TransferPhase.receivingData && _scannerController == null) {
      if (platformCaps.isSupported(PlatformFeature.cameraQr)) {
        _startScanner();
      }
      // liveCamera modunda LiveCameraScanner kendi state'ini yönetir;
      // _startScanner burada bir şey yapmaz. imageQr modunda ise
      // ImageQrScanner UI'da zaten gösteriliyor.
    }
    if (phase == TransferPhase.done) {
      _stopScanner();
      _maybeCopyReceived();
    }
    // Verici şifreleme istiyor ve henüz PIN girilmedi → PIN dialog.
    final peer = engine.peerInfo;
    if (peer != null &&
        peer.useEncryption &&
        engine.encryptionKey == null &&
        !_pinDialogOpen) {
      _pinDialogOpen = true;
      _askPin().then((_) {
        _pinDialogOpen = false;
        if (mounted) setState(() {});
      });
    }
    setState(() {});
  }

  bool _pinDialogOpen = false;

  void _startScanner() {
    // liveCamera modunda LiveCameraScanner widget'ı kendi controller'ını
    // yönetir; burada sadece mobile_scanner tabanlı tarama başlatılır.
    if (!platformCaps.isSupported(PlatformFeature.cameraQr)) return;
    final controller = _cameraService.buildController(_engine!.localQuality);
    _scannerController = controller;
    controller.start().catchError((Object e) {
      debugPrint('Kamera başlatılamadı: $e');
    });
  }

  void _stopScanner() {
    final c = _scannerController;
    _scannerController = null;
    if (c != null) {
      _cameraService.dispose(c);
    }
  }

  void _onQrDetected(BarcodeCapture capture) {
    final engine = _engine;
    if (engine == null) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null) continue;
      engine.onReceiverDetectedQr(raw);
      _haptic();
    }
  }

  /// Image-based + LiveCamera tarayıcıların ortak decode callback'i.
  /// QR metni geldiğinde engine'e besler ve haptic verir.
  void _onQrDecoded(String raw) {
    _engine?.onReceiverDetectedQr(raw);
    _haptic();
  }

  void _onSenderScannedMe() {
    final engine = _engine;
    if (engine == null) return;
    engine.switchToScanningAck();
    _startScanner();
    _haptic();
  }

  void _maybeCopyReceived() {
    final engine = _engine;
    if (engine == null || !_autoCopy) return;
    final texts = engine.receivedTexts;
    if (texts.isEmpty) return;
    if (texts.length == 1) {
      Clipboard.setData(ClipboardData(text: texts.first));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Metin panoya kopyalandı.')),
      );
    }
  }

  /// Şifre çözme PIN'ini al. Engine salt'ı handshake'ten taşır;
  /// burada sadece PIN girilir, anahtar engine tarafından türetilir.
  Future<void> _askPin() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Şifre çözme PIN\'i'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Verici bu aktarımı şifreledi. Şifreyi çözmek için '
                'vericideki PIN\'i girin.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                obscureText: true,
                keyboardType: TextInputType.number,
                autofocus: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'PIN',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('İptal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Tamam'),
            ),
          ],
        );
      },
    );
    if (ok == true) {
      final pin = controller.text;
      // Engine setEncryptionPin async olarak PBKDF2 çalıştırır.
      final engine = _engine;
      if (engine != null && engine.peerInfo?.saltB64 != null) {
        final salt = base64Decode(engine.peerInfo!.saltB64!);
        await engine.setEncryptionPin(pin, salt);
      }
    }
    controller.dispose();
  }

  void _cancel() {
    _engine?.stopAllTimers();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Veri Al'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: _cancel,
        ),
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: _engine ?? const _NoopListenable(),
          builder: (context, _) {
            final engine = _engine;
            if (engine == null) {
              return _buildWelcome();
            }
            return _buildPhaseView(engine);
          },
        ),
      ),
    );
  }

  Widget _buildWelcome() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.qr_code_scanner,
            size: 96,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            'Veri almak için hazır',
            style: Theme.of(context).textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text(
            'Verici cihazdaki QR kodu tarayacaksınız. '
            'Her bağlantıda en garantili modun seçilip seçilmeyeceği '
            'sorulur.',
            textAlign: TextAlign.center,
          ),
          const Spacer(),
          FilledButton.icon(
            onPressed: _startConnection,
            icon: const Icon(Icons.play_arrow),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('Bağlantıyı Başlat'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPhaseView(TransferEngine engine) {
    final phase = engine.phase;
    final quality = engine.localQuality;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _QualityChip(quality: quality),
          const SizedBox(height: 12),
          Expanded(child: _buildPhaseBody(engine)),
          const SizedBox(height: 12),
          StatusPanel(
            title: _phaseTitle(phase),
            message: engine.statusMessage,
            progress:
                phase == TransferPhase.receivingData ? engine.progress : null,
            extra: _phaseExtra(engine),
          ),
        ],
      ),
    );
  }

  Widget _buildPhaseBody(TransferEngine engine) {
    final phase = engine.phase;
    switch (phase) {
      case TransferPhase.showingHandshake:
        return Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (engine.displayedQrPayload != null)
                  QrDisplay(data: engine.displayedQrPayload!),
                const SizedBox(height: 12),
                Text(
                  '${engine.localQuality.resolution} • '
                  '${engine.localQuality.fps} FPS — bu değerler vericiye '
                  'aktarılacak.',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      case TransferPhase.scanningAck:
        // Öncelik sırası:
        //   1) liveCamera   → Windows'ta camera_windows ile canlı tarama
        //   2) cameraQr     → Mobil/macOS/web'de mobile_scanner
        //   3) imageQr      → Tüm desktop fallback: dosya seçici + ZXing
        if (platformCaps.isSupported(PlatformFeature.liveCamera)) {
          return _buildLiveScanner(
            hint: 'Vericinin QR kodu hedef alana getirin.',
          );
        }
        if (platformCaps.isSupported(PlatformFeature.cameraQr)) {
          return _buildScanner(
            onDetect: _onQrDetected,
            hint: 'Vericinin QR kodu hedef alana getirin.',
          );
        }
        // Masaüstü fallback: image-based.
        return ImageQrScanner(
          onDecoded: _onQrDecoded,
          hintText: 'Vericinin QR\'ını içeren görüntüyü seçin',
        );
      case TransferPhase.receivingData:
        if (platformCaps.isSupported(PlatformFeature.liveCamera)) {
          return _buildLiveScanner(
            hint: 'Veri kareleri taranıyor. Verici sizin FPS\'inize göre '
                'QR yeniliyor.',
            allowMultiple: true,
          );
        }
        if (platformCaps.isSupported(PlatformFeature.cameraQr)) {
          return _buildScanner(
            onDetect: _onQrDetected,
            hint: 'Veri kareleri taranıyor. Verici sizin FPS\'inize göre '
                'QR yeniliyor.',
          );
        }
        // Masaüstü: image-based tarama devam ediyor.
        return ImageQrScanner(
          onDecoded: _onQrDecoded,
          hintText: 'Veri karelerinin görüntülerini seçin',
          allowMultiple: true,
        );
      case TransferPhase.done:
        return _buildResult(engine);
      case TransferPhase.error:
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error, color: Colors.red, size: 96),
              const SizedBox(height: 12),
              Text(
                engine.errorMessage ?? 'Bilinmeyen hata',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Ana ekrana dön'),
              ),
            ],
          ),
        );
      default:
        return const Center(child: Text('Hazırlanıyor...'));
    }
  }

  Widget _buildResult(TransferEngine engine) {
    final texts = engine.receivedTexts;
    final files = engine.receivedFiles;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.green),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${engine.receivedBytes} bayt alındı',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: [
                ...List.generate(texts.length, (i) {
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.text_fields),
                              const SizedBox(width: 8),
                              Text(
                                'Metin ${i + 1}',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const Spacer(),
                              IconButton(
                                icon: const Icon(Icons.copy),
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: texts[i]),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Panoya kopyalandı.'),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Theme.of(context).dividerColor,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: SelectableText(
                              texts[i].isEmpty ? '(boş)' : texts[i],
                              style: const TextStyle(
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                ...List.generate(files.length, (i) {
                  final f = files[i];
                  final exists = File(f.outputPath).existsSync();
                  final size = _humanSize(f.size);
                  return Card(
                    child: ListTile(
                      leading: Icon(
                        exists ? Icons.check_circle : Icons.error,
                        color: exists ? Colors.green : Colors.red,
                      ),
                      title: Text(
                        f.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '$size • ${f.mimeType}'
                        '${exists ? '' : '  • (dosya bulunamadı)'}',
                      ),
                      trailing: const Icon(Icons.download),
                    ),
                  );
                }),
                if (texts.isEmpty && files.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: Text('Aktarım tamamlandı ama içerik boş.'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Ana ekrana dön'),
          ),
        ],
      ),
    );
  }

  String _humanSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Widget _buildScanner({
    required void Function(BarcodeCapture) onDetect,
    required String hint,
  }) {
    final controller = _scannerController;
    if (controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: controller,
            onDetect: onDetect,
            errorBuilder: (context, error, child) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Kamera hatası: ${error.errorCode.name}'),
                ),
              );
            },
          ),
          IgnorePointer(
            child: CustomPaint(painter: _ScannerOverlayPainter()),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Container(
              padding: const EdgeInsets.all(8),
              color: Colors.black54,
              child: Text(
                hint,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Windows canlı kamera için scanner widget. `MobileScanner` yerine
  /// `LiveCameraScanner` (camera_windows + takePicture polling + ZXing)
  /// kullanır. Tarama state'i widget'ın kendisinde; burada sadece
  /// UI sarmalayıcı ve alt metin yer alır.
  Widget _buildLiveScanner({
    required String hint,
    bool allowMultiple = false,
  }) {
    return Column(
      children: [
        Expanded(child: _liveScannerWidget(allowMultiple)),
        Container(
          padding: const EdgeInsets.all(8),
          color: Colors.black87,
          width: double.infinity,
          child: Text(
            hint,
            style: const TextStyle(color: Colors.white),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  /// Her phase değişiminde yeni widget oluştur (state reset için).
  /// Key olarak phase'i kullanmak, allowMultiple değiştiğinde
  /// `LiveCameraScanner` state'inin sıfırlanmasını garantiler.
  Widget _liveScannerWidget(bool allowMultiple) {
    return LiveCameraScanner(
      key: ValueKey('live-${_engine?.phase.name}-$allowMultiple'),
      onDecoded: _onQrDecoded,
      allowMultiple: allowMultiple,
    );
  }

  List<Widget>? _phaseExtra(TransferEngine engine) {
    final phase = engine.phase;
    if (phase == TransferPhase.showingHandshake) {
      return [
        FilledButton.icon(
          onPressed: _onSenderScannedMe,
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Verici beni taradı'),
        ),
      ];
    }
    if (phase == TransferPhase.receivingData) {
      return [
        TextButton.icon(
          onPressed: () => engine.forceFinishIfComplete(),
          icon: const Icon(Icons.check),
          label: const Text('Tüm parçalar alındıysa tamamla'),
        ),
      ];
    }
    return null;
  }

  String _phaseTitle(TransferPhase phase) {
    switch (phase) {
      case TransferPhase.showingHandshake:
        return 'Adım 1/3 — QR gösteriliyor';
      case TransferPhase.scanningAck:
        return 'Adım 2/3 — Verici taranıyor';
      case TransferPhase.receivingData:
        return 'Adım 3/3 — Veri alınıyor';
      case TransferPhase.done:
        return 'Tamamlandı';
      case TransferPhase.error:
        return 'Hata';
      default:
        return '';
    }
  }
}

class _NoopListenable extends Listenable {
  const _NoopListenable();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

class _QualityChip extends StatelessWidget {
  const _QualityChip({required this.quality});
  final CameraQuality quality;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isBad = quality.id == 'badCamera';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isBad ? cs.errorContainer : cs.secondaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isBad ? Icons.shield : Icons.high_quality,
            size: 18,
            color: isBad ? cs.onErrorContainer : cs.onSecondaryContainer,
          ),
          const SizedBox(width: 6),
          Text(
            quality.label,
            style: TextStyle(
              color: isBad ? cs.onErrorContainer : cs.onSecondaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    final boxSize = size.shortestSide * 0.7;
    final left = (size.width - boxSize) / 2;
    final top = (size.height - boxSize) / 2;
    final rect = Rect.fromLTWH(left, top, boxSize, boxSize);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(12)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
