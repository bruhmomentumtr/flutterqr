/// Dosya aktarım boru hattı.
///
/// Bir dosyayı parça parça okuyup şifreler/sıkıştırır ve QR'a gömülecek
/// `FileChunkPacket`'lere böler. Karşı tarafta tersi işlemi uygulanır.
///
/// Bellek modeli:
///   - Dosyanın tamamı RAM'e yüklenmez; [RandomAccessFile.readInto] ile
///     `chunkBytes` boyutlu sabit bir tamponla stream'lenir.
///   - Sıkıştırma (zlib) ve şifreleme (AES-GCM) her chunk için
///     bağımsız çalışır — chunk sayısı = ceil(fileSize / chunkBytes).
///
/// Paket başına veri yükü yaklaşık olarak:
///   ciphertext ~= plaintext + 28 bayt (nonce + tag)
///   + zlib framing (~10 byte header + nadiren +6 byte son)
///   base64 ile QR string boyutu ~= payload * 4/3
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../models/transfer_packet.dart';
import 'crypto_helper.dart';

/// `dart:io` ile gelen pure-Dart ZLib codec'i. Gzip'ten farklı olarak
/// zlib framing kullanır (header/checksum dahil), boyut olarak +10 byte
/// ama her chunk bağımsız inflate edilebilir.
final _zlib = ZLibCodec();

/// Dosyayı [chunkBytes] boyutlu parçalara bölerek okur.
///
/// Her parça: okuma → zlib sıkıştırma → (opsiyonel) AES-GCM şifreleme →
/// `FileChunkPacket` olarak yield edilir.
///
/// [encryptionKey] null ise şifreleme atlanır (plain zlib).
///
/// `packet.total` alanı dosya uzunluğundan hesaplanır; receiver reassemble
/// için bu sayıyı kullanır.
Stream<FileChunkPacket> encodeFileStream({
  required String sessionId,
  required String fileId,
  required String filePath,
  required int chunkBytes,
  Uint8List? encryptionKey,
}) async* {
  if (chunkBytes <= 0) {
    throw ArgumentError('chunkBytes pozitif olmalı.');
  }
  final file = File(filePath);
  if (!await file.exists()) {
    throw FileSystemException('Dosya bulunamadı', filePath);
  }
  final totalBytes = await file.length();
  final totalChunks = (totalBytes + chunkBytes - 1) ~/ chunkBytes;

  final raf = await file.open(mode: FileMode.read);
  try {
    final buffer = Uint8List(chunkBytes);
    var index = 0;
    while (true) {
      final read = await raf.readInto(buffer);
      if (read == 0) break;
      final chunk = read < buffer.length ? buffer.sublist(0, read) : buffer;
      // Sıkıştırma: text için %50-70 küçülme, binary için ~%1 overhead.
      final compressed = Uint8List.fromList(_zlib.encode(chunk));
      // Şifreleme (opsiyonel).
      final payload = encryptionKey != null
          ? await CryptoHelper.encrypt(encryptionKey, compressed)
          : compressed;
      yield FileChunkPacket(
        sessionId: sessionId,
        fileId: fileId,
        index: index,
        total: totalChunks,
        payload: payload,
      );
      index++;
      if (read < buffer.length) break; // son kısa chunk
    }
  } finally {
    await raf.close();
  }
}

/// Alıcı taraf — chunk'ları sırayla kabul eder, çözüp dosyaya yazar.
///
/// Akış:
///   1) Chunk sırasını doğrular (out-of-order paketler `false` döner).
///   2) Şifreyi çöz + zlib inflate.
///   3) [outputPath]'e append eder.
///
/// `expectedTotal` ya metadata'dan ya da ilk FC paketinden alınır.
class FileReceiver {
  FileReceiver({
    required this.outputPath,
    required this.fileId,
    required this.expectedTotal,
    this.encryptionKey,
  });

  final String outputPath;
  final String fileId;
  final int expectedTotal;
  final Uint8List? encryptionKey;

  IOSink? _sink;
  int _nextIndex = 0;
  int _writtenBytes = 0;
  bool _closed = false;

  Future<void> _ensureOpen() async {
    if (_sink != null) return;
    final file = File(outputPath);
    _sink = file.openWrite(mode: FileMode.writeOnlyAppend);
  }

  /// Sonraki chunk'ı yaz. Yanlış sıra / tamamlanmış alıcı durumunda
  /// `false` döner.
  Future<bool> writeChunk(FileChunkPacket packet) async {
    if (_closed) return false;
    if (packet.fileId != fileId) return false;
    if (packet.index != _nextIndex) return false;
    await _ensureOpen();

    Uint8List plaintext;
    try {
      // Şifre çözme (opsiyonel). Alanın null olmadığı ayrı bir local'e
      // kopyalanır ki Dart tip daraltması (type promotion) çalışsın.
      final key = encryptionKey;
      final compressed = key != null
          ? await CryptoHelper.decrypt(key, packet.payload)
          : packet.payload;
      // Decompress.
      plaintext = Uint8List.fromList(_zlib.decode(compressed));
    } catch (_) {
      await abort();
      rethrow;
    }

    _sink!.add(plaintext);
    _writtenBytes += plaintext.length;
    _nextIndex++;
    return true;
  }

  bool get isComplete => _nextIndex >= expectedTotal;

  int get writtenBytes => _writtenBytes;

  /// Bir sonraki beklenen chunk indeksi. Test/diagnostics için açık.
  int get nextIndex => _nextIndex;

  /// Yıkıcı: sink'i flush + close et. Sonra çağrılırsa no-op.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
  }

  /// Hata durumunda kısmi dosyayı sil.
  Future<void> abort() async {
    _closed = true;
    await _sink?.close();
    _sink = null;
    final f = File(outputPath);
    if (await f.exists()) {
      try {
        await f.delete();
      } catch (_) {/* yok say */}
    }
  }
}

/// Tek bir dosya için baştan sona reassemble. Paket stream'ini alır,
/// sırayla [FileReceiver]'a yazar, tamamlandığında flush + close eder.
///
/// Hata durumunda (şifre çözme hatası, eksik paket, vs.) alıcıyı abort
/// eder ve hatayı yeniden fırlatır.
Future<int> reassembleFile({
  required Stream<FileChunkPacket> packets,
  required String outputPath,
  required String fileId,
  required int expectedTotal,
  Uint8List? encryptionKey,
}) async {
  final receiver = FileReceiver(
    outputPath: outputPath,
    fileId: fileId,
    expectedTotal: expectedTotal,
    encryptionKey: encryptionKey,
  );
  try {
    await for (final packet in packets) {
      final ok = await receiver.writeChunk(packet);
      if (!ok) {
        throw StateError(
          'Sıra dışı dosya chunk: beklenen=$receiver._nextIndex, '
          'gelen=$packet.index',
        );
      }
    }
    if (!receiver.isComplete) {
      throw StateError(
        'Dosya tamamlanmadı: $receiver._nextIndex/$expectedTotal',
      );
    }
    await receiver.close();
    return receiver.writtenBytes;
  } catch (e) {
    await receiver.abort();
    rethrow;
  }
}
