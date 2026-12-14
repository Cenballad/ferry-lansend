import 'package:flutter/material.dart';

/// Ferry桌面版的视觉规范。
///
/// 与手机端同源（同一套品牌色、同一套圆角语汇），但针对桌面做了三处调整：
///   1. 投影更克制 —— 桌面上大阴影会显得廉价。
///   2. 尺寸更紧凑 —— 桌面的信息密度本来就高于手机。
///   3. 补上悬停态 —— 鼠标用户需要"可点击"的即时反馈，触摸屏不需要。
class AppTheme {
  const AppTheme._();

  // ---- 品牌色（与手机端一致）----
  static const brandDeep = Color(0xFF01579B);
  static const brandBright = Color(0xFF2F7BF6);
  static const accent = Color(0xFF4FC3F7);

  // ---- 底层 ----
  static const bg = Color(0xFFF4F7FC);
  static const bgDark = Color(0xFF0E1013);
  static const card = Color(0xFFFFFFFF);
  static const cardDark = Color(0xFF171A1F);

  /// 卡片/条目的描边色。必须区分深浅两套：
  /// 之前各处写死成浅灰，深色模式下就变成刺眼的白边。
  static const cardBorderLight = Color(0xFFEFF2F8);
  static const cardBorderDark = Color(0xFF2A2F38);

  // ---- 文字 ----
  static const ink = Color(0xFF0F172A);
  static const inkMuted = Color(0xFF667085);
  static const inkFaint = Color(0xFF98A2B3);
  static const inkDark = Color(0xFFF1F3F8);

  // ---- 语义色 ----
  static const success = Color(0xFF12A150);
  static const successSoft = Color(0xFFE7F7EE);
  static const warning = Color(0xFFE08700);
  static const danger = Color(0xFFE5484D);

  // ---- 间距（桌面比手机紧一档）----
  static const s2 = 2.0;
  static const s4 = 4.0;
  static const s6 = 6.0;
  static const s8 = 8.0;
  static const s10 = 10.0;
  static const s12 = 12.0;
  static const s16 = 16.0;
  static const s20 = 20.0;
  static const s24 = 24.0;
  static const s32 = 32.0;
  static const s40 = 40.0;

  static const gutter = 24.0;

  // ---- 圆角 ----
  static const rSmall = 8.0;
  static const rMedium = 12.0;
  static const rLarge = 16.0;
  static const rSheet = 20.0;

  // ---- 字体 ----
  //
  // Windows 上 Flutter 默认给的是 Segoe UI，但它**不含中文字形**，
  // 中文只能靠字体回退逐个去捡系统字体。回退是"哪个字体有这个字就用哪个"，
  // 于是同一句话里可能出现「包」取自宋体、其余取自雅黑的情况，
  // 表现为个别字笔画粗细、结构跟周围不一致 —— 看起来就是"有的字长得怪"。
  //
  // 显式指定雅黑并把它放在最前，让所有中文都走同一套字体，
  // 顺带保证中英文混排时的基线和对齐一致。
  static const fontFamily = 'Microsoft YaHei';

  /// 找不到雅黑时依次退到这些。都基于 Windows 自带的字体，
  /// 不引入任何字体文件，因此不会让安装包变大。
  static const fontFallback = <String>[
    'Microsoft YaHei UI',
    'DengXian',
    'Noto Sans SC',
    'SimHei',
    'SimSun',
  ];

  // ---- 字号 ----
  static const tHero = 32.0;
  // 字号只保留这七档。
  //
  // 之前各页面随手写 11/13/14/15/17/18/19，同一个层级的文字在不同页面
  // 大小不一，整体看起来就是"排版散"。归到一套档位后由这里统一控制。
  static const tDisplay = 24.0;

  /// 页面主标题、区块标题。
  static const tTitle = 17.0;

  /// 卡片标题、状态行。
  static const tSubtitle = 15.0;

  /// 正文、列表项主文字。
  static const tBody = 14.0;

  /// 次级文字、按钮文案。
  static const tLabel = 13.0;

  /// 说明、时间戳。
  static const tCaption = 12.0;

  /// 序号、角标这类极小文字。
  static const tMicro = 11.0;

