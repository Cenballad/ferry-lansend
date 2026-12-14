import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/diagnostics.dart';
import '../core/discoverability.dart';
import '../core/net_links.dart';
import 'crash.dart';
import 'discoverability_card.dart';
import 'motion.dart';
import 'receive_page.dart';
import 'send_page.dart';
import 'system_bars.dart';
import 'privacy_page.dart';
import 'theme.dart';

/// 应用外壳：单一页面 + 常驻错误条。
///
/// 原本这里有「互传 / 时光」两个底部标签。时光（接收历史）删掉之后只剩
/// 一个功能，底栏没有任何切换价值，反而白占 58px 高度——所以整块去掉，
/// 首页直接铺满。
class ShellPage extends StatefulWidget {
  const ShellPage({super.key});

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  @override
  Widget build(BuildContext context) {
    SystemBars.apply(context);
    return Scaffold(
      body: Column(
        children: [
          // 错误条自己会消耗状态栏区域，避免被顶栏遮挡。
          const CrashBanner(),
          const Expanded(child: _HomeTab()),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 首页：发送 / 接收 两个入口
// ---------------------------------------------------------------------------
class _HomeTab extends StatelessWidget {
  const _HomeTab();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.gutter,
          AppTheme.s16,
          AppTheme.gutter,
          AppTheme.s32,
        ),
        children: [
          const BrandLogo(),
          const SizedBox(height: AppTheme.s24),
          // 发送 / 接收合并成一张分组卡、中间一条分隔线。
          // 这两个入口是同一层级的二选一，拆成两张卡会让人以为它们属于两类东西；
          // 分组列表也是 Apple 在「设置」类界面里的默认做法。
          const _ActionGroup(),
          const SizedBox(height: AppTheme.s24),
          const _EnvStrip(),
          const SizedBox(height: AppTheme.s12),
          // 「可被发现」开关。放在网络状态下面：先确认自己在网里，
          // 再决定要不要对外可见。
          if (Discoverability.instance != null)
            DiscoverabilityCard(controller: Discoverability.instance!),
          if (Discoverability.instance != null)
            const SizedBox(height: AppTheme.s12),
          const _NetworkGuideCard(),
          const SizedBox(height: AppTheme.s20),
          // 版本号 + 隐私政策入口。政策单独占一行点按区，
          // 应用市场审核会找"应用内能否访问隐私政策"，别只放在网页上。
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'v1.0',
                  style: TextStyle(fontSize: 11, color: AppTheme.inkFaint),
                ),
                const SizedBox(width: AppTheme.s8),
                InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.s4),
                  onTap: () {
                    Navigator.of(context).push<void>(
                      fadeThroughRoute((_) => const PrivacyPage()),
                    );
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppTheme.s4,
                      vertical: AppTheme.s4,
                    ),
                    child: Text(
                      '隐私政策',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.inkMuted,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 首页左上角的品牌标识（图标 + 名称）。
///
/// 抽成公开组件是为了能被测试直接构造并采样像素。
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // 只用 ClipRRect 做圆角，**不要外面再套一层带 Border 的 Container**。
            //
            // 之前的写法是 Container(border: Border.all(...), clipBehavior: antiAlias)
            // 包着 BoxFit.cover 的图：描边向内占掉 1px，图片又铺满整个盒子，
            // 圆角处抗锯齿的半透明像素和浅色描边混色，四周就显出一圈偏暗的轮廓
            // ——用户看到的就是"logo 有四条黑边"。
            ClipRRect(
              borderRadius: BorderRadius.circular(AppTheme.rSmall + 2),
              child: Image.asset(
                'assets/app_icon.png',
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.high,
              ),
            ),
            const SizedBox(width: AppTheme.s12),
            Text(
              'Ferry',
              style: text.displaySmall?.copyWith(
                fontSize: AppTheme.tHero,
                fontWeight: FontWeight.w700,
                letterSpacing: -1.0,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.s8),
        Text(
          '两台手机，同一网络，原样直传',
          style: text.bodySmall?.copyWith(color: AppTheme.inkMuted),
        ),
      ],
    );
  }
}

/// 发送 / 接收合成的一张分组卡。
class _ActionGroup extends StatelessWidget {
  const _ActionGroup();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _ActionRow(
            icon: Icons.arrow_upward_rounded,
            title: '发送',
            subtitle: '选择文件后自动查找附近设备，也可扫码配对',
            tint: scheme.primary,
            onTap: () => Navigator.of(context).push<void>(
              fadeThroughRoute((_) => const SendPage()),
            ),
          ),
          const Divider(height: 1, thickness: 1),
          _ActionRow(
            icon: Icons.arrow_downward_rounded,
            title: '接收',
            subtitle: '开启后对方可自动发现本机，或扫码直接连接',
            tint: AppTheme.success,
            onTap: () => Navigator.of(context).push<void>(
              fadeThroughRoute((_) => const ReceivePage()),
            ),
          ),

        ],
      ),
    );
  }
}

