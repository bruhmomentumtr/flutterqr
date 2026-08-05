/// Aktarım motoru: el sıkışma (handshake) ve veri akışını yöneten
/// durum makinesi.
///
/// İki moddan birinde çalışır:
///  - [Role.sender]: veri gönderen cihaz. Önce alıcının QR'ını tarar,
///    kendi bilgilerini karşıya iletir (opsiyonel: encryption + salt),
///    sonra aktarım listesini (text + dosyalar) karşıya QR kareleri
///    halinde yayar.
///  - [Role.receiver]: veri alan cihaz. Önce kendi bilgilerini QR ile
///    gösterir, vericinin ack'ını tarar, sonra akan veri karelerini
///    toplayıp birleştirir.
///
/// Hem eski DT/EN (text-only, backward compat) hem yeni FM/FC/FE
/// (çoklu-dosya + şifreli) paket formatları desteklenir.
///
/// Akış (sender):
///   scanningHandshake → showingAck → sendingData → done
/// Akış (receiver):
///   showingHandshake → scanningAck → receivingData → done
///
/// Şifreleme etkinse (useEncryption):
///   - Handshake'lerde salt paylaşılır.
///   - FC paketleri AES-256-GCM ile şifrelenir.
///   - Receiver, PIN'den PBKDF2-HMAC-SHA256 ile anahtar türetir.
///   - DT paketleri (eski text-only yolu) şifrelenmez — geriye uyumluluk.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/camera_quality.dart';
import '../models/connection_info.dart';
import '../models/transfer_item.dart';
import '../models/transfer_packet.dart';
import 'crypto_helper.dart';
import 'file_transfer_pipeline.dart';

enum Role { sender, receiver }

/// Aktarım aşamaları.
enum TransferPhase {
  idle,

  /// Alıcı: kendi handshake QR'ını gösteriyor.
  showingHandshake,

  /// Alıcı: vericinin ack QR'ını bekliyor.
  scanningAck,

  /// Alıcı: veri karelerini topluyor (DT/FC karışık olabilir).
  receivingData,

  /// Alıcı/Verici: aktarım tamamlandı.
  done,

  /// Verici: alıcının handshake QR'ını bekliyor.
  scanningHandshake,

  /// Verici: kendi ack QR'ını gösteriyor.
  showingAck,

  /// Verici: veriyi QR kareleri halinde yayıyor.
  sendingData,

  /// Hata durumu.
  error,
}

/// Alıcı tarafta biriken dosya öğesi. Receiver UI'ı bu listeden
/// ilerleme + dosya yolu gösterir.
class ReceivedFile {
  ReceivedFile({
    required this.id,
    required this.fileName,
    required this.size,
    required this.mimeType,
    required this.outputPath,
  });

  final String id;
  final String fileName;
  final int size;
  final String mimeType;
  final String outputPath;

  /// Aktarım durumu (0.0 - 1.0).
  double progress = 0.0;
  bool completed = false;
}

class TransferEngine extends ChangeNotifier {
  TransferEngine({required this.role, required this.localQuality}) {
    _sessionId = const Uuid().v4();
  }

  final Role role;
  CameraQuality localQuality;

  /// Oturum kimliği (UUID v4).
  late String _sessionId;
  String get sessionId => _sessionId;

  /// Aktarım durumu.
  TransferPhase _phase = TransferPhase.idle;
  TransferPhase get phase => _phase;

  /// Karşı tarafın bağlantı bilgisi (el sıkışma sonrası).
  ConnectionInfo? _peerInfo;
  ConnectionInfo? get peerInfo => _peerInfo;

  /// Mevcut item'in chunk ilerlemesi (0.0 - 1.0).
  double _progress = 0.0;
  double get progress => _progress;

  /// Tüm item'lerin tamamlanma oranı (0.0 - 1.0).
  double get overallProgress {
    if (_items.isEmpty) return 0.0;
    return _completedItems / _items.length;
  }

  /// Alınan toplam bayt (yalnızca alıcı için anlamlı).
  int _receivedBytes = 0;
  int get receivedBytes => _receivedBytes;

  /// Gönderilecek/Gönderilen toplam bayt.
  int _totalBytes = 0;
  int get totalBytes => _totalBytes;

  /// Durum mesajı (UI için).
  String _statusMessage = '';
  String get statusMessage => _statusMessage;

  /// Şu anda ekranda gösterilen QR içeriği (verici için).
  String? _displayedQrPayload;
  String? get displayedQrPayload => _displayedQrPayload;

