/// Aktarım motoru: el sıkışma (handshake) ve veri akışını yöneten
/// durum makinesi.
///
/// İki moddan birinde çalışır:
///  - [Role.sender]: veri gönderen cihaz. Önce alıcının QR'ını tarar,
///    kendi bilgilerini karşıya iletir, sonra veriyi alıcının FPS
///    hızında QR kareleri halinde yayar.
///  - [Role.receiver]: veri alan cihaz. Önce kendi bilgilerini QR ile
///    gösterir, vericinin ack'ını tarar, sonra akan veri karelerini
///    toplayıp birleştirir.
///
/// Her iki cihaz da ilk aşamada kendi çözünürlük ve FPS değerini
/// karşı tarafa iletir. Verici, alıcının FPS değerine göre QR
/// yenileme periyodunu ayarlar.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/camera_quality.dart';
import '../models/connection_info.dart';
import '../models/transfer_packet.dart';

enum Role { sender, receiver }

/// Aktarım aşamaları.
enum TransferPhase {
  idle,

  /// Alıcı: kendi handshake QR'ını gösteriyor.
  showingHandshake,

  /// Alıcı: vericinin ack QR'ını bekliyor.
  scanningAck,

  /// Alıcı: veri karelerini topluyor.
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

  /// Aktarım ilerlemesi (0.0 - 1.0).
  double _progress = 0.0;
  double get progress => _progress;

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

  /// Bir sonraki gönderilecek QR kare indeksi (verici için).
  int _nextChunkIndex = 0;

  /// QR yenileme zamanlayıcısı (verici için).
  Timer? _refreshTimer;

  /// Veri (verici tarafı için).
  Uint8List? _payload;

  /// Alınan veri parçaları (alıcı için).
  final Map<int, Uint8List> _receivedChunks = {};
  final Set<int> _receivedIndexes = {};
  int? _expectedTotal;

  // ----------------------
  // Ortak yardımcılar
  // ----------------------

  ConnectionInfo _buildLocalInfo() => ConnectionInfo(
        deviceId: _sessionId,
        qualityId: localQuality.id,
        width: localQuality.width,
        height: localQuality.height,
        fps: localQuality.fps,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      );

  void _setPhase(TransferPhase next, [String? status]) {
    _phase = next;
    _statusMessage = status ?? _statusMessage;
    notifyListeners();
  }

  void _setError(String message) {
    _phase = TransferPhase.error;
    _errorMessage = message;
    _statusMessage = message;
    notifyListeners();
  }

  // ----------------------
  // Verici tarafı
  // ----------------------

  /// Verici olarak başla. [data] aktarılacak bayt dizisidir.
  void startSending(Uint8List data) {
    stopAllTimers();
    _payload = data;
    _totalBytes = data.length;
    _nextChunkIndex = 0;
    _progress = 0.0;
    _peerInfo = null;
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
    _displayedQrPayload = HandshakeAckPacket(info: _buildLocalInfo()).encode();
    _setPhase(
      TransferPhase.showingAck,
      'Alıcı bilgileri alındı. Şimdi alıcı kendi QR\'ınıza taramalı.',
    );
  }

  /// Verici: kullanıcı "Veri göndermeye başla" düğmesine bastığında çağrılır.
  void beginSendingData() {
    if (role != Role.sender) return;
    if (_peerInfo == null || _payload == null) {
      _setError('Eş bilgisi veya veri eksik.');
      return;
    }
    _nextChunkIndex = 0;
    _setPhase(
        TransferPhase.sendingData, 'Veri QR kareleri halinde yayınlanıyor.');
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    final interval = Duration(milliseconds: _peerInfo!.frameIntervalMs);
    _refreshTimer = Timer.periodic(interval, (_) => _advanceChunk());
    // İlk kareyi hemen göster.
    _advanceChunk();
  }

  void _advanceChunk() {
    final payload = _payload;
    final peer = _peerInfo;
    if (payload == null || peer == null) return;

    final chunkSize = peer.chunkBytes;
    final totalChunks = (payload.length / chunkSize).ceil();

    if (_nextChunkIndex >= totalChunks) {
      // Bitiş karesini göster.
      _displayedQrPayload = EndPacket(
        sessionId: _sessionId,
        total: totalChunks,
      ).encode();
      notifyListeners();
      return;
    }

    final start = _nextChunkIndex * chunkSize;
    final end = (start + chunkSize).clamp(0, payload.length).toInt();
    final slice = payload.sublist(start, end);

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
      _refreshTimer?.cancel();
      _scheduleFinalFrame();
    }

    notifyListeners();
  }

  void _scheduleFinalFrame() {
    // Bitiş karesini ~3 saniye daha yayınla ki tarayıcı kaçırmasın.
    Timer(const Duration(seconds: 3), () {
      if (_phase == TransferPhase.sendingData) {
        _setPhase(TransferPhase.done, 'Aktarım tamamlandı.');
        stopAllTimers();
      }
    });
  }

  // ----------------------
  // Alıcı tarafı
  // ----------------------

  /// Alıcı olarak başla.
  void startReceiving() {
    stopAllTimers();
    _receivedChunks.clear();
    _receivedIndexes.clear();
    _expectedTotal = null;
    _receivedBytes = 0;
    _progress = 0.0;
    _displayedQrPayload = HandshakePacket(info: _buildLocalInfo()).encode();
    _setPhase(
      TransferPhase.showingHandshake,
      'Verici sizin QR\'ınızı tarayana kadar bekleyin.',
    );
  }

  /// Alıcı: kullanıcı "Verici beni taradı" düğmesine bastığında çağrılır.
  void switchToScanningAck() {
    if (role != Role.receiver) return;
    _displayedQrPayload = null;
    _setPhase(
      TransferPhase.scanningAck,
      'Vericinin QR kodu taranıyor...',
    );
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
    }
  }

  void _onAckReceived(ConnectionInfo info) {
    _peerInfo = info;
    _setPhase(
      TransferPhase.receivingData,
      'Veri kareleri taranıyor...',
    );
  }

  void _onDataChunkReceived(DataChunkPacket packet) {
    // Oturum kimliği kontrolü — farklı oturuma ait paketleri yoksay.
    if (!_isSameSession(packet.sessionId)) return;
    _expectedTotal = packet.total;
    if (_receivedIndexes.contains(packet.index)) {
      return; // Tekrar.
    }
    // CRC32 doğrulaması DataChunkPacket.decode içinde yapıldı.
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
    if (_receivedIndexes.length >= packet.total) {
      _assembleAndFinish();
    }
  }

  bool _isSameSession(String shortSid) {
    // shortSid = ilk 8 karakter. Karşılaştır.
    if (shortSid.length != 8) return false;
    if (_sessionId.length < 8) return false;
    return _sessionId.substring(0, 8) == shortSid;
  }

  /// Alıcı: kullanıcı son kareyi kaçırmış olabilir, manuel tetikler.
  void forceFinishIfComplete() {
    if (role != Role.receiver) return;
    final expected = _expectedTotal ?? 0;
    if (expected > 0 && _receivedIndexes.length >= expected) {
      _assembleAndFinish();
    }
  }

  void _assembleAndFinish() {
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
    final data = buffer.toBytes();
    _assembledData = data;
    _setPhase(TransferPhase.done, 'Aktarım tamamlandı.');
  }

  Uint8List? _assembledData;
  Uint8List? get assembledData => _assembledData;

  // ----------------------
  // Temizlik
  // ----------------------

  void stopAllTimers() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  @override
  void dispose() {
    stopAllTimers();
    super.dispose();
  }
}
