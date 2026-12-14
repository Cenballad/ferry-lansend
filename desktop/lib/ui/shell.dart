import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/dirs_desktop.dart';
import '../core/discoverability.dart';
import '../core/net_links.dart';
import '../core/prefs.dart';
import 'crash.dart';
import 'discoverability_card.dart';
import 'receive_page.dart';
import 'send_page.dart';
import 'theme.dart';

/// 桌面端主窗口。
///
/// 原本是「左侧竖向栏 + 两个页面」。时光（接收历史）删掉之后只剩一个功能，
/// 左侧 208px 的导航栏就纯粹是白占宽度了，所以整块去掉，改成
/// **顶部品牌条 + 单页内容**：
///   * 品牌标识从竖栏顶部挪到窗口顶部，横向铺开，看着更整体；
///   * 保存路径那块从竖栏底部挪到品牌条右端，位置仍然显眼但不再需要一条竖栏；
///   * 内容区因此能占满整个窗口宽度。
class ShellPage extends StatefulWidget {
  const ShellPage({super.key});

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          // 崩溃条只在自己出问题时出现，正常时完全不可见。
          const CrashBanner(),
          const _TopBar(),
          const Expanded(child: HomeTab()),
        ],
      ),
    );
  }
}

/// 顶部品牌条：左边是标识，右边是保存路径 + 更改路径。
class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF12151A) : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: isDark ? AppTheme.cardBorderDark : const Color(0xFFEDEFF5),
          ),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s20,
            AppTheme.s16,
            AppTheme.s20,
            AppTheme.s16,
          ),
          child: Row(
            children: [
              const _Brand(),
              const SizedBox(width: AppTheme.s16),
              // 用 Expanded 而不是 Spacer + Flexible 的组合。
              //
              // 之前是 Spacer() + Flexible(child: path)：Row 里两个 flex 子项会
              // 平分剩余空间，而 Flexible 是 loose 约束——路径块只用自己的自然
              // 宽度，剩下那一半就空在右侧，看起来像没对齐。
              //
              // 换成单个 Expanded 之后，路径块占满剩余宽度，内部再右对齐，
              // 就能真正贴到窗口右边。
              const Expanded(child: _TopBarPath()),
            ],
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // 用真实应用图标，而不是 Material 内置图标。
        // 之前这里是 Icons.swap_horiz_rounded，和手机端的品牌标识对不上。
        ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Image.asset(
            'assets/app_icon.png',
            width: 36,
            height: 36,
            filterQuality: FilterQuality.high,
          ),
        ),
        const SizedBox(width: AppTheme.s12),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ferry',
              style: TextStyle(
                fontSize: AppTheme.tTitle,
                fontWeight: AppTheme.wHeavy,
                letterSpacing: -0.2,
              ),
            ),
            SizedBox(height: 2),
            Text(
              '桌面版',
              style: TextStyle(fontSize: AppTheme.tMicro, color: AppTheme.inkFaint),
            ),
          ],
        ),
      ],
    );
  }
}

/// 顶部条右端：文件保存路径 + 更改路径。
///
/// 用 StatefulWidget 在 initState 里取一次路径。
/// 之前写成 StatelessWidget + FutureBuilder，future 会在每次 build 时重建，
/// 既浪费又会让路径一直停在"正在读取…"（父级 setState 会不断重置它）。
///
/// 布局从竖排改成横排：原来它挂在 208px 宽的竖栏底部，现在挪到窗口顶部，
/// 横向空间充足，一行就能放下"文件夹图标 + 说明 + 路径 + 按钮"。
class _TopBarPath extends StatefulWidget {
  const _TopBarPath();

  @override
  State<_TopBarPath> createState() => _TopBarPathState();
}

class _TopBarPathState extends State<_TopBarPath> {
  String? _path;
  String? _error;
  bool _hovering = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final path = await DesktopDirs().currentPath();
      if (mounted) setState(() => _path = path);
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// 让用户挑一个新目录。
  ///
  /// 选完立刻生效（引擎持有的 DesktopDirs 通过静态字段共享这个选择），
  /// 并且落盘，下次启动仍然用它。
  Future<void> _changePath() async {
    try {
      final picked = await FilePicker.getDirectoryPath(
        dialogTitle: '选择文件保存位置',
      );
      if (picked == null || picked.isEmpty) return;

      await DesktopDirs().setRoot(picked);
      if (!mounted) return;
      setState(() => _path = picked);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存位置已改为：$picked')),
      );
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('更改失败：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _path ?? (_error == null ? '正在读取…' : _error!);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Row(
        // 外层给了 Expanded，这里要用 max 把宽度撑满，
        // 再用 MainAxisAlignment.end 把内容推到最右边。
        // 之前是 MainAxisSize.min：整块收缩到内容宽度，
        // 于是停在剩余空间的左侧，看着就没对齐。
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          const Icon(Icons.folder_outlined, size: 15, color: AppTheme.inkFaint),
          const SizedBox(width: 6),
          const Text(
            '文件保存路径',
            style: TextStyle(fontSize: AppTheme.tMicro, color: AppTheme.inkFaint),
          ),
          const SizedBox(width: AppTheme.s8),
          // 路径可能很长。这里用 Flexible 让它能收缩并在放不下时省略，
          // 但不会被撑到把按钮挤出窗口。
          Flexible(
            child: Tooltip(
              message: _error ?? text,
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: AppTheme.tMicro,
                  color: _hovering ? AppTheme.inkMuted : AppTheme.inkFaint,
                ),
              ),
            ),
          ),
          const SizedBox(width: AppTheme.s12),
          _ChangePathButton(
            onTap: _path == null ? null : _changePath,
            onHoverChanged: (_) {},
          ),
        ],
      ),
    );
  }
}

