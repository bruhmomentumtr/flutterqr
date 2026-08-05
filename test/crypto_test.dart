/// Şifreleme ve sıkıştırma round-trip testleri.
///
/// CryptoHelper + file_transfer_pipeline düzeyinde, dış bağımlılık
/// olmadan çalışan unit testler.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterqr/models/transfer_packet.dart';
import 'package:flutterqr/services/crypto_helper.dart';
import 'package:flutterqr/services/file_transfer_pipeline.dart';

void main() {
  group('CryptoHelper', () {
    test('PIN + salt → 32-byte key türetir', () async {
      final salt = CryptoHelper.generateSalt();
      final key = await CryptoHelper.deriveKey('test1234', salt);
      expect(key.length, 32);
      expect(key, isA<Uint8List>());
    });

    test('Aynı PIN + salt → aynı key', () async {
      final salt = CryptoHelper.generateSalt();
      final k1 = await CryptoHelper.deriveKey('parola', salt);
      final k2 = await CryptoHelper.deriveKey('parola', salt);
      expect(k1, equals(k2));
    });

    test('Farklı PIN aynı salt → farklı key', () async {
      final salt = CryptoHelper.generateSalt();
      final k1 = await CryptoHelper.deriveKey('a', salt);
      final k2 = await CryptoHelper.deriveKey('b', salt);
      expect(k1, isNot(equals(k2)));
    });

    test('encrypt/decrypt round-trip', () async {
      final key = Uint8List.fromList(List.generate(32, (i) => i));
      final plaintext = Uint8List.fromList('merhaba dünya'.codeUnits);
      final blob = await CryptoHelper.encrypt(key, plaintext);
      expect(blob.length, greaterThan(plaintext.length));
      final decrypted = await CryptoHelper.decrypt(key, blob);
      expect(decrypted, equals(plaintext));
    });

    test('verifyRoundTrip yardımcısı true döner', () async {
      final key = Uint8List.fromList(List.generate(32, (i) => i * 3));
      final plaintext = Uint8List.fromList('Hello, QR!'.codeUnits);
      final ok = await CryptoHelper.verifyRoundTrip(key, plaintext);
      expect(ok, isTrue);
    });

    test('Yanlış key ile decrypt hata fırlatır', () async {
      final key = Uint8List.fromList(List.generate(32, (i) => i));
      final wrong = Uint8List.fromList(List.generate(32, (i) => i + 1));
      final plaintext = Uint8List.fromList('gizli içerik'.codeUnits);
      final blob = await CryptoHelper.encrypt(key, plaintext);
      // Hatalı anahtar → GCM tag doğrulaması başarısız → exception.
      // Test ortamında cryptography paketi `Map<...>` hatası
      // fırlatabilir; herhangi bir exception'ı kabul ediyoruz.
      expect(
        () => CryptoHelper.decrypt(wrong, blob),
        throwsA(anything),
      );
    });

    test('Salt tekrarlanabilir — 16 byte', () {
      final s = CryptoHelper.generateSalt();
      expect(s.length, 16);
    });
  });

  group('FileTransferPipeline', () {
    test('encodeFileStream + reassembleFile round-trip (şifrelemesiz)',
        () async {
      // Geçici dosya yarat.
      final tmp = await Directory.systemTemp.createTemp('flutterqr_test_');
      addTearDown(() async {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final src = File('${tmp.path}/src.bin');
      final plainBytes = Uint8List.fromList(
        List<int>.generate(2048, (i) => i % 251),
      );
      src.writeAsBytesSync(plainBytes);

      // Encode → FileChunkPacket stream.
      final packets = <FileChunkPacket>[];
      await for (final p in encodeFileStream(
        sessionId: 'sess1234',
        fileId: 'file1234',
        filePath: src.path,
        chunkBytes: 64,
      )) {
        packets.add(p);
      }
      expect(packets, isNotEmpty);
      expect(packets.first.fileId, 'file1234');
      expect(packets.first.total, packets.length);

      // Decode → hedef dosyaya yaz.
      final dst = File('${tmp.path}/dst.bin');
      final written = await reassembleFile(
        packets: Stream.fromIterable(packets),
        outputPath: dst.path,
        fileId: 'file1234',
        expectedTotal: packets.first.total,
      );
      expect(written, plainBytes.length);
      expect(dst.readAsBytesSync(), plainBytes);
    });

    test('Şifreli dosya round-trip (AES-GCM + zlib)', () async {
      final tmp = await Directory.systemTemp.createTemp('flutterqr_crypt_');
      addTearDown(() async {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final src = File('${tmp.path}/secret.txt');
      final plainBytes = Uint8List.fromList(
        'Şifreli bir metin içeriği — Türkçe karakterler ğüşıöç'
            .codeUnits,
      );
      src.writeAsBytesSync(plainBytes);

      final key = await CryptoHelper.deriveKey(
        'pin1234',
        CryptoHelper.generateSalt(),
      );

      final packets = <FileChunkPacket>[];
      await for (final p in encodeFileStream(
        sessionId: 'se123456',
        fileId: 'fi123456',
        filePath: src.path,
        chunkBytes: 32,
        encryptionKey: key,
      )) {
        packets.add(p);
      }

      final dst = File('${tmp.path}/decrypted.txt');
      final written = await reassembleFile(
        packets: Stream.fromIterable(packets),
        outputPath: dst.path,
        fileId: 'fi123456',
        expectedTotal: packets.first.total,
        encryptionKey: key,
      );
      expect(written, plainBytes.length);
      expect(dst.readAsBytesSync(), plainBytes);
    });

    test('Yanlış key ile decrypt reassemble başarısız olur', () async {
      final tmp = await Directory.systemTemp.createTemp('flutterqr_bad_');
      addTearDown(() async {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final src = File('${tmp.path}/data.bin');
      src.writeAsBytesSync(Uint8List.fromList(List.generate(64, (i) => i)));

      final goodKey = await CryptoHelper.deriveKey(
        'pin1234',
        CryptoHelper.generateSalt(),
      );
      final badKey = await CryptoHelper.deriveKey(
        'pin9999',
        CryptoHelper.generateSalt(),
      );

      final packets = <FileChunkPacket>[];
      await for (final p in encodeFileStream(
        sessionId: 's1',
        fileId: 'f1',
        filePath: src.path,
        chunkBytes: 16,
        encryptionKey: goodKey,
      )) {
        packets.add(p);
      }

      final dst = File('${tmp.path}/out.bin');
      await expectLater(
        () => reassembleFile(
          packets: Stream.fromIterable(packets),
          outputPath: dst.path,
          fileId: 'f1',
          expectedTotal: packets.first.total,
          encryptionKey: badKey,
        ),
        throwsA(anything),
      );
      // Hata durumunda dst silinmeli (abort).
      expect(dst.existsSync(), isFalse);
    });

    test('FileReceiver sıra dışı chunk reddeder', () async {
      final tmp = await Directory.systemTemp.createTemp('flutterqr_oor_');
      addTearDown(() async {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final dst = File('${tmp.path}/out.bin');
      final receiver = FileReceiver(
        outputPath: dst.path,
        fileId: 'f1',
        expectedTotal: 3,
      );
      final ok = await receiver.writeChunk(FileChunkPacket(
        sessionId: 's',
        fileId: 'f1',
        index: 5, // beklenen 0
        total: 3,
        payload: Uint8List.fromList('abc'.codeUnits),
      ));
      expect(ok, isFalse);
      await receiver.close();
    });
  });
}