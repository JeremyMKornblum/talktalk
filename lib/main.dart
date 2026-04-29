import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'services/signaling_service.dart';
import 'services/webrtc_service.dart';
import 'screens/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EncryptedPhoneApp());
}

class EncryptedPhoneApp extends StatelessWidget {
  const EncryptedPhoneApp({super.key});

  @override
  Widget build(BuildContext context) {
    // SignalingService and WebRTCService share a lifetime.
    // WebRTCService depends on SignalingService, so we create both here
    // and wire them together.
    final signalingService = SignalingService();

    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: signalingService),
        ChangeNotifierProvider(
          create: (_) => WebRTCService(signalingService),
        ),
      ],
      child: MaterialApp(
        title: 'Encrypted Phone',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: const ColorScheme.dark(
            primary: Color(0xFF00D4FF),
            surface: Color(0xFF0A0E1A),
          ),
          scaffoldBackgroundColor: const Color(0xFF0A0E1A),
          useMaterial3: true,
        ),
        home: const HomeScreen(),
      ),
    );
  }
}
