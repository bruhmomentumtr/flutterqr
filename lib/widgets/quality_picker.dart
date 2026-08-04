/// Her bağlantı başlangıcında gösterilen "en garantili modu kullan?"
/// seçim diyaloğu. Kullanıcı isterse en garantili (kötü kamera) modunu,
/// isterse listeden bir başka kalite profilini seçebilir.
library;

import 'package:flutter/material.dart';

import '../models/camera_quality.dart';

class QualityPickResult {
  const QualityPickResult(
      {required this.quality, required this.useMostReliable});

  final CameraQuality quality;
  final bool useMostReliable;
}

/// Her bağlantı öncesinde kullanıcıya kalite seçtiren diyalog.
/// `useMostReliable == true` ise sonuç her zaman [CameraQualityPresets.badCamera]
/// döner.
Future<QualityPickResult?> showQualityPickerDialog(BuildContext context) {
  return showDialog<QualityPickResult>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      return const _QualityPickerDialog();
    },
  );
}

class _QualityPickerDialog extends StatefulWidget {
  const _QualityPickerDialog();

  @override
  State<_QualityPickerDialog> createState() => _QualityPickerDialogState();
}

class _QualityPickerDialogState extends State<_QualityPickerDialog> {
  bool _useMostReliable = true;
  late CameraQuality _selected = CameraQualityPresets.badCamera;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Bu bağlantı için kamera modunu seçin'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Her bağlantıda yeniden sorulur. "En garantili" modunu '
              'seçmek, kamerası zayıf cihazlarda bile veri aktarımını '
              'garanti altına alır (en yavaş ama en sağlam).',
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('En garantili modu kullan'),
              subtitle: const Text(
                'Kötü kameralar için: 320x240, 3 FPS, en yüksek QR '
                'hata düzeltme. En yavaş ama en sağlam aktarım.',
              ),
              value: _useMostReliable,
              onChanged: (v) => setState(() => _useMostReliable = v),
            ),
            const Divider(),
            if (!_useMostReliable) ...[
              const Text('Diğer modlar:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              for (final q in CameraQualityPresets.values)
                RadioListTile<CameraQuality>(
                  contentPadding: EdgeInsets.zero,
                  title: Text(q.label),
                  subtitle: Text(
                    '${q.resolution} • ${q.fps} FPS • ${q.chunkBytes} bayt/kare',
                  ),
                  value: q,
                  groupValue: _selected,
                  onChanged: (v) {
                    if (v != null) setState(() => _selected = v);
                  },
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('İptal'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            QualityPickResult(
              quality:
                  _useMostReliable ? CameraQualityPresets.badCamera : _selected,
              useMostReliable: _useMostReliable,
            ),
          ),
          child: const Text('Başla'),
        ),
      ],
    );
  }
}
