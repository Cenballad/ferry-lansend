import 'package:flutter/material.dart';

import '../core/discoverability.dart';
import 'theme.dart';

/// 电脑端的「可被发现」开关。
///
/// 语义和手机端一致，但说明文案要额外提一件事：**窗口关掉之后它还在跑**。
/// 用户很容易以为"点了 X 就退了"，如果这时候别人还能搜到他，会显得很意外。
class DiscoverabilityCard extends StatefulWidget {
  const DiscoverabilityCard({super.key, required this.controller});

  final Discoverability controller;

  @override
  State<DiscoverabilityCard> createState() => _DiscoverabilityCardState();
}

class _DiscoverabilityCardState extends State<DiscoverabilityCard> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  /// 关掉开关时先确认一次。
  ///
  /// 用户要求：关闭要提示"关闭之后就无法被扫描到"。
  Future<void> _toggle(bool value) async {
    if (!value) {
      final ok = await _confirmDisable();
      if (ok != true) return;
    }
    await widget.controller.setEnabled(value);
  }

  Future<bool?> _confirmDisable() {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('关闭「可被发现」？'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '关闭后，其他设备将无法自动搜索到你。',
              style: TextStyle(fontSize: AppTheme.tBody, height: 1.5),
            ),
            SizedBox(height: AppTheme.s8),
            Text(
              '你仍然可以通过扫码或配对码连接——'
              '扫码走的是另一条通道，不受这个开关影响。',
              style: TextStyle(
                fontSize: AppTheme.tCaption,
                height: 1.5,
                color: AppTheme.inkMuted,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// 时间胶囊的定位锚点。
  ///
  /// 菜单要贴着它弹出来，所以得知道它在屏幕上的位置。
  final _chipKey = GlobalKey();

  /// 弹出档位菜单。
  ///
  /// 用 [showMenu] 锚定到时间胶囊下方，而不是居中的 [showDialog]：
  /// 居中弹窗会让视线从"我点的那个胶囊"跳到屏幕中央再跳回来，
  /// 贴着控件弹出更符合"这是我点出来的"这个直觉。
  Future<void> _pickAutoOff() async {
    final chip = _chipKey.currentContext?.findRenderObject() as RenderBox?;
    if (chip == null) return;

    // 算出胶囊在屏幕上的矩形，转成 showMenu 要的相对位置。
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final topLeft = chip.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight =
        chip.localToGlobal(chip.size.bottomRight(Offset.zero), ancestor: overlay);

    final picked = await showMenu<AutoOffOption>(
      context: context,
      // 菜单贴着胶囊的**左下角**弹出，左右留白等于胶囊本身的两侧留白。
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        bottomRight.dy + 6,
        overlay.size.width - bottomRight.dx,
        0,
      ),
      // 菜单至少和胶囊一样宽。
      //
      // 这样它正好压在胶囊正下方（左右留白对称 → 宽度相同 → 居中），
      // 选中项的文字与胶囊上的文字落在同一条竖线上，不会一边多出一截。
      constraints: BoxConstraints(
        minWidth: chip.size.width,
        maxWidth: 280,
      ),
      items: [
        for (final option in AutoOffOption.values)
          PopupMenuItem<AutoOffOption>(
            value: option,
            height: 40,
            // 内边距收成对称的 8：默认的 16 会让文字整体偏右，
            // 三档时长左右不齐，看起来就是"没居中"。
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8),
            child: Center(
              child: Text(
                option.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppTheme.tBody,
                  // 选中项靠颜色 + 字重区分，不再放一个单选圆点：
                  // 圆点只能放左边，会把文字整排推右，反而更难对齐。
                  fontWeight: option == widget.controller.autoOff
                      ? AppTheme.wStrong
                      : AppTheme.wBody,
                  color: option == widget.controller.autoOff
                      ? AppTheme.brandBright
                      : null,
                ),
              ),
            ),
          ),
      ],
    );

    if (picked != null) await widget.controller.setAutoOff(picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final responding = c.isResponding;

    return SurfaceCard(
      // 这张卡的分量应当比「发送 / 接收」轻：它是个设置项，不是主功能入口。
      // 所以内边距、开关尺寸、行距都比别处紧。
      padding: const EdgeInsets.all(AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                responding
                    ? Icons.wifi_tethering_rounded
                    : Icons.wifi_tethering_off_rounded,
                size: 15,
                color: responding ? AppTheme.success : AppTheme.inkFaint,
              ),
              const SizedBox(width: AppTheme.s6),
              const Text(
                '可被发现',
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: AppTheme.wStrong,
                ),
              ),
              const Spacer(),
              // 默认 Switch 有 60x40，比一行文字高得多，会把整卡撑起来。
              // 这里收成约 40x24，和文字行高接近。
              _CompactSwitch(
                value: c.enabled,
                onChanged: _toggle,
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            _statusText(c),
            style: TextStyle(
              fontSize: AppTheme.tCaption,
              height: 1.35,
              color: responding ? AppTheme.success : AppTheme.inkFaint,
            ),
          ),
          if (c.enabled) ...[
            const SizedBox(height: AppTheme.s8),
            Row(
              children: [
                const Text(
                  '自动关闭',
                  style: TextStyle(
                    fontSize: AppTheme.tCaption,
                    color: AppTheme.inkMuted,
                  ),
                ),
                const SizedBox(width: AppTheme.s8),
                GestureDetector(
                  onTap: _pickAutoOff,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      // 菜单要锚定到这个胶囊上，所以给它一个可定位的 key。
                      key: _chipKey,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.s12,
                        vertical: AppTheme.s4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.brandBright.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(AppTheme.rSmall),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            c.autoOff.label,
                            style: const TextStyle(
                              fontSize: AppTheme.tCaption,
                              fontWeight: AppTheme.wStrong,
                              color: AppTheme.brandBright,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.expand_more_rounded,
                              size: 16, color: AppTheme.brandBright),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppTheme.s12),
          // 说清两件事：关掉不影响扫码；以及关掉窗口后它还在跑。
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.info_outline_rounded,
                    size: 14, color: AppTheme.inkFaint),
              ),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  '关闭后其他设备将无法自动搜索到你，'
                  '但仍可通过扫码或配对码连接。'
                  '点击窗口的关闭按钮只会最小化到托盘，程序仍在等待接收。',
                  style: TextStyle(
                    fontSize: AppTheme.tCaption,
                    height: 1.4,
                    color: AppTheme.inkFaint,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 状态文案：把"开关开着但实际没在回应"的情况也说清楚。
  static String _statusText(Discoverability c) {
    if (!c.enabled) return '已关闭 · 对方搜不到你，扫码仍可连接';
    final left = c.remaining;
    if (left == null) return '正在被附近设备发现 · 不会自动关闭';
    final m = left.inMinutes;
    final s = left.inSeconds % 60;
    final text = m > 0 ? '$m 分 $s 秒' : '$s 秒';
    return '正在被附近设备发现 · 剩余 $text';
  }
}

/// 收小版的开关。
///
/// Flutter 默认 Switch 是 60x40，比一行正文高得多；放进一张"设置项"性质的
/// 卡片里会把整卡撑大，让它看起来和「发送 / 接收」同等重要。
/// 这里用 Transform.scale 等比缩到约 40x24，并把点击区域补齐，
/// 既收小了视觉体积，又不影响点按。
class _CompactSwitch extends StatelessWidget {
  const _CompactSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// 缩放比例：60 -> 约 40。
  static const _scale = 0.68;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 60 * _scale + 8,
      height: 40 * _scale + 8,
      child: Center(
        child: Transform.scale(
          scale: _scale,
          child: Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: AppTheme.brandBright,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ),
    );
  }
}