  // ---- 字重 ----
  //
  // 只有四档，页面里一律引用这里的常量，不要再写字面量。
  // 之前各页面随手写 w500/w600/w700，同一个"文件名"在四个页面里
  // 出现三种字重，看起来就是"粗细不统一"。
  /// 正文、说明文字。
  static const wBody = FontWeight.w400;

  /// 已废弃，等同 [wBody]。
  ///
  /// 之前用它做"次级强调"，但中文在 400/500 之间的差异几乎不可辨，
  /// 反而让相邻文字看起来粗细不匀。统一并入正文档。
  static const wMedium = FontWeight.w400;

  /// 标题、按钮、区块名。
  static const wStrong = FontWeight.w600;

  /// 仅用于数字序号、品牌名这类需要突出的极少数位置。
  static const wHeavy = FontWeight.w700;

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

  static ThemeData build({bool dark = false}) {
    final scheme = ColorScheme(
      brightness: dark ? Brightness.dark : Brightness.light,
      primary: dark ? const Color(0xFF6EA8FF) : brandBright,
      onPrimary: Colors.white,
      primaryContainer: dark ? const Color(0xFF1B2A44) : const Color(0xFFDCE9FC),
      onPrimaryContainer: dark ? const Color(0xFFCFE0FF) : brandDeep,
      secondary: accent,
      onSecondary: const Color(0xFF06263A),
      secondaryContainer: dark ? const Color(0xFF10293B) : const Color(0xFFE1F5FE),
      onSecondaryContainer: dark ? const Color(0xFFB9E6FA) : brandDeep,
      error: danger,
      onError: Colors.white,
      surface: dark ? bgDark : bg,
      onSurface: dark ? inkDark : ink,
      onSurfaceVariant: dark ? inkFaint : inkMuted,
      outline: dark ? const Color(0xFF2A2F38) : const Color(0xFFE3E8F0),
      outlineVariant: dark ? const Color(0xFF22262D) : const Color(0xFFEDF1F7),
    );

    final base = ThemeData(
      useMaterial3: true,
      // 全应用统一字体。不设这一项时中文会按字符回退，导致同一行里混字形。
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark ? bgDark : bg,
      visualDensity: VisualDensity.compact,
    );

    final themed = base.copyWith(
      textTheme: base.textTheme.copyWith(
        displaySmall: TextStyle(
          fontSize: tDisplay,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: dark ? inkDark : ink,
        ),
        titleMedium: TextStyle(
          fontSize: tTitle,
          fontWeight: FontWeight.w600,
          color: dark ? inkDark : ink,
        ),
        // 下面每档都显式写死字重。
        //
        // 之前这几档没写字重，会继承上层的 DefaultTextStyle ——
        // 同样的代码放进 AppBar / Dialog / Card 里会拿到不同的结果，
        // 表现出来就是"同一个位置，换个页面粗细就不一样"。
        bodyMedium: TextStyle(
          fontSize: tBody,
          fontWeight: wBody,
          height: 1.45,
          color: dark ? inkDark : ink,
        ),
        bodySmall: TextStyle(
          fontSize: tLabel,
          fontWeight: wBody,
          height: 1.4,
          color: dark ? inkFaint : inkMuted,
        ),
        labelSmall: TextStyle(
          fontSize: tCaption,
          fontWeight: wBody,
          color: dark ? inkFaint : inkFaint,
        ),
      ),
      // AppBar 之前没配，走的是 Flutter 默认（22px / w400）——
      // 又大又细，和页面里其他标题（17/w600）完全不是一个语汇。
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? bgDark : bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: tTitle,
          fontWeight: wStrong,
          color: dark ? inkDark : ink,
        ),
        iconTheme: IconThemeData(color: dark ? inkDark : ink, size: 18),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 40),
          backgroundColor: brandBright,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rMedium),
          ),
          textStyle: const TextStyle(fontSize: tBody, fontWeight: wStrong),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 40),
          foregroundColor: dark ? inkDark : ink,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(rMedium),
          ),
          side: BorderSide(color: scheme.outline),
          textStyle: const TextStyle(fontSize: tBody, fontWeight: wStrong),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF2A2F38) : const Color(0xFF1B2130),
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: const TextStyle(fontSize: tCaption, color: Colors.white),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
    );

    // 把字体重铺到整套主题上。
    //
    // 只在 ThemeData(fontFamily:) 里指定是不够的：base.textTheme 来自
    // blackRedmond，每条 TextStyle 内部已经写死了 'Segoe UI'，
    // 而 copyWith 覆盖的样式又不会自动带上新字体。
    // apply() 会把 fontFamily/fallback 合并进每一个 TextStyle。
    return themed.copyWith(
      textTheme: themed.textTheme.apply(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
      ),
      primaryTextTheme: themed.primaryTextTheme.apply(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
      ),
      appBarTheme: themed.appBarTheme.copyWith(
        titleTextStyle: themed.appBarTheme.titleTextStyle?.copyWith(
          fontFamily: fontFamily,
          fontFamilyFallback: fontFallback,
        ),
      ),
    );
  }
}

