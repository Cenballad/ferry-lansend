import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/device_name.dart';
import '../core/discovery.dart';
import '../core/net_links.dart';
import '../core/prefs.dart';
import '../core/protocol.dart';
import '../core/sender.dart';
import 'file_icon.dart';
import 'theme.dart';

/// 发送页。
///
/// 桌面端的核心差异：**没有摄像头，所以没有扫码入口**。
/// 电脑发文件给手机，唯一可行的路径是自动发现——对方开启「可被发现」后，
/// 电脑这边就能在列表里看到它，点一下即可（停在哪个页面都行）。
class SendPage extends StatefulWidget {
  const SendPage({super.key});

  @override
  State<SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<SendPage> {
  final _engine = SendEngine.instance;
  StreamSubscription<SendState>? _sub;
  SendState _state = const SendState();
  bool _picking = false;

  /// 页面级拖拽高亮：已经有文件时，整页都是追加投放区。
  bool _pageDragging = false;

  @override
  void initState() {
    super.initState();
    _state = _engine.state;
    _sub = _engine.stream.listen((s) {
      if (mounted) setState(() => _state = s);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _pick() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      // 桌面用系统文件管理器，不做任何类型限制。
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择要发送的文件',
        type: FileType.any,
      );
      if (files.isEmpty) return;
      // 显式带上原始名字：不从路径推。Windows 上通常一样，但这样和手机端
      // 共用同一套语义，也挡住选择器返回缓存副本的情况。
      final picked = <PickedFile>[
        for (final f in files)
          if (f.path != null) PickedFile(f.path!, name: f.name),
      ];
      if (picked.isEmpty) return;
      await _engine.addPicked(picked);
    } on Object catch (e) {
      _toast('选择失败：$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// 拖入或选出文件后统一走这里。
  Future<void> _addPicked(List<PickedFile> picked) async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      await _engine.addPicked(picked);
    } on Object catch (e) {
      _toast('添加失败：$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendToPeer(DiscoveredPeer peer) async {
    await _engine.sendToPeer(peer, deviceName: await DeviceName.resolve());
  }

  /// 页面级投放：已经有文件时，继续拖进来的文件追加到队列，不打断当前选择设备的步骤。
  ///
  /// 空状态由 [_EmptyDrop] 自己的投放区负责，这里只处理"已有文件"的情况，
  /// 避免两个 DropTarget 同时收到同一次拖放而导致重复添加。
  Future<void> _onPageDrop(List<PickedFile> picked) async {
    if (picked.isEmpty) return;
    if (_state.isBusy) {
      _toast('正在传输，等这一轮结束后再追加');
      return;
    }
    await _addPicked(picked);
  }

  @override
  Widget build(BuildContext context) {
    final busy = _state.isBusy;

    return Scaffold(
      appBar: AppBar(
        title: const Text('发送'),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          if (_state.items.isNotEmpty && !busy)
            TextButton(onPressed: _engine.clear, child: const Text('清空')),
          const SizedBox(width: AppTheme.s8),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 940),
          child: DropTarget(
            // 页面级投放：空状态和已有文件时都走这里。
            // 之前投放区只挂在空状态那一块上，一有文件就被替换掉，第二次拖动没地方落。
            onDragEntered: (_) => setState(() => _pageDragging = true),
            onDragExited: (_) {
              if (!_pageDragging) return;
              setState(() => _pageDragging = false);
            },
            onDragDone: (detail) {
              setState(() => _pageDragging = false);
              final picked = <PickedFile>[
                for (final f in detail.files) PickedFile(f.path, name: f.name),
              ];
              unawaited(_onPageDrop(picked));
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              margin: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppTheme.rLarge),
                border: Border.all(
                  color: _pageDragging
                      ? AppTheme.brandBright
                      : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.gutter,
                  AppTheme.s8,
                  AppTheme.gutter,
                  AppTheme.s24,
                ),
                children: [
                  if (_state.items.isEmpty)
                    _EmptyDrop(
                      onPick: _pick,
                      picking: _picking,
                      dragging: _pageDragging,
                    )
                  else ...[
                    if (!busy) ...[
                      _AppendHint(dragging: _pageDragging),
                      const SizedBox(height: AppTheme.s12),
                    ],
                    _SummaryCard(state: _state),
                    const SizedBox(height: AppTheme.s16),
                    if (!busy) ...[
                      _DiscoveryPanel(enabled: !busy, onPick: _sendToPeer),
                      const SizedBox(height: AppTheme.s24),
                    ],
                    _FileList(
                      state: _state,
                      onRemove: busy ? null : _engine.removeAt,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: _BottomBar(
        state: _state,
        picking: _picking,
        onPick: _pick,
        onCancel: _engine.cancel,
      ),
    );
  }
}

/// 空状态：一块可点击 / 可拖放的投放区。
///
/// 桌面上不用"大圆盘"那种手机语汇，改成横向的投放区，
/// 更符合桌面软件"把文件拖进来/点这里选"的习惯。
/// 「还能继续拖」的提示条。
///
/// 有文件之后，空状态那块大投放区就被摘要卡替换了；如果不说一句，
/// 用户会以为"只能拖一次"。这里既是提示，也是拖拽时的落点反馈。
class _AppendHint extends StatelessWidget {
  const _AppendHint({required this.dragging});

  final bool dragging;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s16,
        vertical: AppTheme.s12,
      ),
      decoration: BoxDecoration(
        color: dragging
            ? AppTheme.brandBright.withValues(alpha: 0.10)
            : (isDark ? AppTheme.cardDark : Colors.white),
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        border: Border.all(
          color: dragging
              ? AppTheme.brandBright
              : (isDark ? AppTheme.cardBorderDark : const Color(0xFFE3E8F0)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            dragging
                ? Icons.download_rounded
                : Icons.add_circle_outline_rounded,
            size: 18,
            color: AppTheme.brandBright,
          ),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: Text(
              dragging ? '松开即可追加到这一批' : '还有文件？继续拖进来，会追加到这一批',
              style: TextStyle(
                fontSize: AppTheme.tLabel,
                color: dragging ? AppTheme.brandBright : AppTheme.inkMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyDrop extends StatefulWidget {
  const _EmptyDrop({
    required this.onPick,
    required this.picking,
    required this.dragging,
  });

  final VoidCallback onPick;
  final bool picking;

  /// 页面级拖拽中：由外层投放区传入，只影响文案与加号强调。
  final bool dragging;

  @override
  State<_EmptyDrop> createState() => _EmptyDropState();
}

class _EmptyDropState extends State<_EmptyDrop> {
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // 用 SizedBox 明确给出高度。
    //
    // AnimatedContainer 单独放在 ListView 里时，高度约束来自"无界"的滚动方向，
    // 内部 Center + Column 会因为拿不到有限高度而塌陷成零高，
    // 结果是整块内容渲染不出来（界面看起来是空白的）。
    return Padding(
      padding: const EdgeInsets.only(top: AppTheme.s24),
      child: SizedBox(
        height: 300,
        // 底板只是背景，不参与交互。
        //
        // 之前整块区域都挂着 MouseRegion，鼠标一进来整片就泛蓝、描边变亮，
        // 视觉上像是一张大卡片被点亮，压过了真正的入口（加号）。
        // 现在底板固定，只有加号响应悬停。
        child: Container(
          decoration: BoxDecoration(
            // 底色和描边都要跟随主题。之前写死白色，深色模式下
            // 这一大块就成了整个页面唯一刺白的区域。
            color: isDark ? AppTheme.cardDark : Colors.white,
            borderRadius: BorderRadius.circular(AppTheme.rLarge),
            border: Border.all(
              color: isDark ? AppTheme.cardBorderDark : const Color(0xFFE3E8F0),
              width: 1.5,
            ),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PlusPicker(
                  picking: widget.picking,
                  dragging: widget.dragging,
                  onTap: widget.picking ? null : widget.onPick,
                ),
                const SizedBox(height: AppTheme.s20),
                const Text(
                  '选择要发送的文件',
                  style: TextStyle(
                    fontSize: AppTheme.tTitle,
                    fontWeight: AppTheme.wStrong,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: AppTheme.s6),
                const Text(
                  '照片、视频、文档、压缩包等任意类型，原样传输，不压缩',
                  style: TextStyle(
                    fontSize: AppTheme.tLabel,
                    color: AppTheme.inkMuted,
                  ),
                ),
                const SizedBox(height: AppTheme.s12),
                // 这里不再放按钮。
                //
                // 整块区域不再是可点击的入口，能点的只有上面那个加号，
                // 所以提示语必须明确指向它——写着"点击此处"却点不到任何东西，
                // 比没有提示更让人困惑。
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.dragging ? '松开即可发送' : '点击加号选择文件',
                      style: TextStyle(
                        // 用正文档字重：蓝色已经足够表达"可点击"，
                        // 再加粗会比上方的说明文字明显更重，看着不匀。
                        fontSize: AppTheme.tLabel,
                        fontWeight: AppTheme.wBody,
                        color: AppTheme.brandBright,
                      ),
                    ),
                    if (!widget.dragging) ...[
                      const SizedBox(width: AppTheme.s8),
                      const _DragBadge(),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 「可拖拽文件」小标签。
///
/// 明确把"能拖"这件事说出来：只靠文案"点击加号"的话，
/// 用户不会想到还能把文件直接拖进窗口。
class _DragBadge extends StatelessWidget {
  const _DragBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.brandBright.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
      ),
      child: const Text(
        '可拖拽文件',
        style: TextStyle(
          fontSize: AppTheme.tMicro,
          fontWeight: AppTheme.wStrong,
          color: AppTheme.brandBright,
        ),
      ),
    );
  }
}

/// 空状态中间那个圆形加号入口。
///
/// 它是这个页面唯一的可点击区域，所以悬停反馈也只做在它身上：
/// 轻微放大 + 投影加深。底板不再跟着变色，避免"整页在发光"的错觉。
class _PlusPicker extends StatefulWidget {
  const _PlusPicker({
    required this.onTap,
    required this.picking,
    this.dragging = false,
  });

  /// 为 null 表示正在选文件，此时不可点。
  final VoidCallback? onTap;
  final bool picking;

  /// 有文件正悬在投放区上方。和悬停分开传，是因为拖拽时鼠标并不在加号上，
  /// 但仍要给出"这里可以放"的反馈。
  final bool dragging;

  @override
  State<_PlusPicker> createState() => _PlusPickerState();
}

class _PlusPickerState extends State<_PlusPicker> {
  bool _hovering = false;

  bool get _enabled => widget.onTap != null;

  @override
  Widget build(BuildContext context) {
    // 拖拽时优先：把加号放大得更明显一点，表示"松手就放这里"。
    final active = widget.dragging || (_hovering && _enabled);
    final scale = widget.dragging ? 1.08 : (active ? 1.03 : 1.0);

    return MouseRegion(
      cursor: _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          // 只放大一点点：足够被察觉，又不至于让整块布局跟着抖。
          scale: scale,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          child: SizedBox(
            width: 168,
            height: 168,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 外层柔和光晕
                Container(
                  width: 168,
                  height: 168,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        AppTheme.accent.withValues(alpha: active ? 0.30 : 0.20),
                        AppTheme.accent.withValues(alpha: 0.0),
                      ],
                      stops: const [0.62, 1.0],
                    ),
                  ),
                ),
                // 斜向双箭头水印
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: _ArrowWatermarkPainter()),
                  ),
                ),
                // 内层渐变圆盘
                AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 112,
                  height: 112,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: AppTheme.primaryGradient,
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.brandBright.withValues(
                          alpha: active ? 0.42 : 0.28,
                        ),
                        blurRadius: active ? 32 : 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Center(
                    child: widget.picking
                        ? const SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              valueColor: AlwaysStoppedAnimation(Colors.white),
                            ),
                          )
                        : const Icon(
                            Icons.add_rounded,
                            color: Colors.white,
                            size: 44,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 在圆盘外围画两条极淡的斜向箭头，暗示"东西在两端之间流动"。
///
/// 与手机端同一套画法，保证两端观感一致——这是 App 图标里的那个语言。
class _ArrowWatermarkPainter extends CustomPainter {
  const _ArrowWatermarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    // 45° 方向上的单位向量，和 App 图标里的双箭头同向。
    const dx = 0.7071;
    const dy = -0.7071;

    final reach = size.height * 0.48;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 9;

    // 左上那条（亮青）
    paint.color = AppTheme.accent.withValues(alpha: 0.30);
    canvas.drawLine(
      Offset(cx - dx * reach, cy - dy * reach),
      Offset(cx - dx * reach * 0.52, cy - dy * reach * 0.52),
      paint,
    );

    // 右下那条（深藏青）
    paint.color = AppTheme.brandDeep.withValues(alpha: 0.22);
    canvas.drawLine(
      Offset(cx + dx * reach, cy + dy * reach),
      Offset(cx + dx * reach * 0.52, cy + dy * reach * 0.52),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ArrowWatermarkPainter old) => false;
}

/// 附近设备面板。
///
/// 桌面端没有扫码兜底，所以找不到设备时的文案必须把原因说清楚，
/// 而不是像手机端那样给一个"改用扫码"的出口。
class _DiscoveryPanel extends StatefulWidget {
  const _DiscoveryPanel({required this.enabled, required this.onPick});

  final bool enabled;
  final void Function(DiscoveredPeer peer) onPick;

  @override
  State<_DiscoveryPanel> createState() => _DiscoveryPanelState();
}

class _DiscoveryPanelState extends State<_DiscoveryPanel> {
  final _discovery = PeerDiscovery();
  List<DiscoveredPeer> _peers = const [];
  LastPeer? _lastPeer;
  bool _started = false;
  bool _gaveUp = false;
  bool _lanOk = true;
  Timer? _giveUpTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (_started) return;
    _started = true;

    try {
      final snap = await LinkSnapshot.scan();
      _discovery.setLink(snap);
      if (mounted) setState(() => _lanOk = snap.hasPeerAddress);
    } on Object {
      // 网络快照失败不阻断发现流程，只是少一条提示。
    }

    try {
      await _discovery.start();
    } on Object {
      if (mounted) setState(() => _gaveUp = true);
      return;
    }

    _discovery.peers.listen((list) {
      if (!mounted) return;
      setState(() {
        _peers = list;
        if (list.isNotEmpty) _gaveUp = false;
      });
    });

    _giveUpTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && _peers.isEmpty) setState(() => _gaveUp = true);
    });

    _loadLastPeer();
  }

  /// 读「上次的设备」。读不到就隐藏，不打扰用户。
  Future<void> _loadLastPeer() async {
    try {
      final prefs = await DesktopPrefs.load();
      final peer = prefs.lastPeer();
      if (mounted && peer != null) setState(() => _lastPeer = peer);
    } on Object {
      // 偏好读失败不影响发现。
    }
  }

  Future<void> _enterIpManually() async {
    final controller = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('手动输入 IP'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '填对方设备上显示的 IP，可带端口（默认 47821）。',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '192.168.1.23',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || raw == null || raw.isEmpty) return;

    final target = parseHostPort(raw);
    if (target == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('IP 格式不对，示例：192.168.1.23 或 192.168.1.23:47821'),
        ),
      );
      return;
    }
    widget.onPick(
      DiscoveredPeer(
        name: target.$1,
        host: target.$1,
        port: target.$2,
        fingerprint: '',
        lastSeen: DateTime.now(),
      ),
    );
  }

  /// 发现失败时的两条退路：连回上次那台、手动填 IP。
  Widget _fallbackActions() {
    final last = _lastPeer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (last != null) ...[
          const SizedBox(height: AppTheme.s8),
          OutlinedButton.icon(
            onPressed: widget.enabled
                ? () => widget.onPick(
                    DiscoveredPeer(
                      name: last.name,
                      host: last.host,
                      port: last.port,
                      fingerprint: '',
                      lastSeen: DateTime.now(),
                    ),
                  )
                : null,
            icon: const Icon(Icons.history_rounded, size: 18),
            label: Text(
              '上次的设备：${last.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        const SizedBox(height: AppTheme.s8),
        TextButton.icon(
          onPressed: widget.enabled ? _enterIpManually : null,
          icon: const Icon(Icons.lan_outlined, size: 18),
          label: const Text('手动输入 IP'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _giveUpTimer?.cancel();
    _discovery.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_peers.isEmpty) {
      return SurfaceCard(
        padding: const EdgeInsets.all(AppTheme.s20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: _gaveUp
                      ? const Icon(
                          Icons.wifi_off_rounded,
                          size: 16,
                          color: AppTheme.inkFaint,
                        )
                      : const CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: AppTheme.s12),
                Text(
                  _gaveUp ? '未发现可接收的设备' : '正在查找附近设备…',
                  style: const TextStyle(
                    fontSize: AppTheme.tLabel,
                    fontWeight: AppTheme.wStrong,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              // 别再写"停留在接收页"：v0.5.8 起接收端在启动时就开监听，
              // 停留在哪个页面都能被搜到，门槛是对方的「可被发现」开着。
              //
              // 扫描阶段就把"重开开关"的提示给出来：等超时了才说，用户早就以为坏了。
              _gaveUp
                  ? (widget.enabled
                        ? '请确认对方已开启「可被发现」，且与本机连接同一个网络；'
                              '若仍搜不到，可请对方重新开启一次该开关。也可使用扫码连接。'
                        : '')
                  : '对方需开启「可被发现」，并与本机连接同一个网络。'
                        '若长时间未发现设备，可请对方重新开启一次该开关。',
              // 13px 下「需」这类密笔画字（雨字头四点）会粗细不匀，
              // 提到 14px 让短画能压满像素格，整段也更好读。
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: AppTheme.tBody),
            ),
            if (_gaveUp && !_lanOk) ...[
              const SizedBox(height: AppTheme.s12),
              Container(
                padding: const EdgeInsets.all(AppTheme.s12),
                decoration: BoxDecoration(
                  color: AppTheme.warning.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(AppTheme.rSmall),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 15,
                      color: AppTheme.warning,
                    ),
                    SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: Text(
                        '本机当前没有可用的局域网地址。请先连接 Wi-Fi，'
                        '或让手机开启热点后由本机连接。',
                        style: TextStyle(
                          fontSize: AppTheme.tCaption,
                          height: 1.5,
                          color: AppTheme.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_gaveUp) ...[
              const SizedBox(height: AppTheme.s12),
              const Text(
                '若两台设备确实在同一网络下仍无法发现，通常是 Windows 防火墙'
                '拦截了广播。请在防火墙提示中选择「允许」，或到'
                '「Windows 安全中心 → 防火墙和网络保护 → 允许应用通过防火墙」'
                '中为本应用放行。',
                style: TextStyle(
                  fontSize: AppTheme.tCaption,
                  height: 1.5,
                  color: AppTheme.inkMuted,
                ),
              ),
            ],
            _fallbackActions(),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: AppTheme.s8),
          child: Row(
            children: [
              const Text(
                '附近的设备',
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: AppTheme.wStrong,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                '${_peers.length}',
                style: const TextStyle(
                  fontSize: AppTheme.tCaption,
                  color: AppTheme.inkFaint,
                ),
              ),
            ],
          ),
        ),
        // 广播有偶发的"卡住"：接收端重开一次开关就能被搜到。
        // 这句提示比让用户自己猜要省事得多。
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: AppTheme.s8),
          child: Text(
            '若长时间未发现设备，可请对方重新开启一次「可被发现」',
            style: TextStyle(
              fontSize: AppTheme.tCaption,
              color: AppTheme.inkFaint,
            ),
          ),
        ),
        _fallbackActions(),
        for (final peer in _peers)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),
            child: SurfaceCard(
              padding: const EdgeInsets.all(AppTheme.s12),
              onTap: widget.enabled ? () => widget.onPick(peer) : null,
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      gradient: AppTheme.softGradient,
                      borderRadius: BorderRadius.circular(AppTheme.rSmall),
                    ),
                    child: const Icon(
                      Icons.smartphone_rounded,
                      size: 20,
                      color: AppTheme.brandDeep,
                    ),
                  ),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          peer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: AppTheme.tBody,
                            fontWeight: AppTheme.wStrong,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${peer.host} · 等待接收',
                          style: const TextStyle(
                            fontSize: AppTheme.tCaption,
                            color: AppTheme.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.enabled)
                    const Row(
                      children: [
                        Text(
                          '发送',
                          style: TextStyle(
                            fontSize: AppTheme.tLabel,
                            fontWeight: AppTheme.wStrong,
                            color: AppTheme.brandBright,
                          ),
                        ),
                        SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: AppTheme.brandBright,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.state});

  final SendState state;

  @override
  Widget build(BuildContext context) {
    // 分成"还会发"和"已经发过"两组。
    //
    // 直接拿 state.items.length 会把历史记录也算进来，用户看到"3 个文件"
    // 但实际只会发 1 个，数字和他预期对不上。
    final pending = [
      for (final it in state.items)
        if (!it.sentAlready) it,
    ];
    final doneCount = state.items.length - pending.length;
    final total = pending.fold<int>(0, (a, b) => a + b.entry.size);
    final sent = state.sentBytes;
    final sending = state.phase == SendPhase.sending;
    final finished = state.phase == SendPhase.done;

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                finished
                    ? Icons.check_circle_rounded
                    : Icons.folder_open_rounded,
                size: 18,
                color: finished ? AppTheme.success : AppTheme.brandBright,
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                pending.isEmpty && doneCount > 0
                    ? '$doneCount 个文件已发送'
                    : '${pending.length} 个文件 · ${formatBytes(total)}',
                style: const TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: AppTheme.wStrong,
                ),
              ),
              const Spacer(),
              if (sending)
                Text(
                  '${formatBytes(state.bytesPerSecond)}/s',
                  style: const TextStyle(
                    fontSize: AppTheme.tCaption,
                    color: AppTheme.brandBright,
                  ),
                ),
            ],
          ),
          if (sending) ...[
            const SizedBox(height: AppTheme.s12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: total == 0 ? 0 : (sent / total).clamp(0.0, 1.0),
                minHeight: 6,
                // 跟随主题：写死浅灰会让深色模式下的进度槽变成一条亮线。
                backgroundColor: Theme.of(context).colorScheme.outlineVariant,
                valueColor: const AlwaysStoppedAnimation(AppTheme.accent),
              ),
            ),
          ],
          if (state.message != null) ...[
            const SizedBox(height: AppTheme.s12),
            Text(
              state.message!,
              style: TextStyle(
                fontSize: AppTheme.tCaption,
                color:
                    state.phase == SendPhase.failed ||
                        state.phase == SendPhase.denied
                    ? AppTheme.danger
                    : AppTheme.inkMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FileList extends StatelessWidget {
  const _FileList({required this.state, required this.onRemove});

  final SendState state;
  final void Function(int index)? onRemove;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: AppTheme.s8),
          child: Row(
            children: [
              const Text(
                '已选文件',
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: AppTheme.wStrong,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                '${state.items.length}',
                style: const TextStyle(
                  fontSize: AppTheme.tCaption,
                  color: AppTheme.inkFaint,
                ),
              ),
            ],
          ),
        ),
        for (var i = 0; i < state.items.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),
            child: _FileRow(
              item: state.items[i],
              onRemove: onRemove == null ? null : () => onRemove!(i),
            ),
          ),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.item, required this.onRemove});

  final SendItem item;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final entry = item.entry;
    final failed = item.error != null;
    final kind = kindOf(entry.mime, entry.name);

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s12),
      borderRadius: AppTheme.rMedium,
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: AppTheme.softGradient,
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
            ),
            child: Icon(iconForKind(kind), size: 20, color: AppTheme.brandDeep),
          ),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    // 与接收页、历史页的同款文件名保持同一字重。
                    fontSize: AppTheme.tBody,
                    fontWeight: AppTheme.wStrong,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  failed
                      ? item.error!
                      // 已发送的条目明确标出来：它留在列表里只是记录，
                      // 下次点发送不会带上它。
                      : item.sentAlready
                      ? '已发送 · ${formatBytes(entry.size)}'
                      : '${labelForKind(kind)} · ${formatBytes(entry.size)}',
                  style: TextStyle(
                    fontSize: AppTheme.tCaption,
                    color: failed
                        ? AppTheme.danger
                        : (item.sentAlready
                              ? AppTheme.success
                              : AppTheme.inkFaint),
                  ),
                ),
                if (item.sent > 0 && !item.done) ...[
                  const SizedBox(height: AppTheme.s6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: item.fraction,
                      minHeight: 3,
                      // 跟随主题：写死浅灰会让深色模式下的进度槽变成一条亮线。
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .outlineVariant,
                      valueColor: const AlwaysStoppedAnimation(AppTheme.accent),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (item.done)
            const Icon(
              Icons.check_circle_rounded,
              color: AppTheme.success,
              size: 20,
            )
          else if (onRemove != null)
            IconButton(
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded, size: 17),
              tooltip: '移除',
              visualDensity: VisualDensity.compact,
              color: AppTheme.inkFaint,
            ),
        ],
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.state,
    required this.picking,
    required this.onPick,
    required this.onCancel,
  });

