import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'crypto_service.dart';

enum SignalingState {
  disconnected,
  connecting,
  connected,
  inCall,
  error,
}

enum CallDirection { incoming, outgoing }

typedef OnMessageCallback = void Function(Map<String, dynamic> message);
typedef OnStateChangeCallback = void Function(SignalingState state);
typedef OnCallCallback = void Function(CallDirection direction, String peerId);

/// Manages the WebSocket signaling connection to the relay server.
///
/// Message flow (all signaling is encrypted after key exchange):
///
///  Caller                   Server (blind relay)              Callee
///    │──── join(room) ──────────────► │                          │
///    │                                │ ◄─── join(room) ─────────│
///    │◄─── peer_joined ───────────────│                          │
///    │──── key_exchange ──────────────►│──── key_exchange ───────►│
///    │◄─── key_exchange ──────────────│◄─── key_exchange ─────────│
///    │ [shared secret derived on both sides]                      │
///    │──── [enc] offer ───────────────►│──── [enc] offer ─────────►│
///    │◄─── [enc] answer ──────────────│◄─── [enc] answer ──────────│
///    │──── [enc] ice_candidate ───────►│──── [enc] ice_candidate ──►│
///    │                    [WebRTC DTLS-SRTP handshake — P2P]        │
///    │◄══════════════════════ Encrypted Voice ═════════════════════►│
class SignalingService extends ChangeNotifier {
  final CryptoService _crypto = CryptoService();

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  SignalingState _state = SignalingState.disconnected;
  String? _roomId;
  String? _peerId;

  // Callbacks set by the call screen
  OnMessageCallback? onOffer;
  OnMessageCallback? onAnswer;
  OnMessageCallback? onIceCandidate;
  OnCallCallback? onIncomingCall;
  VoidCallback? onCallHangup;
  VoidCallback? onPeerLeft;

  SignalingState get state => _state;
  String? get peerId => _peerId;
  bool get isConnected => _state != SignalingState.disconnected && _state != SignalingState.error;

  // ──────────────────────────────────────────────────────────────────────────
  // Connection
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> connect(String serverUrl, String roomId) async {
    if (_state != SignalingState.disconnected) await disconnect();

    _roomId = roomId;
    _setState(SignalingState.connecting);

    await _crypto.generateKeyPair();

    try {
      _channel = WebSocketChannel.connect(Uri.parse(serverUrl));
      await _channel!.ready;
      _setState(SignalingState.connected);

      _sub = _channel!.stream.listen(
        _onRawMessage,
        onError: _onError,
        onDone: _onDone,
      );

      // Announce ourselves to the room
      _sendRaw({'type': 'join', 'room': roomId});
    } catch (e) {
      debugPrint('[SignalingService] connect error: $e');
      _setState(SignalingState.error);
    }
  }

  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    await _channel?.sink.close();
    _channel = null;
    _peerId = null;
    _crypto.reset();
    _setState(SignalingState.disconnected);
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Public send methods (used by call screen)
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> sendOffer(Map<String, dynamic> sdp) async {
    await _sendEncrypted({'type': 'offer', 'sdp': sdp});
  }

  Future<void> sendAnswer(Map<String, dynamic> sdp) async {
    await _sendEncrypted({'type': 'answer', 'sdp': sdp});
  }

  Future<void> sendIceCandidate(Map<String, dynamic> candidate) async {
    await _sendEncrypted({'type': 'ice_candidate', 'candidate': candidate});
  }

  Future<void> sendHangup() async {
    if (_crypto.sessionReady) {
      await _sendEncrypted({'type': 'hangup'});
    } else {
      _sendRaw({'type': 'hangup', 'room': _roomId});
    }
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Internal receive/dispatch
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> _onRawMessage(dynamic raw) async {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('[SignalingService] bad message: $e');
      return;
    }

    final type = msg['type'] as String?;
    debugPrint('[SignalingService] ← $type');

    switch (type) {
      case 'peer_joined':
        _peerId = msg['peerId'] as String?;
        // Send our public key to initiate key exchange
        _sendRaw({
          'type': 'key_exchange',
          'publicKey': _crypto.localPublicKeyBase64,
          'room': _roomId,
        });

      case 'key_exchange':
        final remoteKey = msg['publicKey'] as String?;
        if (remoteKey == null) return;
        await _crypto.deriveSharedSecret(remoteKey);

        // If we haven't sent our key yet (we're the callee), send it now
        if (msg['initiator'] == false) {
          _sendRaw({
            'type': 'key_exchange',
            'publicKey': _crypto.localPublicKeyBase64,
            'room': _roomId,
          });
        }
        debugPrint('[SignalingService] 🔐 Shared secret derived. E2E ready.');
        notifyListeners();

      case 'encrypted':
        // Decrypt and re-dispatch
        final blob = msg['blob'] as String?;
        if (blob == null || !_crypto.sessionReady) return;
        try {
          final plaintext = await _crypto.decrypt(blob);
          final inner = jsonDecode(plaintext) as Map<String, dynamic>;
          await _dispatchDecrypted(inner);
        } catch (e) {
          debugPrint('[SignalingService] decrypt error: $e');
        }

      case 'peer_left':
        onPeerLeft?.call();
        _setState(SignalingState.connected);

      case 'error':
        debugPrint('[SignalingService] server error: ${msg['message']}');
    }
  }

  Future<void> _dispatchDecrypted(Map<String, dynamic> msg) async {
    final type = msg['type'] as String?;
    debugPrint('[SignalingService] 🔓 decrypted: $type');

    switch (type) {
      case 'offer':
        _setState(SignalingState.inCall);
        onOffer?.call(msg);
      case 'answer':
        onAnswer?.call(msg);
      case 'ice_candidate':
        onIceCandidate?.call(msg);
      case 'hangup':
        onCallHangup?.call();
        _setState(SignalingState.connected);
    }
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Helpers
  // ──────────────────────────────────────────────────────────────────────────

  void _sendRaw(Map<String, dynamic> message) {
    if (_channel == null) return;
    _channel!.sink.add(jsonEncode(message));
  }

  Future<void> _sendEncrypted(Map<String, dynamic> payload) async {
    if (!_crypto.sessionReady) {
      debugPrint('[SignalingService] Cannot encrypt: session not ready');
      return;
    }
    final blob = await _crypto.encrypt(jsonEncode(payload));
    _sendRaw({'type': 'encrypted', 'room': _roomId, 'blob': blob});
  }

  void _setState(SignalingState s) {
    _state = s;
    notifyListeners();
  }

  void _onError(dynamic error) {
    debugPrint('[SignalingService] WebSocket error: $error');
    _setState(SignalingState.error);
  }

  void _onDone() {
    debugPrint('[SignalingService] WebSocket closed');
    _setState(SignalingState.disconnected);
  }
}
