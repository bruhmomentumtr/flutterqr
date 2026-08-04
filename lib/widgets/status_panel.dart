/// Aktarım ilerlemesini ve durumunu gösteren panel.
library;

import 'package:flutter/material.dart';

class StatusPanel extends StatelessWidget {
  const StatusPanel({
    super.key,
    required this.title,
    required this.message,
    this.progress,
    this.extra,
  });

  final String title;
  final String message;
  final double? progress;
  final List<Widget>? extra;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(message),
            if (progress != null) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 4),
              Text('${(progress! * 100).toStringAsFixed(0)} %'),
            ],
            if (extra != null) ...[
              const SizedBox(height: 12),
              ...extra!,
            ],
          ],
        ),
      ),
    );
  }
}
