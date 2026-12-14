import 'package:flutter/material.dart';

/// Ferry的视觉规范。
///
/// 设计依据：图标是两个相反方向的对角箭头（亮青 #4FC3F7 / 深藏青 #01579B）。
/// 整个界面从这套配色里取色，而不是让 Material 3 的 fromSeed 自己算——
/// 那个算法会把种子色压暗降饱和，出来的按钮是一种发闷的灰蓝，
/// 是「看起来像原生模板」的最大元凶。
class AppTheme {
  const AppTheme._();

  // ---- 品牌色 ----
  static const brandDeep = Color(0xFF01579B);
  static const brandBright = Color(0xFF1D63D6);
  static const accent = Color(0xFF4FC3F7);

  // ---- 底层 ----
  static const surface = Color(0xFFF4F7FC);
  static const surfaceDark = Color(0xFF0E1013);
  static const card = Color(0xFFFFFFFF);
  static const cardDark = Color(0xFF171A1F);

  // ---- 文字 ----
  static const ink = Color(0xFF0F172A);
  static const inkMuted = Color(0xFF667085);
  static const inkFaint = Color(0xFF6B7280);
  static const inkDark = Color(0xFFF1F3F8);
  static const inkMutedDark = Color(0xFF98A2B3);

  // ---- 语义色 ----
  static const success = Color(0xFF12A150);
  static const successSoft = Color(0xFFE7F7EE);
  static const warning = Color(0xFFE08700);
  static const danger = Color(0xFFE5484D);

  // ---- 间距 ----
  static const s2 = 2.0;
  static const s4 = 4.0;
  static const s6 = 6.0;
  static const s8 = 8.0;
  static const s12 = 12.0;
  static const s16 = 16.0;
  static const s18 = 18.0;
  static const s20 = 20.0;
  static const s24 = 24.0;
  static const s32 = 32.0;
  static const s40 = 40.0;
  static const s56 = 56.0;
  static const gutter = 24.0;

  // ---- 圆角 ----
  static const rSmall = 12.0;
  static const rMedium = 20.0;
  static const rLarge = 26.0;
  static const rSheet = 30.0;

  // ---- 字号 ----
  static const tHero = 34.0;
  static const tDisplay = 28.0;
  static const tTitle = 20.0;
  static const tBody = 17.0;
  static const tLabel = 13.0;
  static const tCaption = 12.0;
  static const tMono = 13.0;

  static const primaryGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [brandBright, brandDeep],
  );

  static const softGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFE8F4FE), Color(0xFFDCE9FC)],
  );

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;

    // 手写 ColorScheme，不走 fromSeed。
    final scheme = ColorScheme(
      brightness: brightness,
      primary: isDark ? const Color(0xFF6EA8FF) : brandBright,
      onPrimary: Colors.white,
      primaryContainer: isDark ? const Color(0xFF1B2A44) : const Color(0xFFDCE9FC),
      onPrimaryContainer: isDark ? const Color(0xFFCFE0FF) : brandDeep,
      secondary: accent,
      onSecondary: const Color(0xFF06263A),
      secondaryContainer: isDark ? const Color(0xFF10293B) : const Color(0xFFE1F5FE),
      onSecondaryContainer: isDark ? const Color(0xFFB9E6FA) : const Color(0xFF01579B),
      error: danger,
      onError: Colors.white,
      surface: isDark ? surfaceDark : surface,
      onSurface: isDark ? inkDark : ink,
      onSurfaceVariant: isDark ? inkMutedDark : inkMuted,
      outline: isDark ? const Color(0xFF2A2F38) : const Color(0xFFE3E8F0),
      outlineVariant: isDark ? const Color(0xFF22262D) : const Color(0xFFEDF1F7),
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? surfaceDark : surface,
      splashFactory: InkSparkle.splashFactory,
    );

    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        displaySmall: TextStyle(
          fontSize: tDisplay,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
          height: 1.2,
          color: isDark ? inkDark : ink,
        ),
        titleMedium: TextStyle(
          fontSize: tTitle,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.3,
          color: isDark ? inkDark : ink,
        ),
        bodyMedium: TextStyle(
          fontSize: tBody,
          height: 1.5,
          color: isDark ? inkDark : ink,
        ),
        bodySmall: TextStyle(
          fontSize: tLabel,
          height: 1.45,
          color: isDark ? inkMutedDark : inkMuted,
        ),
        labelSmall: TextStyle(
          fontSize: tCaption,
          letterSpacing: 0.1,
          color: isDark ? inkMutedDark : inkFaint,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          backgroundColor: brandBright,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rMedium),
          ),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          foregroundColor: isDark ? inkDark : ink,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rMedium),
          ),
          side: BorderSide(color: scheme.outline),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: isDark ? surfaceDark : surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: isDark ? inkDark : ink,
        ),
        iconTheme: IconThemeData(color: isDark ? inkDark : ink, size: 22),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? const Color(0xFF232830) : const Color(0xFF1B2130),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(rSmall),
        ),
        insetPadding: const EdgeInsets.all(s16),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
    );
  }
}

/// 一张浮起来的白卡片。
///
/// 不用 1px 边框——边框会让界面看起来像线框图。改用极淡的投影，
/// 视觉上「离背景有一点点距离」，层次更自然。
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppTheme.s18),
    this.onTap,
    this.borderRadius,
    this.gradient,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final double? borderRadius;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius ?? AppTheme.rLarge);

    return Container(
      decoration: BoxDecoration(
        color: gradient == null ? (isDark ? AppTheme.cardDark : AppTheme.card) : null,
        gradient: gradient,
        borderRadius: radius,
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.045),
                  blurRadius: 24,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// 主按钮：渐变胶囊。全 App 只有这一种「主要动作」样式。
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 56,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(height / 2);

    // 刻意不用「Material 透明 + Ink 画渐变」的组合。
    //
    // 那种写法会在按钮背后留一块半透明圆角色块：Material 是透明的，
    // 但水波纹仍然会画一层底，静止时不明显、按下就露出来，
    // 看起来像「按钮外面还套了个淡蓝方框」。
    // 这里让 DecoratedBox 负责渐变和阴影，Material 只负责水波纹并裁剪到同一圆角。
    return Semantics(
      button: true,
      label: label,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: enabled ? 1 : 0.45,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: AppTheme.primaryGradient,
            borderRadius: radius,
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: AppTheme.brandBright.withValues(alpha: 0.28),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              splashColor: Colors.white.withValues(alpha: 0.16),
              highlightColor: Colors.white.withValues(alpha: 0.08),
              child: SizedBox(
                height: height,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, color: Colors.white, size: 20),
                      const SizedBox(width: AppTheme.s8),
                    ],
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


