/// Gönderilecek / alınan öğeleri temsil eden veri modeli.
///
/// sealed pattern: bir TransferItem ya metin (`TextItem`) ya dosya
/// (`FileItem`). Engine bu listeyi sırayla işler; receiver tarafında
/// aynı listeyi yeniden inşa eder.
library;

/// Marker base. sealed → exhaustive switch derleyici desteği.
sealed class TransferItem {
  const TransferItem();
}

/// Tek seferlik metin mesajı. Çok kısa metinler için (örn. tek cümle
/// paylaşımı) dosya listesine eklenmeden hızlıca aktarılır.
///
/// Büyük metinler için de kullanılabilir ama büyük metinler için
/// `FileItem` (örn. `notes.txt`) tercih edilir.
class TextItem extends TransferItem {
  const TextItem(this.text);

  /// UTF-8 düz metin. Boş olmamalı.
  final String text;

  /// Dosya benzeri görünüm için: `message.txt` adı ve `text/plain`
  /// MIME tipi ile sarılıdır.
  String get displayName => 'message.txt';
  String get mimeType => 'text/plain';
}

/// Tek bir fiziksel dosya. Gönderici taraf yalnızca dosya yolunu ve
/// kullanıcı tanımlı adı bilir; MIME tipi tahmin edilir.
class FileItem extends TransferItem {
  const FileItem({
    required this.path,
    required this.name,
    required this.mimeType,
  });

  /// Disk üzerindeki mutlak yol (verici taraf).
  final String path;

  /// Kullanıcının gördüğü dosya adı (örn. "Anılar.jpg").
  final String name;

  /// MIME tipi (örn. "image/jpeg", "application/pdf"). Bilinmiyorsa
  /// "application/octet-stream" varsayılır.
  final String mimeType;
}

/// Bir aktarım oturumunda gönderilecek öğelerin tam listesi.
///
/// Sıra önemli: receiver aynı sırayla yeniden inşa eder.
class TransferManifest {
  const TransferManifest(this.items);

  final List<TransferItem> items;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;

  /// Tüm dosyaların toplam boyutu (byte). Metin öğeleri UTF-8 bayt
  /// sayısı olarak sayılır. Receiver'da hesaplanmaz — manifest metadata
  /// olarak receiver tarafa gönderilebilir, ya da receiver dosyaları
  /// yazarken kendi sayaçlarını tutar.
  int get totalBytes {
    var total = 0;
    for (final item in items) {
      switch (item) {
        case TextItem(:final text):
          total += text.codeUnits.fold<int>(
            0,
            (sum, c) =>
                sum +
                ((c < 0x80)
                    ? 1
                    : (c < 0x800)
                        ? 2
                        : 3),
          );
          break;
        case FileItem():
          // Verici tarafı dosya boyutunu dosya sisteminden alır; bu
          // manifest API'sinden bağımsız.
          // Burada -1 dönersek "bilinmiyor" semantiği sağlanır.
          total += -1;
          break;
      }
    }
    return total;
  }

  /// Dosya içermeyen salt metin manifest'i mi?
  bool get isTextOnly => items.every((i) => i is TextItem);

  /// En az bir dosya içeriyor mu?
  bool get hasFiles => items.any((i) => i is FileItem);
}
