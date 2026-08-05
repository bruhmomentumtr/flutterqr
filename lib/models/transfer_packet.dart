/// QR üzerinden aktarılan paketler. JSON yerine kompakt, pipe ile
/// ayrılmış format kullanılır; bu sayede özellikle kötü kameralarda
/// küçük QR versiyonları (V8-V10) yeterli olur ve hata düzeltme payı
/// yüksek tutulabilir.
///
/// Paket formatları (sürüm 1):
///   1|HS|<sid8>|<w>x<h>|<fps>|<qid>[|<enc>|<salt_b64>]
///   1|HA|<sid8>|<w>x<h>|<fps>|<qid>[|<enc>|<salt_b64>]
///   1|DT|<sid8>|<idx>|<total>|<base64>|<crc8>
///   1|EN|<sid8>|<total>
///   1|FM|<sid8>|<fid8>|<name_b64>|<size>|<mime_b64>
///   1|FC|<sid8>|<fid8>|<idx>|<total>|<payload_b64>
///   1|FE|<sid8>|<fid8>
///
///  - sid8: UUID'nin ilk 8 karakteri (benzersizlik için yeterli).
///  - crc8: yükün CRC32 özetinin 8 hex karakteri (32 bit).
///  - enc: 1 ise AES-256-GCM aktiftir, salt_b64 zorunludur.
///  - fid8: Dosya kimliği (UUID ilk 8 karakteri).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'connection_info.dart';

const String kProtocolVersion = '1';

enum PacketType {
  handshake,
  handshakeAck,
  data,
  end,
  fileMeta,
  fileChunk,
  fileEnd,
}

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
      case PacketType.fileMeta:
        return 'FM';
      case PacketType.fileChunk:
        return 'FC';
      case PacketType.fileEnd:
        return 'FE';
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
      case 'FM':
        return PacketType.fileMeta;
      case 'FC':
        return PacketType.fileChunk;
      case 'FE':
        return PacketType.fileEnd;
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
    final base = '1|HS|${_shortId(i.deviceId)}|'
        '${i.width}x${i.height}|${i.fps}|${i.qualityId}';
    if (i.useEncryption) {
      return '$base|1|${i.saltB64 ?? ''}';
    }
    return base;
  }

  factory HandshakePacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length < 6 ||
        parts.length > 8 ||
        parts[0] != '1' ||
        parts[1] != 'HS') {
      throw const FormatException('Geçersiz handshake paketi');
    }
    final res = parts[3].split('x');
    if (res.length != 2) {
      throw const FormatException('Geçersiz çözünürlük');
    }
    final useEncryption = parts.length >= 7 && parts[6] == '1';
    final saltB64 = parts.length >= 8 && parts[7].isNotEmpty ? parts[7] : null;
    return HandshakePacket(
      info: ConnectionInfo(
        deviceId: parts[2],
        qualityId: parts[5],
        width: int.tryParse(res[0]) ?? 0,
        height: int.tryParse(res[1]) ?? 0,
        fps: int.tryParse(parts[4]) ?? 0,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        useEncryption: useEncryption,
        saltB64: saltB64,
      ),
    );
  }
}

class HandshakeAckPacket {
  const HandshakeAckPacket({required this.info});

  final ConnectionInfo info;

  String encode() {
    final i = info;
    final base = '1|HA|${_shortId(i.deviceId)}|'
        '${i.width}x${i.height}|${i.fps}|${i.qualityId}';
    if (i.useEncryption) {
      return '$base|1|${i.saltB64 ?? ''}';
    }
    return base;
  }

