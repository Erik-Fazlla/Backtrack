import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_services.dart';
import 'services/app_settings.dart';

/// The instrument look: black with big narrow numbers for the evening, and
/// the same in white for strong sun. Follows the Light / Dark map setting.
///
class Look extends StatelessWidget {
  const Look({super.key, required this.services, required this.child});
  final AppServices services;
  final Widget child;

  static const font = 'RobotoCondensed';

  /// Names on the big buttons.
  static const button =
      TextStyle(fontFamily: font, fontSize: 19, fontWeight: FontWeight.w700);

  /// "All is well", readable on the ground colour.
  static Color good(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF5BE08F)
          : const Color(0xFF0B6B3A);

  static final _light = _theme(dark: false), _dark = _theme(dark: true);
  static ThemeData of({required bool dark}) => dark ? _dark : _light;

  @override
  Widget build(BuildContext context) {
    final settings = services.settings;
    if (settings == null) return Theme(data: _light, child: child);
    return ListenableBuilder(
      listenable: settings,
      builder: (_, child) {
        final dark = settings.mapStyle == MapStyle.dark;
        // Clock and battery readable over what is under them.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
          ),
          child: Theme(data: of(dark: dark), child: child!),
        );
      },
      child: child,
    );
  }

  static ThemeData _theme({required bool dark}) {
    final ground = dark ? Colors.black : const Color(0xFFF3F5F3);
    final card = dark ? const Color(0xFF111413) : Colors.white;
    final ink = dark ? Colors.white : const Color(0xFF0B0E0D);
    final dim = dark ? const Color(0xFFA3ACA8) : const Color(0xFF4D5753);
    final edge = dark ? const Color(0xFF39403D) : const Color(0xFFAAB3AE);
    final accent = dark ? const Color(0xFFFF7A1A) : const Color(0xFFB84A00);
    final onAccent = dark ? Colors.black : Colors.white;
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFFFF6B00),
      brightness: dark ? Brightness.dark : Brightness.light,
    ).copyWith(
      primary: accent,
      onPrimary: onAccent,
      surface: ground,
      onSurface: ink,
      onSurfaceVariant: dim,
      surfaceContainerLowest: card,
      surfaceContainerLow: card,
      surfaceContainer: card,
      surfaceContainerHigh: card,
      surfaceContainerHighest: dark ? const Color(0xFF1B201E) : ground,
      secondaryContainer: accent,
      onSecondaryContainer: onAccent,
      // Warnings look the same, strong red, in both.
      error: const Color(0xFFC81E1E),
      onError: Colors.white,
      primaryContainer: card,
      onPrimaryContainer: ink,
      outline: edge,
      outlineVariant: edge,
      surfaceTint: Colors.transparent,
    );
    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16), side: BorderSide(color: edge));
    const bold = FontWeight.w700;
    final text = Typography.material2021()
        .englishLike
        .apply(
          fontFamily: font,
          fontSizeFactor: 1.1,
          bodyColor: ink,
          displayColor: ink,
        );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      fontFamily: font,
      scaffoldBackgroundColor: ground,
      textTheme: text.copyWith(
        titleLarge: text.titleLarge?.copyWith(fontSize: 24, fontWeight: bold),
        titleMedium: text.titleMedium
            ?.copyWith(fontSize: 20, fontWeight: bold, letterSpacing: 0),
        labelLarge:
            text.labelLarge?.copyWith(fontWeight: bold, letterSpacing: 0),
        bodyMedium: text.bodyMedium?.copyWith(letterSpacing: 0),
        bodyLarge: text.bodyLarge?.copyWith(letterSpacing: 0),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: ground,
        foregroundColor: ink,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(linearTrackColor: edge),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: card,
        selectedColor: accent,
        checkmarkColor: onAccent,
        side: BorderSide(color: edge),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        labelStyle: TextStyle(
          fontFamily: font,
          fontSize: 17,
          fontWeight: bold,
          color: WidgetStateColor.resolveWith((s) =>
              s.contains(WidgetState.selected) ? onAccent : ink),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: card,
        prefixIconColor: dim,
        hintStyle: TextStyle(color: dim),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: edge)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: accent, width: 2)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: card,
        foregroundColor: ink,
        elevation: 2,
        smallSizeConstraints:
            const BoxConstraints.tightFor(width: 52, height: 52),
        shape: shape,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(
              fontFamily: font, fontSize: 18, fontWeight: bold),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          minimumSize: const Size(64, 48),
          side: BorderSide(color: edge),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(
              fontFamily: font, fontSize: 18, fontWeight: bold),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: dark ? Colors.black : Colors.white,
        indicatorColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? accent : dim)),
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
              fontFamily: font,
              fontSize: 15,
              fontWeight: bold,
              color: s.contains(WidgetState.selected) ? accent : dim,
            )),
      ),
    );
  }
}
