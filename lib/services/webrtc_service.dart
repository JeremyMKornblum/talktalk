import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'signaling_service.dart';

/// Manages the WebRTC peer connection and local/remote media streams.
///
/// Encryption layers:
///   • Signaling messages: AES-256-GCM (via CryptoService) — see SignalingService
///   • Media streams:      DTLS-SRTP  (mandatory in WebRTC, automatic)
class WebRTCService extends ChangeNotifier {
  final SignalingService _signaling;

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? _remoteStream;

  bool _isMuted = false;
  bool _isSpeakerOn = false;
  bool _isInCall = false;

  bool get isMuted => _isMuted;
  bool get isSpeakerOn => _isSpeakerOn;
  bool get isInCall => _isInCall;
  MediaStream? get localStream => _localStream;
  MediaStream? get remoteStream => _remoteStream;

  final Map<String, dynamic> _rtcConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
    // Force encrypted DTLS (already default, explicit for clarity)
    'sdpSemantics': 'unified-plan',
  };

  final Map<String, dynamic> _mediaConstraints = {
    'audio': {
      'echoCancellation': true,
      'noiseSuppression': true,
      'autoGainControl': true,
    },
    'video': false, // voice only
  };

  WebRTCService(this._signaling) {
    _signaling.onOffer = _handleOffer;
    _signaling.onAnswer = _handleAnswer;
    _signaling.onIceCandidate = _handleIceCandidate;
    _signaling.onCallHangup = hangup;
    _signaling.onPeerLeft = hangup;
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Initiate a call (caller side)
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> startCall() async {
    await _initLocalStream();
    await _createPeerConnection();

    final offer = await _peerConnection!.createOffer({'offerToReceiveAudio': true});
    await _peerConnection!.setLocalDescription(offer);

    await _signaling.sendOffer({
      'type': offer.type,
      'sdp': offer.sdp,
    });

    _isInCall = true;
    notifyListeners();
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Handle incoming offer (callee side)
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> _handleOffer(Map<String, dynamic> msg) async {
    final sdpMap = msg['sdp'] as Map<String, dynamic>;
    final description = RTCSessionDescription(
      sdpMap['sdp'] as String,
      sdpMap['type'] as String,
    );

    await _initLocalStream();
    await _createPeerConnection();
    await _peerConnection!.setRemoteDescription(description);

    final answer = await _peerConnection!.createAnswer();
    await _peerConnection!.setLocalDescription(answer);

    await _signaling.sendAnswer({
      'type': answer.type,
      'sdp': answer.sdp,
    });

    _isInCall = true;
    notifyListeners();
  }

  Future<void> _handleAnswer(Map<String, dynamic> msg) async {
    final sdpMap = msg['sdp'] as Map<String, dynamic>;
    final description = RTCSessionDescription(
      sdpMap['sdp'] as String,
      sdpMap['type'] as String,
    );
    await _peerConnection?.setRemoteDescription(description);
  }

  Future<void> _handleIceCandidate(Map<String, dynamic> msg) async {
    final candidateMap = msg['candidate'] as Map<String, dynamic>;
    final candidate = RTCIceCandidate(
      candidateMap['candidate'] as String,
      candidateMap['sdpMid'] as String?,
      candidateMap['sdpMLineIndex'] as int?,
    );
    await _peerConnection?.addCandidate(candidate);
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Controls
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> toggleMute() async {
    _isMuted = !_isMuted;
    final audioTracks = _localStream?.getAudioTracks() ?? [];
    for (final track in audioTracks) {
      track.enabled = !_isMuted;
    }
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    _isSpeakerOn = !_isSpeakerOn;
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android) {
      await Helper.setSpeakerphoneOn(_isSpeakerOn);
    }
    notifyListeners();
  }

  Future<void> hangup() async {
    await _signaling.sendHangup();
    await _cleanup();
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Internal helpers
  // ──────────────────────────────────────────────────────────────────────────

  Future<void> _initLocalStream() async {
    _localStream = await navigator.mediaDevices.getUserMedia(_mediaConstraints);
  }

  Future<void> _createPeerConnection() async {
    _peerConnection = await createPeerConnection(_rtcConfig);

    // Add local tracks
    final tracks = _localStream?.getTracks() ?? [];
    for (final track in tracks) {
      await _peerConnection!.addTrack(track, _localStream!);
    }

    // Receive remote tracks
    _peerConnection!.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams[0];
        notifyListeners();
      }
    };

    // ICE candidates → signaling (encrypted)
    _peerConnection!.onIceCandidate = (candidate) {
      if (candidate.candidate != null) {
        _signaling.sendIceCandidate({
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        });
      }
    };

    _peerConnection!.onConnectionState = (state) {
      debugPrint('[WebRTC] Connection state: $state');
      notifyListeners();
    };

    _peerConnection!.onIceConnectionState = (state) {
      debugPrint('[WebRTC] ICE state: $state');
    };
  }

  Future<void> _cleanup() async {
    await _peerConnection?.close();
    _peerConnection = null;

    await _localStream?.dispose();
    _localStream = null;
    _remoteStream = null;

    _isMuted = false;
    _isSpeakerOn = false;
    _isInCall = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _cleanup();
    super.dispose();
  }
}
