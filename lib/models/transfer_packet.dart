/// QR üzerinden aktarılan paketler. JSON yerine kompakt, pipe ile
/// ayrılmış format kullanılır; bu sayede özellikle kötü kameralarda
/// küçük QR versiyonları (V8-V10) yeterli olur ve hata düzeltme payı
/// yüksek tutulabilir.
///
/// Paket formatları (sürüm 1):
///   1|HS|<sid8>|<w>x<h>|<fps>|<qid>
///   1|HA|<sid8>|<w>x<h>|<fps>|<qid>
///   1|DT|<sid8>|<idx>|<total>|<base64>|<crc8>
///   1|EN|<sid8>|<total>
///
///  - sid8: UUID'nin ilk 8 karakteri (benzersizlik için yeterli).
///  - crc8: yükün CRC32 özetinin 8 hex karakteri (32 bit).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'connection_info.dart';

const String kProtocolVersion = '1';

enum PacketType { handshake, handshakeAck, data, end }

extension PacketTypeCodec on PacketType {
  String get code {
    switch (this) {
      case PacketType.handshake:
        return 'HS';
      case PacketType.handshakeAck:
        return 'HA';
      case PacketType.data:
        return 'DT';
      case PacketType.end:
        return 'EN';
    }
  }

  static PacketType? fromCode(String code) {
    switch (code) {
      case 'HS':
        return PacketType.handshake;
      case 'HA':
        return PacketType.handshakeAck;
      case 'DT':
        return PacketType.data;
      case 'EN':
        return PacketType.end;
      default:
        return null;
    }
  }
}

String _shortId(String uuid) {
  return uuid.length >= 8 ? uuid.substring(0, 8) : uuid;
}

String _crc32Hex(Uint8List data) {
  // Standart CRC32 (IEEE 802.3 polinomu, başlangıç 0xFFFFFFFF, son XOR).
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      if ((crc & 1) != 0) {
        crc = (crc >> 1) ^ 0xEDB88320;
      } else {
        crc = crc >> 1;
      }
    }
  }
  crc = (~crc) & 0xFFFFFFFF;
  return crc.toRadixString(16).padLeft(8, '0');
}

bool _crc32Verify(Uint8List data, String hex) {
  if (hex.length != 8) return false;
  final expected = int.tryParse(hex, radix: 16);
  if (expected == null) return false;
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      if ((crc & 1) != 0) {
        crc = (crc >> 1) ^ 0xEDB88320;
      } else {
        crc = crc >> 1;
      }
    }
  }
  return ((~crc) & 0xFFFFFFFF) == expected;
}

class HandshakePacket {
  const HandshakePacket({required this.info});

  final ConnectionInfo info;

  String encode() {
    final i = info;
    return '1|HS|${_shortId(i.deviceId)}|'
        '${i.width}x${i.height}|${i.fps}|${i.qualityId}';
  }

  factory HandshakePacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length != 6 || parts[0] != '1' || parts[1] != 'HS') {
      throw const FormatException('Geçersiz handshake paketi');
    }
    final res = parts[3].split('x');
    if (res.length != 2) {
      throw const FormatException('Geçersiz çözünürlük');
    }
    return HandshakePacket(
      info: ConnectionInfo(
        deviceId: parts[2],
        qualityId: parts[5],
        width: int.tryParse(res[0]) ?? 0,
        height: int.tryParse(res[1]) ?? 0,
        fps: int.tryParse(parts[4]) ?? 0,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}

class HandshakeAckPacket {
  const HandshakeAckPacket({required this.info});

  final ConnectionInfo info;

  String encode() {
    final i = info;
    return '1|HA|${_shortId(i.deviceId)}|'
        '${i.width}x${i.height}|${i.fps}|${i.qualityId}';
  }

  factory HandshakeAckPacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length != 6 || parts[0] != '1' || parts[1] != 'HA') {
      throw const FormatException('Geçersiz handshake ack paketi');
    }
    final res = parts[3].split('x');
    if (res.length != 2) {
      throw const FormatException('Geçersiz çözünürlük');
    }
    return HandshakeAckPacket(
      info: ConnectionInfo(
        deviceId: parts[2],
        qualityId: parts[5],
        width: int.tryParse(res[0]) ?? 0,
        height: int.tryParse(res[1]) ?? 0,
        fps: int.tryParse(parts[4]) ?? 0,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}

class DataChunkPacket {
  const DataChunkPacket({
    required this.sessionId,
    required this.index,
    required this.total,
    required this.payload,
    required this.checksum,
  });

  final String sessionId;
  final int index;
  final int total;

  /// Ham veri (bayt olarak).
  final Uint8List payload;

  /// CRC32 hex (8 karakter).
  final String checksum;

  String encode() {
    final b64 = base64Encode(payload);
    return '1|DT|${_shortId(sessionId)}|$index|$total|$b64|$checksum';
  }

  factory DataChunkPacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length != 7 || parts[0] != '1' || parts[1] != 'DT') {
      throw const FormatException('Geçersiz veri paketi');
    }
    final idx = int.tryParse(parts[3]);
    final total = int.tryParse(parts[4]);
    if (idx == null || total == null) {
      throw const FormatException('Geçersiz indeks/toplam');
    }
    final bytes = base64Decode(parts[5]);
    if (!_crc32Verify(bytes, parts[6])) {
      throw const FormatException('CRC32 uyuşmuyor');
    }
    return DataChunkPacket(
      sessionId: parts[2],
      index: idx,
      total: total,
      payload: bytes,
      checksum: parts[6],
    );
  }
}

class EndPacket {
  const EndPacket({required this.sessionId, required this.total});

  final String sessionId;
  final int total;

  String encode() => '1|EN|${_shortId(sessionId)}|$total';

  factory EndPacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length != 4 || parts[0] != '1' || parts[1] != 'EN') {
      throw const FormatException('Geçersiz bitiş paketi');
    }
    final total = int.tryParse(parts[3]);
    if (total == null) {
      throw const FormatException('Geçersiz toplam');
    }
    return EndPacket(sessionId: parts[2], total: total);
  }
}

/// Ham QR metnini ayrıştırıp uygun pakete dönüştürür.
/// Geçersizse `null` döner.
Object? decodeRawPacket(String raw) {
  try {
    final parts = raw.split('|');
    if (parts.length < 3) return null;
    if (parts[0] != kProtocolVersion) return null;
    final type = PacketTypeCodec.fromCode(parts[1]);
    if (type == null) return null;
    switch (type) {
      case PacketType.handshake:
        return HandshakePacket.decode(raw);
      case PacketType.handshakeAck:
        return HandshakeAckPacket.decode(raw);
      case PacketType.data:
        return DataChunkPacket.decode(raw);
      case PacketType.end:
        return EndPacket.decode(raw);
    }
  } catch (_) {
    return null;
  }
}

/// Yardımcı: baytları CRC32 doğrulamalı veri paketine çevirir.
DataChunkPacket buildDataPacket({
  required String sessionId,
  required int index,
  required int total,
  required Uint8List bytes,
}) {
  return DataChunkPacket(
    sessionId: sessionId,
    index: index,
    total: total,
    payload: bytes,
    checksum: _crc32Hex(bytes),
  );
}
