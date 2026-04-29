# 🔐 Encrypted Phone

A point-to-point encrypted voice call app built with Flutter and WebRTC.

## Security Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         ENCRYPTION LAYERS                                    │
├─────────────────────────────────────────────────────────────────────────────┤
│  Transport   │  WSS (TLS 1.3)   │  Protects wire between client and relay   │
├─────────────────────────────────────────────────────────────────────────────┤
│  Signaling   │  X25519 + AES-   │  Relay server sees only opaque blobs;     │
│  E2E         │  256-GCM         │  cannot read SDP/ICE even if compromised  │
├─────────────────────────────────────────────────────────────────────────────┤
│  Media E2E   │  DTLS-SRTP       │  WebRTC mandatory; audio stream encrypted │
│              │  (WebRTC)        │  end-to-end, never decrypted at relay     │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Key Exchange Protocol

1. **Alice** generates X25519 key pair → publishes public key via signaling.
2. **Bob** generates X25519 key pair → publishes public key via signaling.
3. Both compute the same **ECDH shared secret** (`X25519(alicePriv, bobPub) == X25519(bobPriv, alicePub)`).
4. Shared secret passed through **HKDF-SHA256** → 256-bit AES key.
5. All subsequent signaling messages encrypted with **AES-256-GCM** (authenticated encryption, random nonces).

### MITM Protection

Users can tap the security badge on the call screen to reveal their **key fingerprint** (first 8 bytes of their public key as hex). Reading this aloud to the other party and having them verify it confirms no relay-based man-in-the-middle attack.

---

## Project Structure

```
encrypted_phone/
├── lib/
│   ├── main.dart                    # App entry point, provider setup
│   ├── services/
│   │   ├── crypto_service.dart      # X25519 + AES-256-GCM
│   │   ├── signaling_service.dart   # WebSocket signaling + encryption
│   │   └── webrtc_service.dart      # WebRTC peer connection + audio
│   └── screens/
│       ├── home_screen.dart         # Room ID entry
│       └── call_screen.dart         # In-call UI
├── server/
│   ├── server.js                    # Node.js blind relay (ws package)
│   └── package.json
├── android_permissions.xml          # AndroidManifest.xml additions
└── pubspec.yaml
```

---

## Quick Start

### 1. Flutter App

```bash
# Install dependencies
flutter pub get

# Run on device
flutter run
```

**Update the server URL in `lib/screens/home_screen.dart`:**
```dart
static const _serverUrl = 'wss://your-relay-server.com/ws';
```

### 2. Relay Server

```bash
cd server
npm install
node server.js
```

The server listens on port `8080` by default. Set `PORT` env var to change it.

### 3. TLS Setup (required for WebRTC)

WebRTC requires a secure context. Use **nginx** or **Caddy** as a reverse proxy:

**Caddy (simplest):**
```
your-domain.com {
    reverse_proxy localhost:8080
}
```
Caddy auto-provisions Let's Encrypt certificates.

**nginx example:**
```nginx
server {
    listen 443 ssl;
    server_name your-domain.com;

    ssl_certificate     /etc/letsencrypt/live/your-domain.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/your-domain.com/privkey.pem;

    location /ws {
        proxy_pass http://localhost:8080;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
    }
}
```

### 4. Android Permissions

Add the contents of `android_permissions.xml` to your `android/app/src/main/AndroidManifest.xml`.

### 5. iOS Permissions

Add to `ios/Runner/Info.plist`:
```xml
<key>NSMicrophoneUsageDescription</key>
<string>Microphone access required for encrypted voice calls.</string>
```

---

## How to Make a Call

1. Person A opens the app, taps **Generate**, shares the room ID with Person B.
2. Both enter the same room ID and tap **Connect to Room**.
3. After the WebSocket connects, key exchange happens automatically.
4. Person A (or B) taps the **green call button** to initiate the WebRTC call.
5. Both parties hear each other. The call is encrypted end-to-end.
6. Tap the security fingerprint to verify the key and confirm no MITM.

---

## Dependencies

| Package | Purpose |
|---------|---------|
| `flutter_webrtc` | WebRTC peer connection, audio capture/playback |
| `web_socket_channel` | WebSocket client for signaling |
| `cryptography` | X25519 ECDH, HKDF, AES-256-GCM |
| `permission_handler` | Microphone permission |
| `provider` | State management |
| `uuid` | Room ID generation |

---

## Threat Model

| Threat | Mitigated? | How |
|--------|-----------|-----|
| Network eavesdropping | ✅ | WSS (TLS) + AES-256-GCM signaling + DTLS-SRTP media |
| Compromised relay server | ✅ | E2E encryption; server only sees opaque blobs |
| MITM at key exchange | ⚠️ | Fingerprint verification (manual, out-of-band) |
| Endpoint compromise | ❌ | Out of scope — OS-level security |
| Metadata (who calls whom) | ❌ | Relay knows room IDs and connection times |

---

## Production Hardening Checklist

- [ ] Add authentication (JWT / PIN) to prevent unauthorized room access
- [ ] Implement certificate pinning in the Flutter app
- [ ] Rate-limit connections on the relay server
- [ ] Add room expiry (auto-delete rooms after inactivity)
- [ ] Use a TURN server for NAT traversal in restricted networks
- [ ] Implement SAS (Short Authentication String) for automated fingerprint verification
- [ ] Add call recording detection warnings
