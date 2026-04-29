import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/crypto_service.dart';
import '../services/signaling_service.dart';
import '../services/webrtc_service.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({super.key});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  Timer? _callTimer;
  int _elapsedSeconds = 0;
  String? _localFingerprint;
  bool _showFingerprint = false;

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.95, end: 1.05)
        .animate(CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut));

    _loadFingerprints();
  }

  Future<void> _loadFingerprints() async {
    final crypto = CryptoService();
    final local = await crypto.localFingerprint();
    setState(() => _localFingerprint = local);
  }

  void _startCallTimer() {
    _callTimer?.cancel();
    _elapsedSeconds = 0;
    _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _elapsedSeconds++);
    });
  }

  String get _formattedDuration {
    final m = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _callTimer?.cancel();
    super.dispose();
  }

  Future<void> _startCall(WebRTCService webrtc) async {
    await webrtc.startCall();
    _startCallTimer();
  }

  Future<void> _hangup(WebRTCService webrtc) async {
    _callTimer?.cancel();
    await webrtc.hangup();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<SignalingService, WebRTCService>(
      builder: (context, signaling, webrtc, _) {
        final e2eReady = signaling.state != SignalingState.disconnected;

        if (webrtc.isInCall && _callTimer == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _startCallTimer());
        }

        return Scaffold(
          backgroundColor: const Color(0xFF0A0E1A),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  // Top bar
                  _TopBar(
                    signalingState: signaling.state,
                    onClose: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(height: 40),

                  // Status indicator
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Avatar / pulse animation
                        ScaleTransition(
                          scale: webrtc.isInCall ? _pulseAnimation : const AlwaysStoppedAnimation(1.0),
                          child: _Avatar(isActive: webrtc.isInCall),
                        ),
                        const SizedBox(height: 32),

                        // Call status text
                        _StatusText(
                          signalingState: signaling.state,
                          isInCall: webrtc.isInCall,
                          duration: webrtc.isInCall ? _formattedDuration : null,
                        ),
                        const SizedBox(height: 48),

                        // E2E security indicator
                        _SecurityIndicator(
                          isReady: e2eReady,
                          showFingerprint: _showFingerprint,
                          localFingerprint: _localFingerprint,
                          onToggle: () => setState(() => _showFingerprint = !_showFingerprint),
                        ),
                      ],
                    ),
                  ),

                  // Controls
                  if (webrtc.isInCall) ...[
                    _CallControls(
                      isMuted: webrtc.isMuted,
                      isSpeakerOn: webrtc.isSpeakerOn,
                      onMute: webrtc.toggleMute,
                      onSpeaker: webrtc.toggleSpeaker,
                      onHangup: () => _hangup(webrtc),
                    ),
                  ] else ...[
                    _WaitingControls(
                      signalingState: signaling.state,
                      onCall: () => _startCall(webrtc),
                    ),
                  ],
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ──────────────────────────────────────────────────────────────────────────────

class _TopBar extends StatelessWidget {
  final SignalingState signalingState;
  final VoidCallback onClose;
  const _TopBar({required this.signalingState, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: onClose,
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          color: Colors.white60,
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.07),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_rounded,
                size: 12,
                color: signalingState == SignalingState.connected ||
                        signalingState == SignalingState.inCall
                    ? const Color(0xFF00FF88)
                    : Colors.orange,
              ),
              const SizedBox(width: 6),
              Text(
                'E2E Encrypted',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.7),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Avatar extends StatelessWidget {
  final bool isActive;
  const _Avatar({required this.isActive});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 140,
      height: 140,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withOpacity(0.06),
        border: Border.all(
          color: isActive
              ? const Color(0xFF00D4FF).withOpacity(0.6)
              : Colors.white.withOpacity(0.12),
          width: 2,
        ),
        boxShadow: isActive
            ? [
                BoxShadow(
                  color: const Color(0xFF00D4FF).withOpacity(0.2),
                  blurRadius: 40,
                  spreadRadius: 10,
                ),
              ]
            : null,
      ),
      child: Icon(
        Icons.person_rounded,
        size: 70,
        color: Colors.white.withOpacity(0.3),
      ),
    );
  }
}

class _StatusText extends StatelessWidget {
  final SignalingState signalingState;
  final bool isInCall;
  final String? duration;

  const _StatusText({
    required this.signalingState,
    required this.isInCall,
    this.duration,
  });

