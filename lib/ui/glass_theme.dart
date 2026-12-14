import 'package:material_ui/material_ui.dart';

class PolyVoiceTheme {
  static const Color deepNight = Color(0xFF0A101E);
  static const Color slateIndigo = Color(0xFF131D36);
  static const Color tealGlow = Color(0xFF2DD4BF);
  static const Color cyanAccent = Color(0xFF38BDF8);
  static const Color softViolet = Color(0xFF818CF8);
  static const Color coralAlert = Color(0xFFFB7185);
  static const Color amberWarn = Color(0xFFFBBF24);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFFCBD5E1);
  static const Color textMuted = Color(0xFF94A3B8);

  static ThemeData buildTheme() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: deepNight,
      colorScheme: const ColorScheme.dark(
        primary: cyanAccent,
        secondary: tealGlow,
        surface: slateIndigo,
        error: coralAlert,
        onPrimary: deepNight,
        onSecondary: deepNight,
        onSurface: textPrimary,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xEE18243E),
        contentTextStyle: const TextStyle(color: textPrimary, fontSize: 14),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
      ),
    );
  }
}

/// Soft ambient mesh backdrop that gives frosted glass cards depth while
/// preserving high contrast for text in LTR and RTL scripts.
class PolyVoiceGlassBackdrop extends StatelessWidget {
  const PolyVoiceGlassBackdrop({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF090F1D),
                Color(0xFF0F1B33),
                Color(0xFF0B1526),
              ],
            ),
          ),
        ),
        Positioned(
          top: -120,
          left: -80,
          child: _AmbientGlowOrb(
            size: 340,
            color: PolyVoiceTheme.cyanAccent.withValues(alpha: 0.18),
          ),
        ),
        Positioned(
          top: 180,
          right: -110,
          child: _AmbientGlowOrb(
            size: 320,
            color: PolyVoiceTheme.softViolet.withValues(alpha: 0.16),
          ),
        ),
        Positioned(
          bottom: -140,
          left: 40,
          child: _AmbientGlowOrb(
            size: 360,
            color: PolyVoiceTheme.tealGlow.withValues(alpha: 0.14),
          ),
        ),
        child,
      ],
    );
  }
}

class _AmbientGlowOrb extends StatelessWidget {
  const _AmbientGlowOrb({
    required this.size,
    required this.color,
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color,
              color.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    );
  }
}