/// 卡片：桌面用更轻的投影，接近"浮起 1px"的观感。
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppTheme.s16),
    this.onTap,
    this.borderRadius,
    this.gradient,
    this.hoverable = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final double? borderRadius;
  final Gradient? gradient;
  final bool hoverable;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius ?? AppTheme.rLarge);

    return _HoverSurface(
      enabled: hoverable && onTap != null,
      isDark: isDark,
      radius: radius,
      child: Container(
        decoration: BoxDecoration(
          color: gradient == null ? (isDark ? AppTheme.cardDark : AppTheme.card) : null,
          gradient: gradient,
          borderRadius: radius,
          border: Border.all(
            color: isDark ? const Color(0xFF24282F) : const Color(0xFFEFF2F8),
          ),
          boxShadow: gradient != null || isDark
              ? null
              : [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.03),
                    blurRadius: 12,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            hoverColor: isDark
                ? Colors.white.withValues(alpha: 0.03)
                : AppTheme.brandBright.withValues(alpha: 0.03),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// 兼容层：手机端组件用的是 SurfaceCard，桌面端主推 Panel。
///
/// 两者外观一致，这里保留旧名字，避免把复制过来的组件再改一遍。
class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppTheme.s16),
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
    return Panel(
      padding: padding,
      onTap: onTap,
      borderRadius: borderRadius,
      gradient: gradient,
      hoverable: onTap != null,
      child: child,
    );
  }
}

/// 悬停时轻微上浮 + 投影加深。桌面用户靠这个判断"哪里能点"。
class _HoverSurface extends StatefulWidget {
  const _HoverSurface({
    required this.child,
    required this.enabled,
    required this.isDark,
    required this.radius,
  });

  final Widget child;
  final bool enabled;
  final bool isDark;
  final BorderRadius radius;

  @override
  State<_HoverSurface> createState() => _HoverSurfaceState();
}

class _HoverSurfaceState extends State<_HoverSurface> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 120),
        offset: _hovering ? const Offset(0, -0.006) : Offset.zero,
        child: widget.child,
      ),
    );
  }
}

/// 主按钮：渐变胶囊，与手机端一致。
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 44,
    this.width,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(height / 2);

    return Semantics(
      button: true,
      label: label,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: enabled ? 1 : 0.45,
        child: SizedBox(
          width: width,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: AppTheme.primaryGradient,
              borderRadius: radius,
              boxShadow: enabled
                  ? [
                      BoxShadow(
                        color: AppTheme.brandBright.withValues(alpha: 0.24),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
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
                splashColor: Colors.white.withValues(alpha: 0.14),
                highlightColor: Colors.white.withValues(alpha: 0.06),
                child: SizedBox(
                  height: height,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, color: Colors.white, size: 17),
                        const SizedBox(width: 7),
                      ],
                      Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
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
      ),
    );
  }
}

/// 次要按钮：白底描边。
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 44,
    this.width,
    this.tone,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final double? width;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = tone ?? scheme.onSurface;
    final radius = BorderRadius.circular(height / 2);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: onPressed == null ? 0.45 : 1,
      child: SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? AppTheme.cardDark : Colors.white,
            borderRadius: radius,
            border: Border.all(color: scheme.outline),
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              hoverColor: scheme.primary.withValues(alpha: 0.04),
              child: SizedBox(
                height: height,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 16, color: fg),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: AppTheme.tLabel,
                        fontWeight: AppTheme.wBody,
                        color: fg,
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