  @override
  Widget build(BuildContext context) {
    String title;
    String subtitle;

    if (isInCall) {
      title = duration ?? '00:00';
      subtitle = 'Encrypted call active';
    } else {
      switch (signalingState) {
        case SignalingState.connecting:
          title = 'Connecting...';
          subtitle = 'Establishing secure channel';
        case SignalingState.connected:
          title = 'Waiting for peer';
          subtitle = 'Share the room ID to invite someone';
        case SignalingState.inCall:
          title = 'Incoming call';
          subtitle = 'Someone has joined the room';
        case SignalingState.error:
          title = 'Connection error';
          subtitle = 'Check server address and try again';
        default:
          title = 'Disconnected';
          subtitle = '';
      }
    }

    return Column(
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 32,
            fontWeight: FontWeight.w300,
            letterSpacing: -0.5,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: TextStyle(
            color: Colors.white.withOpacity(0.45),
            fontSize: 14,
          ),
        ),
      ],
    );
  }
}

class _SecurityIndicator extends StatelessWidget {
  final bool isReady;
  final bool showFingerprint;
  final String? localFingerprint;
  final VoidCallback onToggle;

  const _SecurityIndicator({
    required this.isReady,
    required this.showFingerprint,
    required this.localFingerprint,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onToggle,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isReady
                ? const Color(0xFF00FF88).withOpacity(0.3)
                : Colors.white.withOpacity(0.08),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isReady ? Icons.verified_user_rounded : Icons.security_rounded,
                  size: 16,
                  color: isReady ? const Color(0xFF00FF88) : Colors.white38,
                ),
                const SizedBox(width: 8),
                Text(
                  isReady
                      ? 'Secure channel established'
                      : 'Waiting for key exchange...',
                  style: TextStyle(
                    color: isReady ? const Color(0xFF00FF88) : Colors.white38,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
                Icon(
                  showFingerprint
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: Colors.white30,
                  size: 18,
                ),
              ],
            ),
            if (showFingerprint && localFingerprint != null) ...[
              const SizedBox(height: 12),
              const Divider(color: Colors.white10, height: 1),
              const SizedBox(height: 12),
              Text(
                'YOUR FINGERPRINT',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.4),
                  fontSize: 10,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                localFingerprint!,
                style: const TextStyle(
                  color: Color(0xFF00D4FF),
                  fontSize: 15,
                  fontFamily: 'monospace',
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Read this to your contact to verify no man-in-the-middle.',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.3),
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CallControls extends StatelessWidget {
  final bool isMuted;
  final bool isSpeakerOn;
  final VoidCallback onMute;
  final VoidCallback onSpeaker;
  final VoidCallback onHangup;

  const _CallControls({
    required this.isMuted,
    required this.isSpeakerOn,
    required this.onMute,
    required this.onSpeaker,
    required this.onHangup,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _ControlButton(
          icon: isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
          label: isMuted ? 'Unmute' : 'Mute',
          active: isMuted,
          onTap: onMute,
        ),
        const SizedBox(width: 20),
        _HangupButton(onTap: onHangup),
        const SizedBox(width: 20),
        _ControlButton(
          icon: isSpeakerOn ? Icons.volume_up_rounded : Icons.volume_down_rounded,
          label: isSpeakerOn ? 'Speaker' : 'Earpiece',
          active: isSpeakerOn,
          onTap: onSpeaker,
        ),
      ],
    );
  }
}

class _WaitingControls extends StatelessWidget {
  final SignalingState signalingState;
  final VoidCallback onCall;

  const _WaitingControls({
    required this.signalingState,
    required this.onCall,
  });

  @override
  Widget build(BuildContext context) {
    final canCall = signalingState == SignalingState.connected ||
        signalingState == SignalingState.inCall;

    return Center(
      child: GestureDetector(
        onTap: canCall ? onCall : null,
        child: Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: canCall
                ? const Color(0xFF00FF88)
                : Colors.white.withOpacity(0.1),
            boxShadow: canCall
                ? [
                    BoxShadow(
                      color: const Color(0xFF00FF88).withOpacity(0.4),
                      blurRadius: 20,
                      spreadRadius: 4,
                    ),
                  ]
                : null,
          ),
          child: Icon(
            Icons.call_rounded,
            color: canCall ? const Color(0xFF0A0E1A) : Colors.white30,
            size: 36,
          ),
        ),
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ControlButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active
                  ? Colors.white.withOpacity(0.15)
                  : Colors.white.withOpacity(0.07),
            ),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withOpacity(0.5),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _HangupButton extends StatelessWidget {
  final VoidCallback onTap;
  const _HangupButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFFFF3B3B),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFFF3B3B).withOpacity(0.4),
                  blurRadius: 20,
                  spreadRadius: 4,
                ),
              ],
            ),
            child: const Icon(
              Icons.call_end_rounded,
              color: Colors.white,
              size: 30,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'End',
            style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 11),
          ),
        ],
      ),
    );
  }
}
