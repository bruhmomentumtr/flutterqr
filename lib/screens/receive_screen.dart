/// Alıcı (receive) ekranı.
///
/// Akış:
///  1. Kalite seçim diyaloğu açılır (her bağlantıda, "en garantili" öntanımlı).
///  2. Alıcının kendi handshake QR'ı gösterilir.
///  3. Kullanıcı "Verici beni taradı" düğmesine basar.
///  4. Alıcı, vericinin ack QR'ını tarar.
///  5. Veri kareleri taranır ve birleştirilir.
///  6. Alınan metin gösterilir (ve isteğe bağlı olarak panoya kopyalanır).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/camera_quality.dart';
import '../services/camera_service.dart';
import '../services/transfer_engine.dart';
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
    final status = await _cameraService.ensurePermission();
    if (!mounted) return;
    if (status != CameraStatus.granted) {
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
      _startScanner();
    }
    if (phase == TransferPhase.done) {
      _stopScanner();
      _maybeCopyReceived();
    }
    setState(() {});
  }

  void _startScanner() {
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

  void _onSenderScannedMe() {
    final engine = _engine;
    if (engine == null) return;
    engine.switchToScanningAck();
    _startScanner();
    _haptic();
  }

  void _maybeCopyReceived() {
    final data = _engine?.assembledData;
    if (data == null || !_autoCopy) return;
    final text = utf8.decode(data, allowMalformed: true);
    Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Metin panoya kopyalandı.')),
    );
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
        return _buildScanner(
          onDetect: _onQrDetected,
          hint: 'Vericinin QR kodu hedef alana getirin.',
        );
      case TransferPhase.receivingData:
        return _buildScanner(
          onDetect: _onQrDetected,
          hint: 'Veri kareleri taranıyor. Verici sizin FPS\'inize göre '
              'QR yeniliyor.',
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
    final data = engine.assembledData;
    String text = '';
    if (data != null) {
      text = utf8.decode(data, allowMalformed: true);
    }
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
              IconButton(
                tooltip: 'Panoya kopyala',
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Panoya kopyalandı.')),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).dividerColor),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  text.isEmpty ? '(boş)' : text,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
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