/// 分组卡里的一行：图标 + 标题 + 说明 + 右箭头。
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tint,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color tint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return PressableScale(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.s16,
            vertical: AppTheme.s18,
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppTheme.rMedium),
                ),
                child: Icon(icon, color: tint, size: 23),
              ),
              const SizedBox(width: AppTheme.s16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: AppTheme.tBody,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppTheme.s2),
                    Text(
                      subtitle,
                      style: text.bodySmall?.copyWith(
                        color: muted,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Icon(Icons.chevron_right_rounded, color: muted, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
/// 首页底部的环境提示条：一句话告诉用户"现在能不能用"。
class _EnvStrip extends StatefulWidget {
  const _EnvStrip();

  @override
  State<_EnvStrip> createState() => _EnvStripState();
}

class _EnvStripState extends State<_EnvStrip> with WidgetsBindingObserver {
  DiagnosticsSnapshot? _snap;
  Timer? _poller;
  bool _refreshing = false;

  /// 上次成功扫描到的地址，用来判断"网络真的变了"，避免无谓重建。
  String? _lastAddress;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();

    // 定时兜底：切 Wi-Fi、开热点、DHCP 续租都会换地址，但 Android 不会
    // 主动通知第三方 App。轮询是这里唯一可靠的手段。
    _poller = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted) _refresh(silent: true);
    });
  }

  @override
  void dispose() {
    _poller?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从后台切回来时立刻扫一次，用户不用等下一个轮询周期。
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void didChangeMetrics() {}

  /// [silent] 为 true 时只在地址真的变化后才 setState，避免每 4 秒闪一下。
  Future<void> _refresh({bool silent = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final snap = await Diagnostics.collect();
      if (!mounted) return;
      final addr = snap.selected?.address;
      final changed = addr != _lastAddress;
      if (silent && !changed && _snap != null) {
        return;
      }
      _lastAddress = addr;
      setState(() => _snap = snap);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _manualRefresh() async {
    // 给用户一个立刻的触觉/视觉反馈，否则点完没反应会以为按钮坏了。
    //
    // 必须 await 并且吞掉异常：有的定制 ROM 没有实现 HapticFeedback
    // 这条系统通道，直接调会抛 MissingPluginException —— 不 await 的话它
    // 会作为未捕获异常被 CrashLog 抓走，首页顶上就多一条红条。
    // 触觉反馈只是锦上添花，拿不到就算了。
    try {
      await HapticFeedback.lightImpact();
    } on Object {
      // 忽略：没实现就没实现。
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final snap = _snap;
    if (snap == null) {
      return SurfaceCard(child: Text('正在检查网络环境…', style: text.bodySmall));
    }
    final selected = snap.selected;
    final ok = snap.onLan;
    final color = ok ? AppTheme.success : AppTheme.warning;

    // 只展示一个地址：选中的那个。蜂窝网等不能用于互传的地址不在这里出现，
    // 否则用户会以为"有两个 IP"，进而怀疑传输走错了网卡。
    final headline = selected == null
        ? '没有连上 Wi-Fi'
        : (selected.kind == LinkKind.hotspot ? '正在开热点' : '已在局域网内');
    final detail = selected == null
        ? '连上 Wi-Fi，或让另一台手机开热点'
        : '${selected.kindLabel} · ${selected.address}';

    return SurfaceCard(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => DiagnosticsPage(snapshot: snap)),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: const TextStyle(
                    fontSize: AppTheme.tLabel,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppTheme.s2),
                Text(detail, style: text.bodySmall),
              ],
            ),
          ),
          // 手动刷新：网络切换后不必重启 App。
          IconButton(
            onPressed: _manualRefresh,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            tooltip: '刷新网络地址',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
        ],
      ),
    );
  }
}

/// 诊断页的网络卡片。
///
/// 分两栏：「用于互传」只列选中的那一个，「未采用」列出其余地址并说明原因，
/// 这样用户截图时能一眼看出是不是选错了网卡，而不用猜。
/// 首页底部的「两台手机如何互通」引导。
///
/// 内容固定，与电脑端那张卡保持一致的呈现：序号球统一蓝色，
/// 不做"当前走的是哪一种方式"的高亮。
///
/// 之前这里是会扫网络的：initState 里扫一次 LinkSnapshot，然后把生效的那条
/// 序号球标绿，底部再给一句结论。问题有两个：
///   * 只扫一次、之后不刷新，网络变化后状态就停在旧值；
///   * 出现过「上方写着已在局域网内、下面却说未连接到可用网络」的自相矛盾。
/// 与其做一个不可靠的判断，不如老老实实把两种方式并列说清楚——
/// 用户看一眼网络卡就知道自己在不在网里，不需要这张卡替他说。
class _NetworkGuideCard extends StatelessWidget {
  const _NetworkGuideCard();

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      // 首页要一屏放下，这张卡也收一点。
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.wifi_tethering_rounded,
                  size: 18, color: AppTheme.brandDeep),
              SizedBox(width: AppTheme.s8),
              Text(
                '两台手机如何互通',
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s12),
          const _GuideLine(
            index: '1',
            title: '连同一个 Wi-Fi',
            detail: '两台手机连接同一个路由器发出的 Wi-Fi',
          ),
          const SizedBox(height: AppTheme.s12),
          const _GuideLine(
            index: '2',
            title: '用其中一台开热点',
            detail: '没有 Wi-Fi 时，由一台开热点，另一台连它',
          ),
        ],
      ),
    );
  }
}