/// 「更改路径」小按钮。
///
/// 侧边栏宽度只有 208，用纯文字按钮最省地方；
/// 悬停时给一层浅底，让它看着像能点的东西而不是标签。
class _ChangePathButton extends StatefulWidget {
  const _ChangePathButton({required this.onTap, required this.onHoverChanged});

  final VoidCallback? onTap;
  final ValueChanged<bool> onHoverChanged;

  @override
  State<_ChangePathButton> createState() => _ChangePathButtonState();
}

class _ChangePathButtonState extends State<_ChangePathButton> {
  bool _hovering = false;

  void _setHovering(bool v) {
    setState(() => _hovering = v);
    widget.onHoverChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => _setHovering(true),
      onExit: (_) => _setHovering(false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.s6,
            vertical: 2,
          ),
          decoration: BoxDecoration(
            color: _hovering && enabled
                ? AppTheme.brandBright.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.rSmall),
          ),
          child: Text(
            '更改路径',
            style: TextStyle(
              fontSize: AppTheme.tMicro,
              fontWeight: AppTheme.wStrong,
              color: enabled ? AppTheme.brandBright : AppTheme.inkFaint,
            ),
          ),
        ),
      ),
    );
  }
}

/// 互传首页：发送 / 接收两个入口，外加网络状态。
class HomeTab extends StatelessWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    return _PageFrame(
      title: '互传',
      subtitle: '两台设备连接同一网络后，即可直接传输文件',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _NetworkStrip(),
          const SizedBox(height: AppTheme.s16),
          // 「可被发现」开关。放在网络状态和发送/接收之间：
          // 先确认在网里，再决定要不要对外可见。
          if (Discoverability.instance != null)
            DiscoverabilityCard(controller: Discoverability.instance!),
          if (Discoverability.instance != null)
            const SizedBox(height: AppTheme.s16),
          // 窄窗口下改成上下堆叠。
          //
          // 并排时两张卡片各靠 Expanded 平分宽度；窗口一窄，每张只剩几十像素，
          // 标题就会被挤成一个字一行（看起来像界面崩了）。
          // 560 是"两张卡片并排还能各自横排文字"的下限。
          LayoutBuilder(
            builder: (context, constraints) {
              final send = _EntryCard(
                icon: Icons.arrow_upward_rounded,
                title: '发送',
                subtitle: '选择文件后自动查找附近设备',
                tint: AppTheme.brandBright,
                onTap: () => _open(context, const SendPage()),
              );
              final receive = _EntryCard(
                icon: Icons.arrow_downward_rounded,
                title: '接收',
                subtitle: '开启后对方可发现本机，或扫码连接',
                tint: AppTheme.success,
                onTap: () => _open(context, const ReceivePage()),
              );

              if (constraints.maxWidth < 560) {
                return Column(
                  children: [
                    send,
                    const SizedBox(height: AppTheme.s12),
                    receive,
                  ],
                );
              }
              // 用 IntrinsicHeight 拉平两张卡片的高度。
              //
              // 不能直接给 Row 设 crossAxisAlignment.stretch：外层是 ListView，
              // 高度约束是无界的，stretch 会让子项拿到"无限高度"而直接抛异常。
              // IntrinsicHeight 会先算出内容里的最大高度，再把这个高度给两个孩子，
              // 于是两张卡片等高，也不会要求无界高度。
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: send),
                    const SizedBox(width: AppTheme.s16),
                    Expanded(child: receive),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: AppTheme.s24),
          const _HelpCard(),
          const SizedBox(height: AppTheme.s16),
          const Center(
            child: Text(
              'v1.0',
              style: TextStyle(fontSize: 11, color: AppTheme.inkFaint),
            ),
          ),
        ],
      ),
    );
  }

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }
}