  /// Hata mesajı (varsa).
  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  // --------------------
  // Şifreleme durumu
  // --------------------

  /// Şifreleme aktif mi? (Verici handshake'te karşıya bildirir.)
  bool _useEncryption = false;
  bool get useEncryption => _useEncryption;

  /// PBKDF2 salt'ı (handshake'te paylaşılan 16-byte).
  Uint8List? _salt;

  /// AES anahtarı (PBKDF2'den türetilmiş, 32 byte).
  Uint8List? _encryptionKey;
  Uint8List? get encryptionKey => _encryptionKey;

  // --------------------
  // Gönderim kuyruğu (sender)
  // --------------------

  /// Gönderilecek öğe listesi.
  List<TransferItem> _items = const [];
  List<TransferItem> get items => List.unmodifiable(_items);

  int _currentItemIndex = 0;
  int _nextChunkIndex = 0;
  int _completedItems = 0;

  // --------------------
  // Verici: dosya akışı
  // --------------------

  /// Aktif dosya öğesinin stream subscription'ı.
  StreamSubscription<FileChunkPacket>? _fileSub;

  /// Aktif dosya item'ının toplam chunk sayısı (stream'den öğrenilir).
  int _currentFileTotal = 0;

  /// Aktif dosya item'ı (henüz stream başlatılmadı).
  // _activeFileItem kaldırıldı — _items[_currentItemIndex] doğrudan
  // kullanılıyor.

  // --------------------
  // Alıcı durumu
  // --------------------

  /// Eski DT (text-only) chunk'ları.
  final Map<int, Uint8List> _receivedChunks = {};
  final Set<int> _receivedIndexes = {};
  int? _expectedTotal;

  /// Yeni FC (file chunk) chunk'larını birleştirir.
  FileReceiver? _activeFileReceiver;

  /// Aktif dosya meta'sı (FM paketinden).
  FileMetaPacket? _activeFileMeta;

  _ReceiverItemMode _receiverMode = _ReceiverItemMode.none;

  /// Alınmış öğeler (sıralı). Receiver UI'ı buradan gösterir.
  final List<ReceivedFile> _receivedFiles = [];
  final List<String> _receivedTexts = [];
  List<ReceivedFile> get receivedFiles => List.unmodifiable(_receivedFiles);
  List<String> get receivedTexts => List.unmodifiable(_receivedTexts);

  List<TransferItem> get reconstructedItems {
    final out = <TransferItem>[];
    for (final t in _receivedTexts) {
      out.add(TextItem(t));
    }
    for (final f in _receivedFiles) {
      out.add(FileItem(
        path: f.outputPath,
        name: f.fileName,
        mimeType: f.mimeType,
      ));
    }
    return out;
  }

  // --------------------
  // Verici: zamanlayıcı
  // --------------------

  Timer? _refreshTimer;

  // ====================================================
  // ORTAK YARDIMCILAR
  // ====================================================

  ConnectionInfo _buildLocalInfo({Uint8List? salt}) {
    return ConnectionInfo(
      deviceId: _sessionId,
      qualityId: localQuality.id,
      width: localQuality.width,
      height: localQuality.height,
      fps: localQuality.fps,
      timestamp: DateTime.now().millisecondsSinceEpoch,
      useEncryption: _useEncryption,
      saltB64: salt != null ? base64Encode(salt) : null,
    );
  }

  void _setPhase(TransferPhase next, [String? status]) {
    _phase = next;
    if (status != null) _statusMessage = status;
    notifyListeners();
  }

  void _setError(String message) {
    _phase = TransferPhase.error;
    _errorMessage = message;
    _statusMessage = message;
    notifyListeners();
  }

  bool _isSameSession(String? shortSid) {
    if (shortSid == null || shortSid.length != 8) return false;
    if (_sessionId.length < 8) return false;
    return _sessionId.substring(0, 8) == shortSid;
  }

  int _fileSize(String path) {
    try {
      return File(path).lengthSync();
    } catch (_) {
      return 0;
    }
  }

  String _sanitizeFileName(String raw) {
    var name = raw.split(Platform.pathSeparator).last;
    name = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    if (name.isEmpty) name = 'unnamed';
    return name;
  }

  String _resolveDownloadsDir() {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return '$home${Platform.pathSeparator}Downloads';
  }

  // ====================================================
  // VERİCİ AKIŞI
  // ====================================================

