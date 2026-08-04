/// Verici (gönderici) ekranı.
///
/// Akış:
///  1. Kullanıcı gönderilecek metni girer.
///  2. "Başla" düğmesine basınca kalite seçim diyaloğu açılır (her bağlantıda).
///  3. Alıcının handshake QR'ı taranır.
///  4. Vericinin ack QR'ı gösterilir.
///  5. Kullanıcı "Veriyi gönder" düğmesine basar.
///  6. Veri, alıcının FPS hızında QR kareleri halinde yayınlanır.
library;

import 'dart:convert';
import 'dart:typed_data';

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

class SendScreen extends StatefulWidget {
  const SendScreen({super.key});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final TextEditingController _textController = TextEditingController();
  final CameraService _cameraService = CameraService();
  final FocusNode _focusNode = FocusNode();

  TransferEngine? _engine;
  MobileScannerController? _scannerController;

  bool _hapticEnabled = true;

  @override
  void initState() {
    super.initState();
    _hapticEnabled = AppSettings.instance.hapticEnabled;
  }

  @override
  void dispose() {
    _textController.dispose();
    _focusNode.dispose();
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
    if (status != CameraStatus.granted) {
      if (!mounted) return;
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
    if (pick == null) return; // İptal

    final engine = TransferEngine(
      role: Role.sender,
      localQuality: pick.quality,
    );
    final data = Uint8List.fromList(utf8.encode(_textController.text));
    if (data.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gönderilecek metin boş olamaz.')),
      );
      return;
    }

    setState(() {
      _engine = engine;
    });

    engine.addListener(_onEngineChanged);
    engine.startSending(data);
    _beginScanningHandshake();
  }

  void _onEngineChanged() {
    if (!mounted) return;
    final engine = _engine;
    if (engine == null) return;

    // Phase değişikliklerini ele al.
    if (engine.phase == TransferPhase.sendingData) {
      _stopScanner();
    }
    setState(() {});
  }

  void _beginScanningHandshake() {
    final controller = _cameraService.buildController(
      _engine!.localQuality,
    );
    _scannerController = controller;
    controller.start().catchError((Object e) {
      debugPrint('Kamera başlatılamadı: $e');
    });
    setState(() {});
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
      engine.onSenderDetectedQr(raw);
      _haptic();
    }
  }

  void _startSendingData() {
    final engine = _engine;
    if (engine == null) return;
    _stopScanner();
    engine.beginSendingData();
    _haptic();
  }

  void _cancel() {
    _engine?.stopAllTimers();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Veri Gönder'),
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
              return _buildInput();
            }
            return _buildPhaseView(engine);
          },
        ),
      ),
    );
  }

  Widget _buildInput() {
    final text = _textController.text;
    final chunkSize = CameraQualityPresets.badCamera.chunkBytes;
    final estimatedChunks =
        text.isEmpty ? 0 : (utf8.encode(text).length / chunkSize).ceil();
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Gönderilecek metin',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _textController,
            focusNode: _focusNode,
            minLines: 6,
            maxLines: 12,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Metni buraya yazın...',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${utf8.encode(text).length} bayt • '
            '$estimatedChunks kare (en garantili moda göre, '
            'kare başına $chunkSize bayt)',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Spacer(),
          FilledButton.icon(
            onPressed: text.trim().isEmpty ? null : _startConnection,
            icon: const Icon(Icons.qr_code_scanner),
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
                phase == TransferPhase.sendingData ? engine.progress : null,
            extra: _phaseExtra(engine),
          ),
        ],
      ),
    );
  }

  Widget _buildPhaseBody(TransferEngine engine) {
    final phase = engine.phase;
    switch (phase) {
      case TransferPhase.scanningHandshake:
        return _buildScanner(
          onDetect: _onQrDetected,
          hint: 'Alıcı cihazdaki QR kodu hedef alana getirin.',
        );
      case TransferPhase.showingAck:
        return Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (engine.displayedQrPayload != null)
                  QrDisplay(data: engine.displayedQrPayload!),
                const SizedBox(height: 12),
                const Text(
                  'Alıcı yukarıdaki QR\'ı taradığında "Veriyi gönder" '
                  'düğmesine basın.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      case TransferPhase.sendingData:
        return Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (engine.displayedQrPayload != null)
                  QrDisplay(data: engine.displayedQrPayload!),
                const SizedBox(height: 12),
                if (engine.peerInfo != null)
                  Text(
                    'Alıcı hızı: ${engine.peerInfo!.fps} FPS — '
                    'kare süresi: ${engine.peerInfo!.frameIntervalMs} ms',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        );
      case TransferPhase.done:
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 96),
              const SizedBox(height: 12),
              Text(
                'Aktarım tamamlandı.\n'
                '${engine.totalBytes} bayt gönderildi.',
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
            errorBuilder: (context, error) {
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
    if (phase == TransferPhase.showingAck) {
      return [
        FilledButton.icon(
          onPressed: _startSendingData,
          icon: const Icon(Icons.send),
          label: const Text('Veriyi gönder'),
        ),
      ];
    }
    return null;
  }

  String _phaseTitle(TransferPhase phase) {
    switch (phase) {
      case TransferPhase.scanningHandshake:
        return 'Adım 1/3 — Alıcı taranıyor';
      case TransferPhase.showingAck:
        return 'Adım 2/3 — Alıcıya kendi QR\'ınız gösteriliyor';
      case TransferPhase.sendingData:
        return 'Adım 3/3 — Veri aktarılıyor';
      case TransferPhase.done:
        return 'Tamamlandı';
      case TransferPhase.error:
        return 'Hata';
      default:
        return '';
    }
  }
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

class _NoopListenable extends Listenable {
  const _NoopListenable();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}
