# FlutterQR

İki cihaz arasında, **kameraya dayalı QR kod** ile veri aktarımı yapan Flutter
uygulaması. İnternet, Bluetooth veya Wi-Fi gerektirmez — sadece iki cihazın
kamerası ve birbirini gören ekranları yeterlidir.

Kötü kameralı cihazlar için **"En garantili"** modu (en düşük çözünürlük, en
yavaş QR yenileme, en yüksek hata düzeltme) dahil edilmiştir. Bu mod her
bağlantı öncesinde otomatik olarak sorulur.

---

## Çalışma Prensibi

### El Sıkışma (Handshake)

Bağlantı kurmadan önce iki cihaz birbirine kendi **kamera çözünürlüğünü** ve
**FPS değerini** QR üzerinden iletir. Böylece:

- **Alıcı**, kendi FPS'ini ve çözünürlüğünü vericiye bildirir.
- **Verici**, kendi FPS'ini ve çözünürlüğünü alıcıya bildirir.

### Veri Akışı

Verici, alıcının bildirdiği FPS değerini öğrendikten sonra QR karelerini
**alıcının kamera FPS'i kadar hızda** yeniler. Yani alıcının kamerası 3 FPS
ile çalışıyorsa verici saniyede 3 QR karesi gösterir; 24 FPS ile
çalışıyorsa saniyede 24 QR karesi gösterir. Bu sayede:

- Alıcının kamerası **hiçbir kareyi kaçırmaz**.
- Alıcının CPU/GPU yükü **minimumda** kalır.
- Veri aktarım hızı, alıcının gerçek kapasitesine göre otomatik ayarlanır.

---

## Kamera Kalite Modları

| Mod              | Çözünürlük | FPS | Kare başına bayt | QR hata düzeltme |
| ---------------- | ---------- | --- | ---------------- | ---------------- |
| En garantili     | 320×240    | 3   | 50               | H (~%30)         |
| Düşük            | 640×480    | 8   | 80               | Q (~%25)         |
| Normal           | 1280×720   | 15  | 120              | M (~%15)         |
| Yüksek           | 1920×1080  | 24  | 200              | L (~%7)          |

> **"En garantili" modu kötü kameralar için tasarlanmıştır**: küçük QR
> versiyonları (V9-V10), yüksek hata düzeltme payı ve düşük FPS ile
> çalışır. En yavaş ama en sağlam veri aktarımı.

Her bağlantı öncesi **diyalog açılır** ve "En garantili" modu varsayılan
olarak işaretlidir; kullanıcı isterse listeden başka bir mod seçebilir.

---

## Akış

### Alıcı (Receive)

1. Kalite seçim diyaloğu açılır → kullanıcı modu seçer.
2. Alıcı kendi handshake QR'ını gösterir (`1|HS|<sid>|<wxh>|<fps>|<qid>`).
3. Kullanıcı **"Verici beni taradı"** düğmesine basar.
4. Alıcı, vericinin ack QR'ını tarar.
5. Veri kareleri taranır; her birinin CRC32'si doğrulanır.
6. Tüm parçalar alındığında birleştirilir ve metin gösterilir.

### Verici (Send)

1. Kullanıcı metni girer.
2. Kalite seçim diyaloğu açılır → kullanıcı modu seçer.
3. Verici, alıcının handshake QR'ını tarar (alıcının FPS'ini öğrenir).
4. Verici kendi ack QR'ını gösterir (`1|HA|<sid>|<wxh>|<fps>|<qid>`).
5. Kullanıcı **"Veriyi gönder"** düğmesine basar.
6. Veri, **alıcının FPS'i** kadar hızda QR kareleri halinde yayınlanır.
7. Bitiş karesi gönderilir ve aktarım tamamlanır.

---

## QR Paket Formatı (v1)

Tüm paketler UTF-8 metin olarak kodlanır ve pipe (`|`) ile ayrılır:

```
1|HS|<sid8>|<w>x<h>|<fps>|<qid>         Handshake (alıcıdan)
1|HA|<sid8>|<w>x<h>|<fps>|<qid>         Ack (vericiden)
1|DT|<sid8>|<idx>|<total>|<base64>|<crc8>  Veri parçası
1|EN|<sid8>|<total>                     Bitiş işareti
```

- `sid8`: UUID'nin ilk 8 karakteri
- `crc8`: yükün CRC32 özetinin 8 hex karakteri
- Veri: standart base64 ile kodlanmış bayt dizisi

Bu kompakt format, küçük QR versiyonlarına (V8-V10) sığmayı ve yüksek hata
düzeltme payı kullanmayı mümkün kılar.

---

## Kurulum

Projeyi Flutter ile çalıştırmak için:

```bash
# Bağımlılıkları yükle
flutter pub get

# Android veya iOS cihazınız bağlıyken çalıştırın
flutter run

# Alternatif: belirli bir platform
flutter run -d android
flutter run -d ios
```

> **Not:** Eğer `android/`, `ios/` klasörleri yoksa (ör. yalnızca bu
> kaynak kodları kopyaladıysanız), önce şu komutu çalıştırın:
>
> ```bash
> flutter create . --platforms=android,ios
> ```
>
> Bu komut eksik platform yapılarını üretir. `pubspec.yaml` ve `lib/`
> üzerine yazmaz.

### Kamera İzinleri

Uygulama ilk kez çalıştırıldığında kamera izni otomatik olarak istenir.

- **Android**: `android/app/src/main/AndroidManifest.xml` içinde
  `android.permission.CAMERA` izni tanımlıdır.
- **iOS**: `ios/Runner/Info.plist` içinde `NSCameraUsageDescription` anahtarı
  tanımlıdır.

---

## Proje Yapısı

```
flutterqr/
├── pubspec.yaml
├── lib/
│   ├── main.dart                    # Uygulama girişi
│   ├── models/
│   │   ├── camera_quality.dart      # Kalite profilleri (badCamera vb.)
│   │   ├── connection_info.dart     # El sıkışma bilgisi
│   │   └── transfer_packet.dart     # QR paketlerinin kodlaması
│   ├── services/
│   │   ├── camera_service.dart      # mobile_scanner entegrasyonu
│   │   └── transfer_engine.dart     # Durum makinesi (sender/receiver)
│   ├── screens/
│   │   ├── home_screen.dart         # Ana menü
│   │   ├── send_screen.dart         # Verici akışı
│   │   ├── receive_screen.dart      # Alıcı akışı
│   │   └── settings_screen.dart     # Tema, titreşim, otomatik kopyalama
│   ├── widgets/
│   │   ├── qr_display.dart          # QR kodu gösterme
│   │   ├── quality_picker.dart      # Kalite seçim diyaloğu
│   │   └── status_panel.dart        # İlerleme ve durum paneli
│   └── settings/
│       └── app_settings.dart        # Kalıcı ayarlar (SharedPreferences)
├── android/
│   └── app/src/main/AndroidManifest.xml
└── ios/
    └── Runner/Info.plist
```

---

## Sınırlamalar

- **Çok büyük veriler**: Şu an metin tabanlıdır; onlarca KB veri için
  yüzlerce QR karesi gerekir. Dosya aktarımı için genişletilebilir.
- **Senkronizasyon**: Alıcı son kareyi kaçırırsa manuel "Tüm parçalar
  alındıysa tamamla" düğmesi ile aktarım tamamlanabilir.
- **Işık/konum**: Çok karanlık veya ekranı görmeyen kameralar için
  çalışmaz. "En garantili" modu zayıf koşullara bir miktar tolerans sağlar.

---

## Lisans

MIT