/// 引导里的一行。样式与电脑端的对应行一致。
class _GuideLine extends StatelessWidget {
  const _GuideLine({
    required this.index,
    required this.title,
    required this.detail,
  });

  final String index;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppTheme.brandBright,
            shape: BoxShape.circle,
          ),
          child: Text(
            index,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: AppTheme.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: const TextStyle(
                  fontSize: AppTheme.tCaption,
                  height: 1.4,
                  color: AppTheme.inkFaint,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NetworkCard extends StatelessWidget {
  const _NetworkCard({required this.link});

  final LinkSnapshot link;

  @override
  Widget build(BuildContext context) {
    final selected = link.selected;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('网络地址', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: AppTheme.s12),
          if (selected == null)
            const Text(
              '没有可用于互传的地址：没连上 Wi-Fi，或只连了移动数据。',
              style: TextStyle(fontSize: AppTheme.tLabel, color: AppTheme.warning),
            )
          else
            _row(context, selected, highlight: true, note: '互传使用这个地址'),
          if (link.ignored.isNotEmpty) ...[
            const SizedBox(height: AppTheme.s16),
            const Text(
              '未采用',
              style: TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.inkMuted),
            ),
            const SizedBox(height: AppTheme.s8),
            for (final a in link.ignored)
              _row(context, a, highlight: false, note: _reason(a)),
          ],
        ],
      ),
    );
  }

  /// 告诉用户"为什么没选它"，比单纯标灰有用得多。
  static String _reason(LinkAddress a) {
    if (a.kind == LinkKind.cellular) return '移动数据，对方连不到';
    if (a.kind == LinkKind.vpn) return 'VPN 虚拟地址，对端不可达';
    if (!a.isPrivate) return '不是局域网私有地址';
    return '优先级较低';
  }

  Widget _row(BuildContext context, LinkAddress a,
      {required bool highlight, required String note}) {
    return Padding(
      padding: const EdgeInsets.only(top: AppTheme.s4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              highlight ? Icons.check_circle : Icons.remove_circle_outline,
              size: 14,
              color: highlight ? AppTheme.success : AppTheme.inkMuted,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${a.kindLabel} · ${a.address}',
                  style: TextStyle(
                    fontSize: AppTheme.tLabel,
                    fontWeight: highlight ? FontWeight.w600 : FontWeight.w400,
                    color: highlight
                        ? Theme.of(context).colorScheme.onSurface
                        : AppTheme.inkMuted,
                  ),
                ),
                Text(
                  '${a.iface} · $note',
                  style: const TextStyle(fontSize: 10, color: AppTheme.inkMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
// ---------------------------------------------------------------------------
// 诊断页
// ---------------------------------------------------------------------------
class DiagnosticsPage extends StatelessWidget {
  const DiagnosticsPage({super.key, required this.snapshot});

  final DiagnosticsSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('运行环境')),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.gutter),
        children: [
          const Text(
            '截图这一页，开发者就能判断问题出在哪',
            style: TextStyle(fontSize: AppTheme.tLabel, color: AppTheme.inkMuted),
          ),
          const SizedBox(height: AppTheme.s16),
          SurfaceCard(
            child: Column(
              children: [
                _row('系统', '${snapshot.platform} ${snapshot.osVersion}'),
                const Divider(height: AppTheme.s20),
                _row('语言', snapshot.locale),
                const Divider(height: AppTheme.s20),
                _row('主机名', snapshot.hostname),
                const Divider(height: AppTheme.s20),
                _row('CPU 核心', '${snapshot.cpuCores}'),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s12),
          _NetworkCard(link: snapshot.link),
          const SizedBox(height: AppTheme.s12),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('端口 47821', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: AppTheme.s8),
                Row(
                  children: [
                    Icon(
                      snapshot.portFree
                          ? Icons.check_circle_rounded
                          : Icons.cancel_rounded,
                      size: 15,
                      color: snapshot.portFree ? AppTheme.success : AppTheme.danger,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      snapshot.portFree ? '可用' : '不可用',
                      style: TextStyle(
                        fontSize: AppTheme.tLabel,
                        fontWeight: FontWeight.w600,
                        color: snapshot.portFree ? AppTheme.success : AppTheme.danger,
                      ),
                    ),
                  ],
                ),
                if (!snapshot.portFree) ...[
                  const SizedBox(height: AppTheme.s4),
                  Text(
                    snapshot.portError ?? '原因未知',
                    style: const TextStyle(
                      fontSize: AppTheme.tCaption,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String k, String v) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 76,
          child: Text(k,
              style: const TextStyle(
                  fontSize: AppTheme.tLabel, color: AppTheme.inkMuted)),
        ),
        Expanded(
          child: Text(v, style: const TextStyle(fontSize: AppTheme.tLabel)),
        ),
      ],
    );
  }
}