  factory HandshakeAckPacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length < 6 ||
        parts.length > 8 ||
        parts[0] != '1' ||
        parts[1] != 'HA') {
      throw const FormatException('Geçersiz handshake ack paketi');
    }
    final res = parts[3].split('x');
    if (res.length != 2) {
      throw const FormatException('Geçersiz çözünürlük');
    }
    final useEncryption = parts.length >= 7 && parts[6] == '1';
    final saltB64 = parts.length >= 8 && parts[7].isNotEmpty ? parts[7] : null;
    return HandshakeAckPacket(
      info: ConnectionInfo(
        deviceId: parts[2],
        qualityId: parts[5],
        width: int.tryParse(res[0]) ?? 0,
        height: int.tryParse(res[1]) ?? 0,
        fps: int.tryParse(parts[4]) ?? 0,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        useEncryption: useEncryption,
        saltB64: saltB64,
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
      case PacketType.fileMeta:
        return FileMetaPacket.decode(raw);
      case PacketType.fileChunk:
        return FileChunkPacket.decode(raw);
      case PacketType.fileEnd:
        return FileEndPacket.decode(raw);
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

/// ============================================================
/// Dosya aktarımı paketleri (LocalSend-vari çoklu-dosya + şifreli).
///
/// Tek bir dosya şu akışla aktarılır:
///   1× FM (metadata) → N× FC (şifreli+sıkıştırılmış chunk'lar) →
///   1× FE (dosya sonu).
///
/// Birden fazla dosya aynı oturumda ardışık FM/FC/FE blokları olarak
/// gönderilebilir; transferin tamamı tek bir `EN` paketiyle biter.
/// ============================================================

class FileMetaPacket {
  const FileMetaPacket({
    required this.sessionId,
    required this.fileId,
    required this.fileName,
    required this.fileSize,
    required this.mimeType,
  });

  final String sessionId;

  /// Dosya kimliği — UUID'nin ilk 8 karakteri.
  final String fileId;

  /// UTF-8 dosya adı (boş olabilir, receiver otomatik isim türetebilir).
  final String fileName;

  /// Orijinal (şifreleme+sıkıştırma öncesi) boyut, byte.
  final int fileSize;

  /// MIME tipi (örn. "image/jpeg", "application/pdf", "text/plain").
  final String mimeType;

  String encode() {
    return '1|FM|${_shortId(sessionId)}|${_shortId(fileId)}|'
        '${base64Encode(utf8.encode(fileName))}|'
        '$fileSize|'
        '${base64Encode(utf8.encode(mimeType))}';
  }

  factory FileMetaPacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length != 7 || parts[0] != '1' || parts[1] != 'FM') {
      throw const FormatException('Geçersiz dosya meta paketi');
    }
    final size = int.tryParse(parts[5]);
    if (size == null) {
      throw const FormatException('Geçersiz dosya boyu');
    }
    return FileMetaPacket(
      sessionId: parts[2],
      fileId: parts[3],
      fileName: utf8.decode(base64Decode(parts[4])),
      fileSize: size,
      mimeType: utf8.decode(base64Decode(parts[6])),
    );
  }
}

class FileChunkPacket {
  const FileChunkPacket({
    required this.sessionId,
    required this.fileId,
    required this.index,
    required this.total,
    required this.payload,
  });

  final String sessionId;
  final String fileId;

  /// Sıfır-tabanlı chunk indeksi (0..total-1).
  final int index;
  final int total;

  /// Şifrelenmiş + sıkıştırılmış binary veri (raw bytes, henüz base64
  /// edilmemiş). Gönderim sırasında base64'e çevrilir.
  ///
  /// Şifreleme açıksa format:
  ///   `nonce(12) || ciphertext || gcm_tag(16)`
  /// Şifreleme kapalıysa zlib sıkıştırılmış plaintext'tir.
  final Uint8List payload;

  String encode() {
    return '1|FC|${_shortId(sessionId)}|${_shortId(fileId)}|'
        '$index|$total|${base64Encode(payload)}';
  }

  factory FileChunkPacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length != 7 || parts[0] != '1' || parts[1] != 'FC') {
      throw const FormatException('Geçersiz dosya chunk paketi');
    }
    final idx = int.tryParse(parts[4]);
    final total = int.tryParse(parts[5]);
    if (idx == null || total == null) {
      throw const FormatException('Geçersiz indeks/toplam');
    }
    return FileChunkPacket(
      sessionId: parts[2],
      fileId: parts[3],
      index: idx,
      total: total,
      payload: base64Decode(parts[6]),
    );
  }
}

class FileEndPacket {
  const FileEndPacket({
    required this.sessionId,
    required this.fileId,
  });

  final String sessionId;
  final String fileId;

  String encode() => '1|FE|${_shortId(sessionId)}|${_shortId(fileId)}';

  factory FileEndPacket.decode(String raw) {
    final parts = raw.split('|');
    if (parts.length != 4 || parts[0] != '1' || parts[1] != 'FE') {
      throw const FormatException('Geçersiz dosya bitiş paketi');
    }
    return FileEndPacket(
      sessionId: parts[2],
      fileId: parts[3],
    );
  }
}
