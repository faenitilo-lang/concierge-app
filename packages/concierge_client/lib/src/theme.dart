import 'package:flutter/material.dart';

/// The CONCIERGE look: ink and ivory, a quiet gold accent, generous space. Dark and light.
class Palette {
  static const ink = Color(0xFF0E0E10);
  static const ink2 = Color(0xFF18181B);
  static const line = Color(0xFF2A2A2E);
  static const ivory = Color(0xFFF6F3EC);
  static const ivory2 = Color(0xFFEDE8DC);
  static const muted = Color(0xFF8A8780);
  static const gold = Color(0xFFB8975A);
  static const danger = Color(0xFFC0503F);
  static const ok = Color(0xFF4E8B5F);
}

ThemeData conciergeTheme({Brightness brightness = Brightness.dark}) {
  final dark = brightness == Brightness.dark;
  final bg = dark ? Palette.ink : Palette.ivory;
  final fg = dark ? Palette.ivory : Palette.ink;
  final surface = dark ? Palette.ink2 : Colors.white;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: fg,
    onPrimary: bg,
    secondary: Palette.gold,
    onSecondary: Palette.ink,
    error: Palette.danger,
    onError: Colors.white,
    surface: surface,
    onSurface: fg,
    surfaceContainerHighest: dark ? Palette.line : Palette.ivory2,
    outline: dark ? Palette.line : const Color(0xFFD8D2C4),
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, scaffoldBackgroundColor: bg);
  final text = base.textTheme.apply(bodyColor: fg, displayColor: fg);
  return base.copyWith(
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(fontFamily: 'serif', fontWeight: FontWeight.w500, letterSpacing: 0.2),
      headlineSmall: text.headlineSmall?.copyWith(fontFamily: 'serif', fontWeight: FontWeight.w500),
      titleLarge: text.titleLarge?.copyWith(fontFamily: 'serif', fontWeight: FontWeight.w500),
    ),
    appBarTheme: AppBarTheme(backgroundColor: bg, foregroundColor: fg, elevation: 0, scrolledUnderElevation: 0,
        centerTitle: false, titleTextStyle: text.titleLarge?.copyWith(fontFamily: 'serif')),
    cardTheme: CardThemeData(color: surface, elevation: 0, margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: scheme.outline))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.3))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48),
        foregroundColor: fg, side: BorderSide(color: scheme.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: scheme.outline)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: scheme.outline))),
    chipTheme: base.chipTheme.copyWith(shape: const StadiumBorder(), side: BorderSide(color: scheme.outline)),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: bg, indicatorColor: dark ? Palette.line : Palette.ivory2),
    dividerTheme: DividerThemeData(color: scheme.outline, space: 1),
  );
}
