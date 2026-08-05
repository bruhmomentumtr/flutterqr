/// AES-256-GCM + PBKDF2 tabanlı şifreleme katmanı.
///
/// PIN tabanlı PSK (Pre-Shared Key) türetme:
///   1. Sender handshake'te 16-byte random salt üretir ve base64 olarak
///      `HA` (handshake-ack) paketinde paylaşır.
///   2. Her iki taraf PIN'i + salt'ı PBKDF2-HMAC-SHA256 (100k iter)
///      ile çalıştırıp 32-byte anahtar (AES-256) türetir.
///
/// Veri şifreleme:
///   - Her chunk için 12-byte rastgele nonce üretilir.
///   - AES-256-GCM plaintext'i şifreler + 16-byte auth tag üretir.
///   - Paket formatı: `nonce(12) || ciphertext || tag(16)` (concat).
///   - Şifre çözme başarılıysa tag otomatik doğrulanmış olur; aksi
///     durumda `SecretBoxAuthenticationError` exception'ı atar.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// AES-256-GCM ve PBKDF2 sabitleri.
class CryptoConstants {
  static const int keyBytes = 32;          // 256-bit AES anahtarı
  static const int nonceBytes = 12;        // GCM nonce
  static const int tagBytes = 16;          // GCM authentication tag
  static const int saltBytes = 16;         // PBKDF2 salt
  static const int pbkdf2Iterations = 100000;
}

/// PSK türetme ve AES-GCM encrypt/decrypt için tek giriş noktası.
///
/// Tüm metotlar static — singleton yok. Heavy async (PBKDF2 100k iter
/// ~50-100ms sürer) sadece handshake sırasında bir kez çağrılır, sonra
/// önbelleklenen [Uint8List] tekrar kullanılır.
class CryptoHelper {
  static final AesGcm _aes = AesGcm.with256bits();

  /// PBKDF2'nin dolduracağı salt'ı üretir. Handshake'te paylaşılmak
  /// üzere [generateSalt]'in her iki tarafta aynı PIN için aynı key
  /// türetmesi için salt'ın taşınması gerekir.
  static Uint8List generateSalt({Random? rng}) {
    final random = rng ?? Random.secure();
    final bytes = Uint8List(CryptoConstants.saltBytes);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = random.nextInt(256);
    }
    return bytes;
  }

  /// PIN + salt → 32-byte AES-256 anahtarı.
  static Future<Uint8List> deriveKey(
    String pin,
    Uint8List salt, {
    int iterations = CryptoConstants.pbkdf2Iterations,
  }) async {
    if (pin.isEmpty) {
      throw ArgumentError('PIN boş olamaz.');
    }
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: CryptoConstants.keyBytes * 8,
    );
    final newSecretKey = await pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(pin)),
      nonce: salt,
    );
    final extracted = await newSecretKey.extractBytes();
    return Uint8List.fromList(extracted);
  }

  /// [plaintext]'i AES-GCM (key, randomNonce) ile şifreler.
  /// Sonuç formatı: `nonce(12) || ciphertext || tag(16)`.
  ///
  /// Her çağrıda ayrı bir nonce kullanılır — aynı nonce + aynı key ile
  /// şifrelenen iki farklı plaintext GCM'in güvenliğini ihlal eder.
  static Future<Uint8List> encrypt(
    Uint8List key,
    Uint8List plaintext, {
    Random? rng,
  }) async {
    final secretKey = SecretKey(key);
    final box = await _aes.encrypt(
      plaintext,
      secretKey: secretKey,
      // `nonce` parametresi opsiyonel; geçmezsek library rastgele
      // 12-byte üretir (önerilen davranış).
    );
    final nonce = box.nonce;
    final result = Uint8List(
      CryptoConstants.nonceBytes + box.cipherText.length + CryptoConstants.tagBytes,
    );
    result.setAll(0, nonce);
    result.setAll(CryptoConstants.nonceBytes, box.cipherText);
    // cryptography paketinin SecretBox API'si mac.bytes'i ayrı tutar
    // ama encrypt() aslında mac'i otomatik hesaplar ve doğrular; biz
    // ileride tag'i round-trip için serialize/deserialize etmeye
    // gerek duymayacağız, o yüzden şifre çözme yolunda [SecretBox] 
    // reconstruction yapmıyoruz — direkt decrypt'i `aes.decrypt` ile
    // SecretBox üzerinden çağırırken veriyoruz.
    // mac.bytes zaten box.cipherText içinde olmadığı için ekliyoruz:
    result.setAll(
      CryptoConstants.nonceBytes + box.cipherText.length,
      box.mac.bytes,
    );
    return result;
  }

  /// `nonce(12) || ciphertext || tag(16)` formatındaki blob'u çözer.
  /// Hatalı tag → `SecretBoxAuthenticationError` exception'ı fırlatır.
  static Future<Uint8List> decrypt(Uint8List key, Uint8List blob) async {
    if (blob.length < CryptoConstants.nonceBytes + CryptoConstants.tagBytes) {
      throw FormatException('Encrypted blob çok kısa.');
    }
    final nonce = blob.sublist(0, CryptoConstants.nonceBytes);
    final cipherAndTag = blob.sublist(CryptoConstants.nonceBytes);
    final cipherLen = cipherAndTag.length - CryptoConstants.tagBytes;
    final cipherText = cipherAndTag.sublist(0, cipherLen);
    final mac = cipherAndTag.sublist(cipherLen);

    final box = SecretBox(
      cipherText,
      nonce: nonce,
      mac: Mac(mac),
    );
    final plaintext = await _aes.decrypt(box, secretKey: SecretKey(key));
    return Uint8List.fromList(plaintext);
  }

  /// Diagnostic — verilen (key, plaintext, blob) üçlüsünün round-trip
  /// başarılı olup olmadığını test eder.
  /// Birim testlerde kullanılır.
  static Future<bool> verifyRoundTrip(
    Uint8List key,
    Uint8List plaintext,
  ) async {
    final blob = await encrypt(key, plaintext);
    final decrypted = await decrypt(key, blob);
    return _listEquals(decrypted, plaintext);
  }

  static bool _listEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
