import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Handles all end-to-end encryption for the signaling channel.
///
/// Protocol:
///   1. Each peer generates an X25519 key pair on startup.
///   2. Public keys are exchanged over the (already TLS-secured) signaling channel.
///   3. Both peers derive the same shared secret via ECDH.
///   4. All subsequent signaling messages (SDP offers/answers, ICE candidates)
///      are encrypted with AES-256-GCM using the shared secret.
///   5. The relay server never sees plaintext — it only forwards opaque blobs.
///
/// Note: WebRTC media is separately encrypted via DTLS-SRTP (mandatory in WebRTC).
/// This layer protects the *signaling* exchange from a compromised relay.
class CryptoService {
  static final CryptoService _instance = CryptoService._internal();
  factory CryptoService() => _instance;
  CryptoService._internal();

  final _x25519 = X25519();
  final _aesGcm = AesGcm.with256bits();

  SimpleKeyPair? _keyPair;
  SecretKey? _sharedSecret;
  String? _localPublicKeyBase64;
  bool _sessionReady = false;

  bool get sessionReady => _sessionReady;
  String? get localPublicKeyBase64 => _localPublicKeyBase64;

  /// Generate a fresh X25519 key pair for this session.
  Future<void> generateKeyPair() async {
    _keyPair = await _x25519.newKeyPair();
    final publicKey = await _keyPair!.extractPublicKey();
    _localPublicKeyBase64 = base64Encode(publicKey.bytes);
    _sharedSecret = null;
    _sessionReady = false;
  }

  /// Derive the shared secret from the remote peer's public key.
  /// Must be called before [encrypt] / [decrypt].
  Future<void> deriveSharedSecret(String remotePublicKeyBase64) async {
    if (_keyPair == null) {
      throw StateError('Key pair not generated. Call generateKeyPair() first.');
    }

    final remoteBytes = base64Decode(remotePublicKeyBase64);
    final remotePublicKey = SimplePublicKey(remoteBytes, type: KeyPairType.x25519);

    final sharedSecretBox = await _x25519.sharedSecretKey(
      keyPair: _keyPair!,
      remotePublicKey: remotePublicKey,
    );

    // Derive a 256-bit AES key from the raw shared secret using HKDF
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    _sharedSecret = await hkdf.deriveKey(
      secretKey: sharedSecretBox,
      nonce: utf8.encode('encrypted-phone-v1'),
      info: utf8.encode('aes-256-gcm-signaling'),
    );

    _sessionReady = true;
  }

  /// Encrypt a plaintext string. Returns a JSON-encoded ciphertext envelope.
  Future<String> encrypt(String plaintext) async {
    _assertSessionReady();

    final plaintextBytes = utf8.encode(plaintext);
    final secretBox = await _aesGcm.encrypt(
      plaintextBytes,
      secretKey: _sharedSecret!,
    );

    final envelope = {
      'nonce': base64Encode(secretBox.nonce),
      'ciphertext': base64Encode(secretBox.cipherText),
      'mac': base64Encode(secretBox.mac.bytes),
    };
    return jsonEncode(envelope);
  }

  /// Decrypt a JSON-encoded ciphertext envelope. Returns the original plaintext.
  Future<String> decrypt(String envelopeJson) async {
    _assertSessionReady();

    final envelope = jsonDecode(envelopeJson) as Map<String, dynamic>;
    final nonce = base64Decode(envelope['nonce'] as String);
    final ciphertext = base64Decode(envelope['ciphertext'] as String);
    final macBytes = base64Decode(envelope['mac'] as String);

    final secretBox = SecretBox(
      ciphertext,
      nonce: nonce,
      mac: Mac(macBytes),
    );

    final plaintext = await _aesGcm.decrypt(secretBox, secretKey: _sharedSecret!);
    return utf8.decode(plaintext);
  }

  /// Returns a short hex fingerprint of the local public key for out-of-band
  /// verification (users can read it aloud to confirm no MITM attack).
  Future<String> localFingerprint() async {
    if (_localPublicKeyBase64 == null) return '';
    final bytes = base64Decode(_localPublicKeyBase64!);
    // Take first 8 bytes as fingerprint
    return bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(':');
  }

  /// Returns a short hex fingerprint of the remote peer's public key.
  Future<String> remoteFingerprint(String remotePublicKeyBase64) async {
    final bytes = base64Decode(remotePublicKeyBase64);
    return bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(':');
  }

  void reset() {
    _keyPair = null;
    _sharedSecret = null;
    _localPublicKeyBase64 = null;
    _sessionReady = false;
  }

  void _assertSessionReady() {
    if (!_sessionReady || _sharedSecret == null) {
      throw StateError('Shared secret not established. Exchange public keys first.');
    }
  }
}