  final SendState state;
  final bool picking;
  final VoidCallback onPick;
  final Future<void> Function() onCancel;

  @override
  Widget build(BuildContext context) {
    final busy = state.isBusy;
    final hasFiles = state.items.isNotEmpty;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.gutter,
        AppTheme.s12,
        AppTheme.gutter,
        AppTheme.s16,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF12151A) : Colors.white,
        border: Border(
          // 边框必须跟随主题。
          //
          // 之前写死成 0xFFEDF1F7（浅灰）：深色模式下底栏是深色，
          // 顶上却压着一条亮白的分隔线，很扎眼。
          top: BorderSide(
            color: isDark ? AppTheme.cardBorderDark : const Color(0xFFEDF1F7),
          ),
        ),
      ),
      // 这里不能用 Align 包裹。
      //
      // Align 在 bottomNavigationBar 里会试图撑满所有可用高度，
      // 结果把 body 压成 0 高——ListView 视口高度为 0 时，懒加载机制
      // 一个子项都不会构建，界面看起来就是"只有标题、正文全空"。
      // 改成用 Center 限制高度，让它只占内容所需的空间。
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 940),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (hasFiles && !busy) ...[
                SecondaryButton(
                  label: '添加文件',
                  icon: Icons.add_rounded,
                  width: 120,
                  onPressed: picking ? null : onPick,
                ),
                const SizedBox(width: AppTheme.s12),
              ],
              if (busy)
                SecondaryButton(
                  label: '取消传输',
                  icon: Icons.close_rounded,
                  width: 120,
                  tone: AppTheme.danger,
                  onPressed: () => onCancel(),
                )
              else if (hasFiles)
                const Padding(
                  padding: EdgeInsets.only(right: AppTheme.s8),
                  child: Text(
                    '在上方设备列表中选择接收方',
                    style: TextStyle(
                      fontSize: AppTheme.tCaption,
                      color: AppTheme.inkFaint,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 人眼友好的体积文案。
String formatBytes(num bytes) {
  if (bytes < 1024) return '${bytes.toInt()} B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
