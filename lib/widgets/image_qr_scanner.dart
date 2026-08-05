/// Masaüstü platformlar (Windows/Linux) için image-based QR tarayıcı.
///
/// `mobile_scanner` paketi bu platformlarda kamera implementasyonu
/// sağlamıyor. Bunun yerine kullanıcı QR içeren bir görüntü dosyasını
/// seçer (PNG/JPG/BMP) ve ZXing-C++ tabanlı `flutter_zxing` paketi
/// görüntüden QR metnini çözer.
///
/// Akış:
///   1) Kullanıcı "QR görüntüsünü seç" düğmesine tıklar.
///   2) Sistem dosya seçici açılır (file_picker).
///   3) Seçilen dosya diskten okunur → Uint8List.
///   4) flutter_zxing ile QR çözülür → String.
///   5) Sonuç [onDecoded] callback'i ile UI'a bildirilir.
///
/// Mobil/macOS için bu widget kullanılmaz; orada [MobileScanner]
/// doğrudan kamera görüntüsünü işler.
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart' as fp;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_zxing/flutter_zxing.dart';

/// Image-based QR tarayıcı widget'ı.
///
/// Kullanıcı bir görüntü dosyası seçer; içindeki QR çözülür ve
/// [onDecoded] tetiklenir. Birden fazla QR içeren görüntülerde ilk
/// geçerli QR döndürülür.
class ImageQrScanner extends StatefulWidget {
  const ImageQrScanner({
    super.key,
    required this.onDecoded,
    this.hintText = 'QR içeren bir görüntü dosyası seçin',
    this.allowMultiple = false,
  });

  /// QR çözüldüğünde çağrılacak callback. Parametre: çözülen QR metni.
  final ValueChanged<String> onDecoded;

  /// UI'da kullanıcıya gösterilecek açıklayıcı metin.
  final String hintText;

  /// Birden fazla dosya seçimine izin ver. Her dosya ayrı bir
  /// [onDecoded] çağrısı tetikler.
  final bool allowMultiple;

  @override
  State<ImageQrScanner> createState() => _ImageQrScannerState();
}

class _ImageQrScannerState extends State<ImageQrScanner> {
  bool _busy = false;
  String? _statusMessage;
  bool _isError = false;

  Future<void> _pickAndDecode() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      final result = await fp.FilePicker.platform.pickFiles(
        allowMultiple: widget.allowMultiple,
        type: fp.FileType.image,
        withData: true,
      );
      if (result == null) {
        // Kullanıcı iptal etti.
        if (mounted) setState(() => _busy = false);
        return;
      }
      for (final pf in result.files) {
        final bytes = await _resolveBytes(pf);
        if (bytes == null) continue;
        final decoded = _decodeBytes(bytes);
        if (decoded == null) {
          if (mounted) {
            setState(() {
              _statusMessage = 'Görüntüde QR kodu bulunamadı: '
                  '${pf.name}';
              _isError = true;
            });
          }
          continue;
        }
        widget.onDecoded(decoded);
        // Tek dosya modunda işlem tamam; birden fazlaysa döngü devam.
        if (!widget.allowMultiple) break;
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMessage = 'Hata: $e';
          _isError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// PlatformFile'dan bytes çıkar. Öncelik sırası: in-memory `bytes`,
  /// sonra `path` üzerinden okuma.
  Future<Uint8List?> _resolveBytes(fp.PlatformFile pf) async {
    if (pf.bytes != null) return pf.bytes;
    final path = pf.path;
    if (path == null) return null;
    final f = File(path);
    if (!await f.exists()) return null;
    return await f.readAsBytes();
  }

  /// flutter_zxing ile verilen byte dizisinden QR çöz.
  /// `readBarcode` senkron çalışır; DecodeParams ile QR formatı kısıtlanır.
  ///
  /// Not: Dosya seçici PNG/JPG döner; PNG genelde RGBA, JPG RGB.
  /// `ImageFormat.lum` zxing'in PNG/JPG/BMP için güvenli default'u.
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
        debugPrint('ImageQrScanner: decode hata: $e');
      }
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.image_search,
            size: 96,
            color: cs.primary,
          ),
          const SizedBox(height: 16),
          Text(
            widget.hintText,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text(
            'Telefonun ekranındaki QR\'ın ekran görüntüsünü alıp '
            'aşağıdaki düğmeyle seçin. ZXing-C++ ile görüntüden '
            'QR çözülür.',
            style: TextStyle(fontStyle: FontStyle.italic),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _busy ? null : _pickAndDecode,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.folder_open),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _busy ? 'Çözümleniyor...' : 'QR Görüntüsünü Seç',
              ),
            ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color:
                    _isError ? cs.errorContainer : cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  color: _isError ? cs.onErrorContainer : cs.onSurface,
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