  /// Şifreleme + item listesi ile verici başlatır.
  void startSending(
    List<TransferItem> items, {
    String? pin,
  }) {
    stopAllTimers();
    _items = List.of(items);
    _currentItemIndex = 0;
    _nextChunkIndex = 0;
    _completedItems = 0;
    _progress = 0.0;
    _peerInfo = null;
    _useEncryption = pin != null;
    _encryptionKey = null;
    _salt = null;

    if (_useEncryption) {
      _salt = CryptoHelper.generateSalt();
      // PBKDF2 asenkron — handshake'ten önce tamamlanmış olmayabilir.
      // _onHandshakeReceived içinde hazır olup olmadığı kontrol edilir.
      CryptoHelper.deriveKey(pin!, _salt!).then((key) {
        _encryptionKey = key;
      });
    }

    _totalBytes = 0;
    for (final item in items) {
      switch (item) {
        case TextItem(:final text):
          _totalBytes += utf8.encode(text).length;
          break;
        case FileItem(:final path):
          _totalBytes += _fileSize(path);
          break;
      }
    }

    _setPhase(
      TransferPhase.scanningHandshake,
      'Alıcının QR kodu taranıyor...',
    );
  }

  /// Verici tarafı bir QR algıladığında çağrılır.
  void onSenderDetectedQr(String raw) {
    if (role != Role.sender) return;
    final packet = decodeRawPacket(raw);
    if (packet is HandshakePacket) {
      _onHandshakeReceived(packet.info);
    }
  }

  void _onHandshakeReceived(ConnectionInfo info) {
    _peerInfo = info;
    // Alıcı encryption istiyor ve salt gönderdi → verici PIN ile
    // aynı salt'tan türetmeli. Bu durumda kullanıcı PIN girmemişse
    // hata.
    if (info.useEncryption && info.saltB64 != null) {
      if (!_useEncryption) {
        _setError(
          'Alıcı şifreleme istiyor. PIN girmeden şifreleyemezsiniz.',
        );
        return;
      }
      _salt = base64Decode(info.saltB64!);
    }
    _displayedQrPayload =
        HandshakeAckPacket(info: _buildLocalInfo(salt: _salt)).encode();
    _setPhase(
      TransferPhase.showingAck,
      'Alıcı bilgileri alındı. Şimdi alıcı kendi QR\'ınıza taramalı.',
    );
  }

  /// Verici: kullanıcı "Veri göndermeye başla" düğmesine bastığında.
  void beginSendingData() {
    if (role != Role.sender) return;
    if (_peerInfo == null) {
      _setError('Eş bilgisi eksik.');
      return;
    }
    if (_items.isEmpty) {
      _setError('Gönderilecek öğe yok.');
      return;
    }
    if (_useEncryption && _encryptionKey == null) {
      _setError('Şifreleme anahtarı henüz türetilmedi. Bekleyin.');
      return;
    }
    _currentItemIndex = 0;
    _nextChunkIndex = 0;
    _completedItems = 0;
    _setPhase(
      TransferPhase.sendingData,
      'Veri QR kareleri halinde yayınlanıyor.',
    );
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    final interval = Duration(milliseconds: _peerInfo!.frameIntervalMs);
    _refreshTimer = Timer.periodic(interval, (_) => _advanceFrame());
    _advanceFrame(); // İlk kare hemen.
  }

  /// Her QR yenileme periyodunda bir frame üretir.
  void _advanceFrame() {
    if (_items.isEmpty) return;

    if (_currentItemIndex >= _items.length) {
      // Tüm öğeler bitti → EN.
      _displayedQrPayload = EndPacket(
        sessionId: _sessionId,
        total: _completedItems,
      ).encode();
      notifyListeners();
      _refreshTimer?.cancel();
      _scheduleFinalFrame();
      return;
    }

    final item = _items[_currentItemIndex];
    switch (item) {
      case TextItem():
        _advanceTextFrame(item);
        break;
      case FileItem():
        _advanceFileFrame(item);
        break;
    }
  }

