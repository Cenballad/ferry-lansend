import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_prefs.dart';
import '../core/discovery.dart';
import '../core/net_links.dart';
import '../core/receiver.dart';
import '../core/sender.dart';
import 'crash.dart';
import 'theme.dart';

/// 弹出一个"某某想发给你"的确认框。
///
/// 关键点：这个组件挂在 App 根部而不是接收页上，因为请求可能在任何页面到达。
/// 用户可能正在看照片、正在发送，甚至刚退回首页。
class PeerRequestGate extends StatefulWidget {
  const PeerRequestGate({super.key, required this.child});

  final Widget child;

  @override
  State<PeerRequestGate> createState() => _PeerRequestGateState();
}

class _PeerRequestGateState extends State<PeerRequestGate> {
  StreamSubscription<ReceiveState>? _sub;
  PendingRequest? _shown;
  Timer? _fallback;

  @override
  void initState() {
    super.initState();
    _sub = ReceiveEngine.instance.stream.listen((state) {
      final pending = state.pending;
      if (pending == null) return;
      if (identical(pending, _shown)) return;
      _shown = pending;
      // 等当前帧结束再弹，避免在 build 期间 push 路由。
      //
      // 光用 addPostFrameCallback 不够：**它只在下一帧被渲染时才执行**。
      // 某些平台上页面静止时（没有动画、没有 setState）引擎不产帧，回调会一直挂着，
      // 表现就是"弹窗迟迟不出现，碰一下屏幕才冒出来"，最后被 30 秒超时自动拒绝。
      // 所以这里主动请求一帧，再用定时器兜一层。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _fallback?.cancel();
        _show(pending);
      });
      WidgetsBinding.instance.scheduleFrame();
      _fallback?.cancel();
      _fallback = Timer(const Duration(milliseconds: 300), () {
        if (mounted && identical(_shown, pending)) _show(pending);
      });
    });
  }

  @override
  void dispose() {
    _fallback?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _show(PendingRequest pending) async {
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        // 不许用返回键蒙混过去，必须给个明确答复。
        canPop: false,
        child: _RequestDialog(pending: pending),
      ),
    );
    pending.resolve(accepted ?? false);
    _shown = null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RequestDialog extends StatelessWidget {
  const _RequestDialog({required this.pending});

  final PendingRequest pending;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppTheme.cardDark
          : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rSheet),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: AppTheme.s24),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppTheme.rSmall),
                  ),
                  child: Icon(Icons.download_rounded, color: scheme.primary, size: 22),
                ),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: Text(
                    '${pending.senderName} 想发给你',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s16),
            Text(
              '${pending.fileCount} 个文件 · 约 ${formatSize(pending.totalBytes)}',
              style: const TextStyle(fontSize: AppTheme.tLabel, color: AppTheme.inkMuted),
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              '来自 ${pending.host} · 同一 Wi-Fi',
              style: const TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.inkMuted),
            ),
            const SizedBox(height: AppTheme.s24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('拒绝'),
                  ),
                ),
                const SizedBox(width: AppTheme.s12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('接受'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

// ---------------------------------------------------------------------------
// 设备列表（嵌在发送页里）
// ---------------------------------------------------------------------------

/// 自动发现附近"开启了「可被发现」"的设备。
///
/// 找不到时给出扫码出口：很多路由器会拦广播，硬等没有意义。
class NearbyDevices extends StatefulWidget {
  const NearbyDevices({
    super.key,
    required this.onPick,
    required this.onScan,
    this.enabled = true,
  });

  final void Function(DiscoveredPeer peer) onPick;
  final VoidCallback onScan;

  /// 正在传输时置 false，避免误触。
  final bool enabled;

  @override
  State<NearbyDevices> createState() => _NearbyDevicesState();
}

class _NearbyDevicesState extends State<NearbyDevices> {
  final _discovery = PeerDiscovery();
  List<DiscoveredPeer> _peers = const [];
  LastPeer? _lastPeer;
  bool _started = false;
  bool _gaveUp = false;
  Timer? _giveUpTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (_started) return;
    _started = true;

    // 把当前子网告诉发现器，让它能发定向广播。
    try {
      final snap = await LinkSnapshot.scan();
      _discovery.setLink(snap);
    } on Object catch (e) {
      CrashLog.instance.record(e, StackTrace.current, context: '读取网络快照');
    }

    await _discovery.start();
    _discovery.peers.listen((list) {
      if (!mounted) return;
      setState(() {
        _peers = list;
        if (list.isNotEmpty) _gaveUp = false;
      });
    });

    // 6 秒还看不到任何设备，就把"扫码"当成主选项推出来，
    // 而不是让用户盯着一个永远转不完的圈。
    _giveUpTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && _peers.isEmpty) setState(() => _gaveUp = true);
    });

    _loadLastPeer();
  }

  /// 读取"上次连过的设备"。读不到就静静隐藏，不打扰用户。
  Future<void> _loadLastPeer() async {
    try {
      final peer = await AppPrefs(SendEngine.instance.dirs).lastPeer();
      if (mounted && peer != null) setState(() => _lastPeer = peer);
    } on Object {
      // 偏好还没初始化好（例如测试环境），忽略。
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
              '填对方手机上显示的 IP，可带端口（默认 47821）。',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.text,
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
        const SnackBar(content: Text('IP 格式不对，示例：192.168.1.23 或 192.168.1.23:47821')),
      );
      return;
    }
    widget.onPick(DiscoveredPeer(
      name: target.$1,
      host: target.$1,
      port: target.$2,
      fingerprint: '',
      lastSeen: DateTime.now(),
    ));
  }

  @override
  void dispose() {
    _giveUpTimer?.cancel();
    _discovery.dispose();
    super.dispose();
  }

  /// 发现失败时的两条退路：连回上次那台、手动填 IP。
  ///
  /// 这两条是"发现不灵也能用"的兜底——广播被路由器或 ROM 掐掉时，
  /// 用户可以完全不依赖自动发现。
  Widget _fallbackActions() {
    final last = _lastPeer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (last != null) ...[
          const SizedBox(height: AppTheme.s8),
          OutlinedButton.icon(
            onPressed: widget.enabled
                ? () => widget.onPick(DiscoveredPeer(
                      name: last.name,
                      host: last.host,
                      port: last.port,
                      fingerprint: '',
                      lastSeen: DateTime.now(),
                    ))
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;

    if (_peers.isEmpty) {
      return SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: _gaveUp
                      ? Icon(Icons.wifi_off_rounded,
                          size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant)
                      : const CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: AppTheme.s12),
                Text(
                  _gaveUp ? '没发现附近设备' : '正在寻找附近设备…',
                  // 卡片标题用 Headline 档（17pt/600），原来 13pt 太弱，
                  // 整张卡看起来像一段说明文字而不是一个状态。
                  style: const TextStyle(fontSize: AppTheme.tBody, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              // 门槛是「可被发现」开着，不是"停在接收页"：
              // 接收引擎在应用启动时就起来了，停在哪个页面都能被搜到。
              //
              // 扫描中只留一句最关键的；超时后再补"重开开关"的补救办法，
              // 否则一直挂着三行长文，用户反而不知道先做什么。
              _gaveUp
                  ? '请确认对方已开启「可被发现」，且与本机在同一网络。'
                      '仍搜不到时，可请对方重新开启一次该开关。'
                  : '让对方开启「可被发现」，并连接同一个网络。',
              // 说明文字走 Footnote 档（13pt），和标题拉开层级，
              // 也不再随正文字号一起放大。
              style: text.bodySmall?.copyWith(
                fontSize: AppTheme.tLabel,
                height: 1.5,
                color: AppTheme.inkMuted,
              ),
            ),
            if (_gaveUp) ...[
              const SizedBox(height: AppTheme.s12),
              OutlinedButton.icon(
                onPressed: widget.onScan,
                icon: const Icon(Icons.qr_code_scanner, size: 18),
                label: const Text('改用扫码'),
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
              Text(
                '附近的设备',
                style: const TextStyle(fontSize: AppTheme.tLabel, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                '${_peers.length}',
                style: const TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.inkMuted),
              ),
            ],
          ),
        ),
        // 广播有偶发的"卡住"：接收端重开一次开关就能被搜到。
        // 这句提示比让用户自己猜要省事得多。
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: AppTheme.s8),
          child: Text(
            '若长时间未发现设备，可请对方重新开启一次「可被发现」',
            style: const TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.inkMuted),
          ),
        ),
        for (final peer in _peers)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),            child: SurfaceCard(
              padding: const EdgeInsets.all(AppTheme.s12),
              onTap: widget.enabled ? () => widget.onPick(peer) : null,
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppTheme.rSmall),
                    ),
                    child: Icon(Icons.smartphone,
                        size: 20, color: Theme.of(context).colorScheme.primary),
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
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${peer.host} · 待接收',
                          style: const TextStyle(
                            fontSize: AppTheme.tCaption,
                            color: AppTheme.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 20),
                ],
              ),
            ),
          ),
        _fallbackActions(),
        TextButton.icon(
          onPressed: widget.onScan,
          icon: const Icon(Icons.qr_code_scanner, size: 16),
          label: const Text('改用扫码'),
        ),
      ],
    );
  }
}
