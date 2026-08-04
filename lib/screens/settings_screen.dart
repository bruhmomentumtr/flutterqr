/// Basit ayarlar ekranı: tema, titreşim ve alınan veriyi otomatik kopyalama.
library;

import 'package:flutter/material.dart';

import '../settings/app_settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(title: const Text('Ayarlar')),
          body: ListView(
            children: [
              const _SectionHeader('Görünüm'),
              RadioListTile<ThemeMode>(
                title: const Text('Sistem temasını izle'),
                value: ThemeMode.system,
                groupValue: settings.themeMode,
                onChanged: (v) {
                  if (v != null) settings.setThemeMode(v);
                },
              ),
              RadioListTile<ThemeMode>(
                title: const Text('Açık tema'),
                value: ThemeMode.light,
                groupValue: settings.themeMode,
                onChanged: (v) {
                  if (v != null) settings.setThemeMode(v);
                },
              ),
              RadioListTile<ThemeMode>(
                title: const Text('Koyu tema'),
                value: ThemeMode.dark,
                groupValue: settings.themeMode,
                onChanged: (v) {
                  if (v != null) settings.setThemeMode(v);
                },
              ),
              const _SectionHeader('Bildirim'),
              SwitchListTile(
                title: const Text('Titreşimli geri bildirim'),
                subtitle: const Text('QR tarandığında kısa titreşim'),
                value: settings.hapticEnabled,
                onChanged: settings.setHaptic,
              ),
              SwitchListTile(
                title: const Text('Alınan metni otomatik kopyala'),
                subtitle: const Text('Aktarım bitince metni panoya kopyalar'),
                value: settings.autoCopyReceived,
                onChanged: settings.setAutoCopy,
              ),
              const _SectionHeader('Hakkında'),
              const ListTile(
                title: Text('FlutterQR'),
                subtitle: Text(
                  'İki cihaz arasında, kameraya dayalı QR kod ile veri '
                  'aktarımı. Kötü kameralar için "En garantili" modunu '
                  'içerir.',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        text.toUpperCase(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
      ),
    );
  }
}
