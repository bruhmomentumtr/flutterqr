/// Uygulamanın ana ekranı. Kullanıcı burada "Veri Gönder", "Veri Al"
/// ve "Ayarlar" seçeneklerinden birini seçer.
library;

import 'package:flutter/material.dart';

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
              const Text(
                'Verici, alıcının kamera FPS\'i kadar hızda QR yeniler.',
                style: TextStyle(fontStyle: FontStyle.italic),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