  void _advanceTextFrame(TextItem item) {
    final peer = _peerInfo!;
    final textBytes = Uint8List.fromList(utf8.encode(item.text));
    final chunkSize = peer.chunkBytes;
    final totalChunks = (textBytes.length / chunkSize).ceil();

    if (_nextChunkIndex >= totalChunks) {
      // Bu item bitti, sonrakine geç.
      _nextChunkIndex = 0;
      _currentItemIndex++;
      _completedItems++;
      notifyListeners();
      return;
    }

    final start = _nextChunkIndex * chunkSize;
    final end = (start + chunkSize).clamp(0, textBytes.length).toInt();
    final slice = textBytes.sublist(start, end);

    final packet = buildDataPacket(
      sessionId: _sessionId,
      index: _nextChunkIndex,
      total: totalChunks,
      bytes: slice,
    );
    _displayedQrPayload = packet.encode();
    _progress = (_nextChunkIndex + 1) / totalChunks;
    _nextChunkIndex++;
    if (_nextChunkIndex >= totalChunks) {
      _progress = 1.0;
    }
    notifyListeners();
  }

  /// Verici taraf — file item. İlk frame FM, sonraki frame'ler FC
  /// stream'inden çekilir. Stream asenkron olduğu için `_advanceFrame`
  /// her periyotta bir kez `_pullNextFileChunk`'ı çağırır; o da stream'in
  /// bir sonraki elemanını alıp ekrana basar.
  void _advanceFileFrame(FileItem item) {
    if (_nextChunkIndex == 0) {
      // İlk kare: FileMeta.
      final meta = FileMetaPacket(
        sessionId: _sessionId,
        fileId: item.fileId,
        fileName: item.name,
        fileSize: _fileSize(item.path),
        mimeType: item.mimeType,
      );
      _displayedQrPayload = meta.encode();
      _nextChunkIndex++;
      _currentFileTotal = 0;
      notifyListeners();
      return;
    }

    if (_fileSub == null) {
      // Stream'i başlat. `listen` callback'i her chunk'ta çağrılır
      // ama biz kare-kare ilerlediğimiz için callback içinde sadece
      // son chunk'ı bir slot'a atarız; `_advanceFrame` bir sonraki
      // periyotta o slot'u kullanır.
      final stream = encodeFileStream(
        sessionId: _sessionId,
        fileId: item.fileId,
        filePath: item.path,
        chunkBytes: _peerInfo!.chunkBytes,
        encryptionKey: _encryptionKey,
      );
      _fileSub = stream.listen((p) {
        // Geçici slot: stream'in `first`i yerine burada sıralı tüketim
        // için basit bir kuyruk kullanıyoruz.
        _pendingFileChunks.add(p);
        if (_currentFileTotal == 0) {
          _currentFileTotal = p.total;
        }
      }, onError: (Object e, StackTrace _) {
        _setError('Dosya okuma hatası: $e');
      }, onDone: () {
        _fileStreamDone = true;
      });
    }

    _pullNextFileChunk(item);
  }

  final List<FileChunkPacket> _pendingFileChunks = [];
  bool _fileStreamDone = false;

  void _pullNextFileChunk(FileItem item) {
    if (_pendingFileChunks.isNotEmpty) {
      final p = _pendingFileChunks.removeAt(0);
      _displayedQrPayload = p.encode();
      _progress = (p.index + 1) / p.total;
      _nextChunkIndex++;
      if ((p.index + 1) >= p.total) {
        // Bu son chunk'tı → sonraki karede FE.
        _nextChunkIndex = -1; // sentinel: sonraki _advanceFrame FE yollar
      }
      notifyListeners();
    } else if (_fileStreamDone) {
      // Stream tamamen bitti (tüm chunk'lar gönderildi) → FE.
      _emitFileEnd(item);
    } else {
      // Henüz stream'de chunk yok; bu frame'i boş geç, bir sonraki
      // periyotta tekrar dene.
      // (Dosya henüz ilk chunk'ını bile üretmediyse QR'ı değiştirme.)
      notifyListeners();
    }
  }

  void _emitFileEnd(FileItem item) {
    _displayedQrPayload = FileEndPacket(
      sessionId: _sessionId,
      fileId: item.fileId,
    ).encode();
    _nextChunkIndex = 0;
    _currentItemIndex++;
    _completedItems++;
    _progress = 1.0;
    _pendingFileChunks.clear();
    _fileStreamDone = false;
    _currentFileTotal = 0;
    _fileSub?.cancel();
    _fileSub = null;
    notifyListeners();
  }

  void _scheduleFinalFrame() {
    Timer(const Duration(seconds: 3), () {
      if (_phase == TransferPhase.sendingData) {
        _setPhase(TransferPhase.done, 'Aktarım tamamlandı.');
        stopAllTimers();
      }
    });
  }