/// 页面外壳：统一标题排版与最大宽度。
///
/// 限制宽度是因为超宽屏下让卡片横向拉满会非常难看，文字行也会长得读不下去。
class _PageFrame extends StatelessWidget {
  const _PageFrame({
    required this.title,
    required this.child,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 用 LayoutBuilder 取实际可用宽度：窗口很窄时（高 DPI 缩放下的常见情况）
    // 不能硬套 940，否则内容会溢出到窗口外。
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth < 940 ? constraints.maxWidth : 940.0;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.gutter,
                AppTheme.s24,
                AppTheme.gutter,
                AppTheme.s24,
              ),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: Theme.of(context).textTheme.displaySmall),
                          if (subtitle != null) ...[
                            const SizedBox(height: AppTheme.s6),
                            Text(subtitle!,
                                style: Theme.of(context).textTheme.bodySmall),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s20),
                child,
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EntryCard extends StatefulWidget {
  const _EntryCard({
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
  State<_EntryCard> createState() => _EntryCardState();
}

class _EntryCardState extends State<_EntryCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.all(AppTheme.s20),
          decoration: BoxDecoration(
            color: isDark ? AppTheme.cardDark : Colors.white,
            borderRadius: BorderRadius.circular(AppTheme.rLarge),
            border: Border.all(
              // 边框必须跟随主题。之前写死成浅灰，深色模式下就成了
              // 一圈刺眼的白边——用户看到的就是"两个莫名其妙的白圈"。
              color: _hovering
                  ? widget.tint.withValues(alpha: 0.45)
                  : (isDark ? AppTheme.cardBorderDark : AppTheme.cardBorderLight),
            ),
            // 深色模式下投影没有意义（黑底黑影看不见），直接不加。
            boxShadow: isDark
                ? null
                : [
                    BoxShadow(
                      color: const Color(0xFF0F172A)
                          .withValues(alpha: _hovering ? 0.07 : 0.03),
                      blurRadius: _hovering ? 18 : 10,
                      offset: Offset(0, _hovering ? 6 : 2),
                    ),
                  ],
          ),
          child: Row(
            // 外层用 stretch 拉平了两张卡片的高度，这里再把内容垂直居中，
            // 免得副标题只有一行的那张卡片，图标孤零零贴着上边缘。
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: widget.tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppTheme.rMedium),
                ),
                child: Icon(widget.icon, size: 22, color: widget.tint),
              ),
              const SizedBox(width: AppTheme.s16),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: AppTheme.tTitle,
                        fontWeight: AppTheme.wStrong,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.subtitle,
                      style: const TextStyle(
                        fontSize: AppTheme.tCaption,
                        height: 1.4,
                        color: AppTheme.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  size: 20, color: AppTheme.inkFaint),
            ],
          ),
        ),
      ),
    );
  }
}

/// 网络状态条：复用与二维码、诊断页同一个数据源。
class _NetworkStrip extends StatefulWidget {
  const _NetworkStrip();

  @override
  State<_NetworkStrip> createState() => _NetworkStripState();
}

class _NetworkStripState extends State<_NetworkStrip> {
  LinkSnapshot _snap = LinkSnapshot.empty;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final s = await LinkSnapshot.scan();
      if (mounted) {
        setState(() {
          _snap = s;
          _loading = false;
        });
      }
    } on Object {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sel = _snap.selected;
    final ok = sel != null;

    return SurfaceCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s16,
        vertical: AppTheme.s12,
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: _loading
                  ? AppTheme.inkFaint
                  : (ok ? AppTheme.success : AppTheme.warning),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _loading
                      ? '正在检测网络…'
                      : (ok ? '已连接到局域网' : '未连接到可用网络'),
                  style: const TextStyle(
                    fontSize: AppTheme.tLabel,
                    fontWeight: AppTheme.wStrong,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _loading
                      ? ''
                      : (ok
                          ? '${sel.kindLabel} · ${sel.address}'
                          : '请先让本机连接 Wi-Fi 或路由器'),
                  style: const TextStyle(
                    fontSize: AppTheme.tCaption,
                    color: AppTheme.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            tooltip: '重新检测',
            color: AppTheme.inkMuted,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// 首页底部的用法说明。
///
/// 桌面上「怎么让两台设备在同一个网里」这个问题比手机更突出：
/// 电脑通常插着网线或连着 Wi-Fi，用户不一定会想到手机也要连同一个。
class _HelpCard extends StatelessWidget {
  const _HelpCard();

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.wifi_tethering_rounded, size: 17, color: AppTheme.brandDeep),
              SizedBox(width: AppTheme.s8),
              Text(
                '两台设备如何互通',
                style: TextStyle(fontSize: AppTheme.tLabel, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),
          const _HelpRow(
            index: '1',
            title: '连接同一个 Wi-Fi',
            detail: '电脑和手机连接同一个路由器发出的 Wi-Fi',
          ),
          const SizedBox(height: AppTheme.s12),
          const _HelpRow(
            index: '2',
            title: '用手机开热点',
            detail: '没有 Wi-Fi 时，由手机开启热点，电脑连接该热点',
          ),
          const SizedBox(height: AppTheme.s12),
          const _HelpRow(
            index: '3',
            title: '用电脑开热点',
            detail: 'Windows 设置 → 网络和 Internet → 移动热点',
          ),
          const SizedBox(height: AppTheme.s16),
          const FirewallTip(),
        ],
      ),
    );
  }
}

