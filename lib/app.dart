// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';

class PBColors {
  static const background = Color(0xFF080C16);
  static const surface = Color(0xFF111827);
  static const surfaceHigh = Color(0xFF1A2335);
  static const primary = Color(0xFF3D7BFF);
  static const ready = Color(0xFF2ECC71);
  static const standby = Color(0xFFF5A623);
  static const offline = Color(0xFF6B7280);
  static const cross = Color(0xFF7CB2E8);
  static const circle = Color(0xFFFF6A6A);
  static const square = Color(0xFFE59BD6);
  static const triangle = Color(0xFF3FD6B4);
}

class PlayBridgeApp extends StatelessWidget {
  const PlayBridgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: PBColors.primary,
      brightness: Brightness.dark,
    ).copyWith(
      primary: PBColors.primary,
      onPrimary: Colors.white,
      surface: PBColors.surface,
    );
    return MaterialApp(
      title: 'PlayBridge',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: PBColors.background,
        cardTheme: CardThemeData(
          color: PBColors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: PBColors.background,
          elevation: 0,
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: PBColors.surfaceHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