  // ====================================================
  // ALICI AKIŞI
  // ====================================================

  /// Alıcı olarak başla.
  void startReceiving() {
    stopAllTimers();
    _receivedChunks.clear();
    _receivedIndexes.clear();
    _expectedTotal = null;
    _receivedFiles.clear();
    _receivedTexts.clear();
    _receivedBytes = 0;
    _progress = 0.0;
    _activeFileReceiver?.abort();
    _activeFileReceiver = null;
    _activeFileMeta = null;
    _receiverMode = _ReceiverItemMode.none;
    _useEncryption = false;
    _salt = null;
    _encryptionKey = null;
    _displayedQrPayload =
        HandshakePacket(info: _buildLocalInfo(salt: _salt)).encode();
    _setPhase(
      TransferPhase.showingHandshake,
      'Verici sizin QR\'ınızı tarayana kadar bekleyin.',
    );
  }

  /// Alıcı: kullanıcı "Verici beni taradı" düğmesine bastığında.
  void switchToScanningAck() {
    if (role != Role.receiver) return;
    _displayedQrPayload = null;
    _setPhase(
      TransferPhase.scanningAck,
      'Vericinin QR kodu taranıyor...',
    );
  }

  /// Şifrelemeyi etkinleştir (alıcı taraf PIN dialog'undan sonra).
  ///
  /// [pin] kullanıcının girdiği PIN. [salt] handshake'ten gelen
  /// salt ise onu kullanır; null ise yeni salt üretir.
  Future<void> setEncryptionPin(String pin, Uint8List? salt) async {
    _useEncryption = true;
    _salt = salt ?? CryptoHelper.generateSalt();
    _encryptionKey = await CryptoHelper.deriveKey(pin, _salt!);
  }

  /// Alıcı tarafı bir QR algıladığında çağrılır.
  void onReceiverDetectedQr(String raw) {
    if (role != Role.receiver) return;
    final packet = decodeRawPacket(raw);
    if (packet is HandshakeAckPacket) {
      _onAckReceived(packet.info);
    } else if (packet is DataChunkPacket) {
      _onDataChunkReceived(packet);
    } else if (packet is EndPacket) {
      _onEndReceived(packet);
    } else if (packet is FileMetaPacket) {
      _onFileMetaReceived(packet);
    } else if (packet is FileChunkPacket) {
      _onFileChunkReceived(packet);
    } else if (packet is FileEndPacket) {
      _onFileEndReceived(packet);
    }
  }

  void _onAckReceived(ConnectionInfo info) {
    _peerInfo = info;
    if (info.useEncryption && info.saltB64 != null) {
      _useEncryption = true;
      _salt = base64Decode(info.saltB64!);
      if (_encryptionKey == null) {
        _setError(
          'Verici şifreleme istiyor. PIN girilmedi.',
        );
        return;
      }
    }
    _setPhase(
      TransferPhase.receivingData,
      'Veri kareleri taranıyor...',
    );
  }

  void _onDataChunkReceived(DataChunkPacket packet) {
    if (!_isSameSession(packet.sessionId)) return;
    _receiverMode = _ReceiverItemMode.text;
    _expectedTotal = packet.total;
    if (_receivedIndexes.contains(packet.index)) return;
    _receivedIndexes.add(packet.index);
    _receivedChunks[packet.index] = packet.payload;
    _receivedBytes =
        _receivedChunks.values.fold<int>(0, (acc, v) => acc + v.length);
    _progress = _receivedIndexes.length / packet.total;
    notifyListeners();
  }

  void _onEndReceived(EndPacket packet) {
    if (!_isSameSession(packet.sessionId)) return;
    _expectedTotal = packet.total;
    if (_receiverMode == _ReceiverItemMode.text) {
      _assembleTextAndFinish();
    } else {
      _setPhase(TransferPhase.done, 'Aktarım tamamlandı.');
      stopAllTimers();
    }
  }

  void _onFileMetaReceived(FileMetaPacket packet) {
    if (!_isSameSession(packet.sessionId)) return;
    _receiverMode = _ReceiverItemMode.file;

    _activeFileReceiver?.abort();
    _activeFileMeta = packet;
    final downloads = _resolveDownloadsDir();
    final safeName = _sanitizeFileName(packet.fileName);
    final outPath = '$downloads${Platform.pathSeparator}$safeName';
    _activeFileReceiver = FileReceiver(
      outputPath: outPath,
      fileId: packet.fileId,
      expectedTotal: 0,
      encryptionKey: _encryptionKey,
    );
    _receivedFiles.add(ReceivedFile(
      id: packet.fileId,
      fileName: packet.fileName,
      size: packet.fileSize,
      mimeType: packet.mimeType,
      outputPath: outPath,
    ));
    notifyListeners();
  }

