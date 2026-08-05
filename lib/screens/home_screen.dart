/// Uygulamanın ana ekranı. Kullanıcı burada "Veri Gönder", "Veri Al"
/// ve "Ayarlar" seçeneklerinden birini seçer.
///
/// Desteklenmeyen platformlarda (örn. Windows/Linux için kamera yok)
/// üst tarafta uyarı banner'ı gösterilir.
library;

import 'package:flutter/material.dart';

import '../utils/platform_capabilities.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  void _openSend(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SendScreen()),
    );
  }

  void _openReceive(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ReceiveScreen()),
    );
  }

  void _openSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('FlutterQR'),
        actions: [
          IconButton(
            tooltip: 'Ayarlar',
            icon: const Icon(Icons.settings),
            onPressed: () => _openSettings(context),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!platformCaps.isSupported(PlatformFeature.cameraQr) &&
                  !platformCaps.isSupported(PlatformFeature.liveCamera))
                _UnsupportedPlatformBanner(),
              const SizedBox(height: 12),
              Icon(
                Icons.qr_code_2,
                size: 96,
                color: cs.primary,
              ),
              const SizedBox(height: 12),
              Text(
                'Kamera ile QR Veri Aktarımı',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'İki cihazın kameraları kullanılarak, İnternet ve Bluetooth '
                'gerekmeden veri aktarımı. Her bağlantıda kamera kalitesi '
                'yeniden sorulur.',
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              FilledButton.icon(
                onPressed: () => _openSend(context),
                icon: const Icon(Icons.upload),
                label: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('Veri Gönder', style: TextStyle(fontSize: 16)),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => _openReceive(context),
                icon: const Icon(Icons.download),
                label: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('Veri Al', style: TextStyle(fontSize: 16)),
                ),
              ),
              const Spacer(),
              Text(
                'Verici, alıcının kamera FPS\'i kadar hızda QR yeniler.\n'
                'Platform: ${platformCaps.currentPlatformLabel}',
                style: const TextStyle(fontStyle: FontStyle.italic),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Platform desteğiyle ilgili kullanıcıyı bilgilendiren banner.
///
/// Üç mod:
///   1) liveCamera destekli (örn. Windows) → banner gizli, canlı
///      tarama tam destekleniyor.
///   2) liveCamera yok + imageQr var → bilgilendirme tonu; alıcı
///      QR görüntüsünü dosya olarak seçerek tarama yapabilir.
///   3) liveCamera yok + imageQr yok → hata tonu, destek yok.
class _UnsupportedPlatformBanner extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasLiveCamera = platformCaps.isSupported(PlatformFeature.liveCamera);
    // liveCamera varsa banner hiç gösterilmiyor; bu noktaya sadece
    // liveCamera=false olduğunda varılır.
    if (hasLiveCamera) return const SizedBox.shrink();
    final hasImageQr = platformCaps.isSupported(PlatformFeature.imageQr);
    final bg = hasImageQr ? cs.tertiaryContainer : cs.errorContainer;
    final fg = hasImageQr ? cs.onTertiaryContainer : cs.onErrorContainer;
    final icon = hasImageQr ? Icons.info_outline : Icons.warning_amber;
    final headline = hasImageQr
        ? 'Bu platformda canlı kamera yok — görüntüden QR okuma '
            'kullanılabilir.'
        : 'Kamera bu platformda kullanılamıyor '
            '(${platformCaps.currentPlatformLabel}).';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, color: fg),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  platformCaps.scannerHint(),
                  style: TextStyle(color: fg),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
