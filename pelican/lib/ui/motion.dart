import 'package:flutter/material.dart';

/// 统一的动效参数与三件套：按压缩放、入场淡入、页面转场。
///
/// 为什么集中在一处：Apple 的"手感"来自**一致的时长与曲线**，
/// 各处各写一套 `Duration(milliseconds: 200)` 会让界面显得零碎。
/// 同时这里统一处理"减少动态效果"系统开关（HIG 要求尊重它）。
class Motion {
  const Motion._();

  /// 按压反馈：足够快，感觉是"立刻响应"。
  static const Duration press = Duration(milliseconds: 110);

  /// 常规过渡（展开、位移、透明度）。
  static const Duration standard = Duration(milliseconds: 220);

  /// 强调过渡（页面转场）。
  static const Duration emphatic = Duration(milliseconds: 320);

  /// 统一的减速曲线：起步快、收尾稳，比 linear 自然。
  static const Curve curve = Curves.easeOutCubic;

  /// 系统是否要求减少动态效果。
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// 可按压的包裹层：按下缩到 0.97，松开弹回。
///
/// 用 [Listener] 而不是 GestureDetector：不参与手势竞技场，
/// 不会抢走内部 InkWell / 按钮的点击。
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;
  final bool enabled;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _down = false;

  void _set(bool v) {
    if (!mounted || _down == v) return;
    setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = Motion.reduced(context);
    final active = widget.enabled && !reduce;
    return Listener(
      onPointerDown: active ? (_) => _set(true) : null,
      onPointerUp: active ? (_) => _set(false) : null,
      onPointerCancel: active ? (_) => _set(false) : null,
      child: AnimatedScale(
        scale: _down && active ? 0.97 : 1.0,
        duration: Motion.press,
        curve: Motion.curve,
        child: widget.child,
      ),
    );
  }
}

/// 入场淡入 + 轻微上移，可按 index 做错峰。
///
/// 列表一次性刷出十几个元素时，错峰比"整块闪现"更容易让人看懂顺序。
class FadeSlideIn extends StatelessWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
  });

  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    final delay = (index.clamp(0, 8)) * 40;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.standard + Duration(milliseconds: delay),
      curve: Interval(
        delay <= 0 ? 0 : delay / (Motion.standard.inMilliseconds + delay),
        1,
        curve: Motion.curve,
      ),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 10), child: child),
      ),
      child: child,
    );
  }
}

/// 页面转场：淡入 + 2% 上移，比 Material 默认的"从右侧滑入"更轻。
Route<T> fadeThroughRoute<T>(WidgetBuilder builder) {
  return PageRouteBuilder<T>(
    transitionDuration: Motion.emphatic,
    reverseTransitionDuration: Motion.standard,
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, animation, _, child) {
      if (Motion.reduced(context)) return child;
      final curved = CurvedAnimation(parent: animation, curve: Motion.curve);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.02),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}