  Future<void> _onFileChunkReceived(FileChunkPacket packet) async {
    if (!_isSameSession(packet.sessionId)) return;
    final meta = _activeFileMeta;
    var receiver = _activeFileReceiver;
    if (receiver == null || meta == null) return;
    if (packet.fileId != meta.fileId) return;

    // İlk chunk'ta toplam sayıyı öğrenip receiver'ı yeniden başlat.
    if (receiver.expectedTotal == 0) {
      receiver.abort();
      receiver = FileReceiver(
        outputPath: receiver.outputPath,
        fileId: meta.fileId,
        expectedTotal: packet.total,
        encryptionKey: _encryptionKey,
      );
      _activeFileReceiver = receiver;
    }

    final ok = await receiver.writeChunk(packet);
    if (!ok) {
      _setError('Dosya chunk sırası bozuk (${packet.index}).');
      return;
    }
    final rfIndex = _receivedFiles.indexWhere((f) => f.id == meta.fileId);
    if (rfIndex >= 0) {
      final rf = _receivedFiles[rfIndex];
      rf.progress = (packet.index + 1) / packet.total;
      _receivedBytes = _receivedFiles.fold<int>(0, (acc, f) {
        return acc + (f.size * f.progress).round();
      });
    }
    notifyListeners();
  }

  Future<void> _onFileEndReceived(FileEndPacket packet) async {
    if (!_isSameSession(packet.sessionId)) return;
    final receiver = _activeFileReceiver;
    final meta = _activeFileMeta;
    if (receiver == null || meta == null || packet.fileId != meta.fileId) {
      return;
    }
    if (receiver.isComplete) {
      await receiver.close();
      final rfIndex = _receivedFiles.indexWhere((f) => f.id == meta.fileId);
      if (rfIndex >= 0) {
        final rf = _receivedFiles[rfIndex];
        rf.progress = 1.0;
        rf.completed = true;
      }
      _activeFileReceiver = null;
      _activeFileMeta = null;
      notifyListeners();
    } else {
      _setError(
        'Dosya tamamlanmadı: ${meta.fileName} '
        '(${receiver.nextIndex}/${receiver.expectedTotal} chunk).',
      );
    }
  }

  void _assembleTextAndFinish() {
    final total = _expectedTotal ?? 0;
    final buffer = BytesBuilder();
    for (var i = 0; i < total; i++) {
      final chunk = _receivedChunks[i];
      if (chunk == null) {
        _setError('Eksik parça: $i. Aktarım yarım kaldı.');
        return;
      }
      buffer.add(chunk);
    }
    final text = utf8.decode(buffer.toBytes(), allowMalformed: true);
    _receivedTexts.add(text);
    _receivedIndexes.clear();
    _receivedChunks.clear();
    _expectedTotal = null;
    _progress = 1.0;
    _setPhase(TransferPhase.done, 'Aktarım tamamlandı.');
    notifyListeners();
  }

  /// Alıcı: kullanıcı son kareyi kaçırmış olabilir, manuel tetikler.
  void forceFinishIfComplete() {
    if (role != Role.receiver) return;
    final expected = _expectedTotal ?? 0;
    if (expected > 0 && _receivedIndexes.length >= expected) {
      _assembleTextAndFinish();
    }
  }

  /// Eski API uyumluluğu: son alınan text item'ın bytes'ı.
  /// Yalnızca tek bir text item alındığında anlamlı.
  Uint8List? get assembledData {
    if (_receivedTexts.isEmpty) return null;
    return Uint8List.fromList(utf8.encode(_receivedTexts.last));
  }

  // ====================================================
  // Temizlik
  // ====================================================

  void stopAllTimers() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _fileSub?.cancel();
    _fileSub = null;
    _pendingFileChunks.clear();
    _fileStreamDone = false;
  }

  @override
  void dispose() {
    stopAllTimers();
    _activeFileReceiver?.abort();
    super.dispose();
  }
}

enum _ReceiverItemMode { none, text, file }

extension on FileItem {
  String get fileId => const Uuid().v4().substring(0, 8);
}