/// 防火墙提示条。
///
/// 之前它是常驻的：每次进首页都在卡片底部杵着一条黄色说明，而这段信息
/// 属于「第一次运行看一眼就够」。所以现在改成：没点过就显示，点「知道」
/// 之后不再出现，状态记在 prefs.json 里。
///
/// 单独抽成公开组件（而不是留在 _HelpCard 内）是为了能在测试里直接
/// 构造它，验证的才是真实逻辑，而不是一个仿写的最小例子。
class FirewallTip extends StatefulWidget {
  const FirewallTip({super.key, this.prefsDirOverride});

  /// 测试用：把偏好文件写到指定目录，避免碰用户真实的下载目录。
  /// 生产环境留空即可。
  final String? prefsDirOverride;

  @override
  State<FirewallTip> createState() => _FirewallTipState();
}

class _FirewallTipState extends State<FirewallTip> {
  /// null = 还没读出来。读出来之前不渲染，避免先闪一下再消失。
  bool? _visible;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<DesktopPrefs> _prefs() {
    final dir = widget.prefsDirOverride;
    return dir == null ? DesktopPrefs.load() : DesktopPrefs.loadIn(dir);
  }

  Future<void> _load() async {
    var dismissed = false;
    try {
      dismissed = (await _prefs()).getBool(DesktopPrefs.kFirewallTipDismissed);
    } on Object {
      dismissed = false;
    }
    if (!mounted) return;
    setState(() => _visible = !dismissed);
  }

  Future<void> _dismiss() async {
    // 先让界面立刻收起，写盘放到后面：用户点完不该等 IO。
    setState(() => _visible = false);
    try {
      await (await _prefs()).setBool(DesktopPrefs.kFirewallTipDismissed, true);
    } on Object {
      // 存不下就算了，至少本次会话不会再烦他。
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!(_visible ?? false)) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.s12,
        AppTheme.s10,
        AppTheme.s8,
        AppTheme.s10,
      ),
      decoration: BoxDecoration(
        color: AppTheme.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.info_outline_rounded,
              size: 15,
              color: AppTheme.warning,
            ),
          ),
          const SizedBox(width: AppTheme.s8),
          const Expanded(
            child: Text(
              '首次运行时 Windows 会询问是否允许本应用通过防火墙，请选择「允许」。'
              '若选择了「取消」，附近的设备将无法被发现。',
              style: TextStyle(
                fontSize: AppTheme.tCaption,
                height: 1.5,
                color: AppTheme.warning,
              ),
            ),
          ),
          const SizedBox(width: AppTheme.s8),
          _TipDismissButton(onTap: _dismiss),
        ],
      ),
    );
  }
}

/// 提示条右侧的「知道」。
///
/// 用文字按钮而不是叉号：这里不是「关闭一个意外弹层」，而是「我已经读过、
/// 不用再看了」，明确的按钮文案比一个 ✕ 更不容易被误点。
class _TipDismissButton extends StatefulWidget {
  const _TipDismissButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_TipDismissButton> createState() => _TipDismissButtonState();
}

class _TipDismissButtonState extends State<_TipDismissButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.s10,
            vertical: AppTheme.s4,
          ),
          decoration: BoxDecoration(
            color: AppTheme.warning.withValues(alpha: _hovering ? 0.20 : 0.12),
            borderRadius: BorderRadius.circular(AppTheme.rSmall),
          ),
          child: const Text(
            // 用「知道了」而不是「知道」：中文里"知道了"才是完整的回应，
            // 单说"知道"像半句话，按钮上看着也别扭。
            '知道了',
            style: TextStyle(
              fontSize: AppTheme.tCaption,
              fontWeight: AppTheme.wStrong,
              color: AppTheme.warning,
            ),
          ),
        ),
      ),
    );
  }
}

class _HelpRow extends StatelessWidget {
  const _HelpRow({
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
              fontSize: AppTheme.tMicro,
              fontWeight: AppTheme.wHeavy,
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
                  fontWeight: AppTheme.wStrong,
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
