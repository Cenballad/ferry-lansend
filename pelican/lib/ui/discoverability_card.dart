import 'package:flutter/material.dart';

import '../core/discoverability.dart';
import 'theme.dart';

/// 首页的「可被发现」开关。
///
/// 语义要写清楚，否则用户会以为"关了就不能收文件"：
///   * 关掉只影响**自动搜索**（对方扫不到你）；
///   * **扫码配对照常可用**，因为那条路走 TCP，跟 UDP 探测无关。
///
/// 另外它是**默认关**的：用户主动打开才对外可见，这是隐私上的默认值选择。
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

  Future<void> _toggle(bool value) async {
    await widget.controller.setEnabled(value);
  }

  /// 时间胶囊的定位锚点。
  ///
  /// 菜单要贴着它弹出来，所以得知道它在屏幕上的位置。
  final _chipKey = GlobalKey();

  /// 弹出档位菜单。
  ///
  /// 用 [showMenu] 锚定到时间胶囊下方，而不是底部抽屉：
  /// 抽屉从屏幕底部升起，视线要从"我点的那个胶囊"跳到最下面再跳回来；
  /// 贴着控件弹出更符合"这是我点出来的"这个直觉，也更省一次视觉搜索。
  Future<void> _pickAutoOff() async {
    final chip = _chipKey.currentContext?.findRenderObject() as RenderBox?;
    if (chip == null) return;

    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final topLeft = chip.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight =
        chip.localToGlobal(chip.size.bottomRight(Offset.zero), ancestor: overlay);

    final picked = await showMenu<AutoOffOption>(
      context: context,
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        bottomRight.dy + 6,
        overlay.size.width - bottomRight.dx,
        0,
      ),
      // 菜单至少和胶囊一样宽。
      //
      // 这样它正好压在胶囊正下方（左右留白对称 → 宽度相同 → 居中），
      // 选中项的文字与胶囊上的文字落在同一条竖线上。
      constraints: BoxConstraints(
        minWidth: chip.size.width,
        maxWidth: 280,
      ),
      items: [
        for (final option in AutoOffOption.values)
          PopupMenuItem<AutoOffOption>(
            value: option,
            height: 44,
            // 内边距收成对称的 8：默认的 16 会让文字整体偏右，
            // 三档时长左右不齐，看起来就是"没居中"。
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8),
            child: Center(
              child: Text(
                option.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppTheme.tBody,
                  // 选中项靠颜色 + 字重区分，不再放单选圆点：
                  // 圆点只能放左边，会把文字整排推右。
                  fontWeight: option == widget.controller.autoOff
                      ? FontWeight.w600
                      : FontWeight.w400,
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
    final on = c.enabled;
    final responding = c.isResponding;

    return SurfaceCard(
      // 这张卡是"设置项"，分量应当比「发送 / 接收」轻。
      // 内边距、图标、开关、行距都比别处紧，也顺带让首页更容易一屏放下。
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
              const Expanded(
                child: Text(
                  '可被发现',
                  style: TextStyle(
                    fontSize: AppTheme.tLabel,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _CompactSwitch(value: on, onChanged: _toggle),
            ],
          ),
          const SizedBox(height: 2),
          // 状态说明：让用户随时知道自己在不在"雷达"上。
          Text(
            _statusText(c),
            style: TextStyle(
              fontSize: AppTheme.tCaption,
              height: 1.35,
              color: responding ? AppTheme.success : AppTheme.inkFaint,
            ),
          ),
          if (on) ...[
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
                // 档位选择：15 分钟 / 30 分钟 / 永久开启
                GestureDetector(
                  onTap: _pickAutoOff,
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
                            fontWeight: FontWeight.w600,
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
              ],
            ),
          ],
          const SizedBox(height: AppTheme.s12),
          // 明确告诉用户"关掉不影响扫码"，否则会误以为关了就不能收。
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
                  '但仍可通过扫码或配对码连接。',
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
    if (!c.appInForeground) return '应用在后台 · 暂时搜不到你，回前台自动恢复';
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
/// 卡片里会把整卡撑大。这里等比缩到约 40x24，点击区域仍然保留。
class _CompactSwitch extends StatelessWidget {
  const _CompactSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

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
