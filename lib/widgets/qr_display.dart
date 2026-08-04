/// Büyük, ortalanmış QR kodu görüntüleme widget'ı.
library;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

class QrDisplay extends StatelessWidget {
  const QrDisplay({
    super.key,
    required this.data,
    this.size = 280,
    this.eyeStyle = const QrEyeStyle(
      eyeShape: QrEyeShape.square,
      color: Colors.black,
    ),
    this.dataModuleStyle = const QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.square,
      color: Colors.black,
    ),
    this.backgroundColor = Colors.white,
  });

  final String data;
  final double size;
  final QrEyeStyle eyeStyle;
  final QrDataModuleStyle dataModuleStyle;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: QrImageView(
        data: data,
        version: QrVersions.auto,
        size: size,
        eyeStyle: eyeStyle,
        dataModuleStyle: dataModuleStyle,
        backgroundColor: backgroundColor,
        gapless: false,
      ),
    );
  }
}
