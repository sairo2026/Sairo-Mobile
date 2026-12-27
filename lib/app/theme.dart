import 'package:material_ui/material_ui.dart';

/// 사이로 디자인 토큰(웹 Sairo-FE와 같은 값). 새 값은 디자인 확정본을 확인한 뒤에만 추가한다.
class SairoColors {
  const SairoColors._();

  static const Color primary = Color(0xFF3335A6);
  static const Color ink = Color(0xFF111827);
  static const Color ink2 = Color(0xFF3D4959);
  static const Color surface = Color(0xFFF8F9FE);
  static const Color line = Color(0xFFE5E7EB);
  static const Color error = Color(0xFFC81E1E);
  static const Color errorBg = Color(0xFFFEF2F2);
}

ThemeData buildSairoTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: SairoColors.primary,
    primary: SairoColors.primary,
    surface: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: SairoColors.surface,
    textTheme: Typography.blackMountainView.apply(
      bodyColor: SairoColors.ink,
      displayColor: SairoColors.ink,
    ),
  );
}
