import 'dart:async';

import 'package:flutter/material.dart';

import '../core/discovery.dart';
import '../core/net_links.dart';
import '../core/receiver.dart';
import '../core/tray_bridge.dart';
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

  @override
  void initState() {
    super.initState();
    _sub = ReceiveEngine.instance.stream.listen((state) {
      final pending = state.pending;
      if (pending == null) return;
      if (identical(pending, _shown)) return;
      _shown = pending;
      // 这里**不能**等 addPostFrameCallback。
      //
      // 窗口藏在托盘时 Flutter 不再产帧，post-frame 回调就永远不会触发，
      // 弹窗也就永远不出现。用户看到的现象是"电脑端要等几十秒才弹"，
      // 那几十秒其实是在等他手动点托盘图标把窗口叫出来。
      // 所以直接进 _show，让第一步就把窗口显示出来（显示之后帧才会恢复）。
      unawaited(_show(pending));
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _show(PendingRequest pending) async {
    if (!mounted) return;

    // 先把窗口叫到前台。
    //
    // 用户选的策略是"收到请求直接弹窗"，但窗口可能正藏在托盘里——
    // 只弹对话框而窗口还藏着的话，会出现"有弹窗但看不见窗口"的怪状态。
    // 所以顺序是：先 show + focus，再弹确认框。
    //
    // 而且这一步本身就是"解冻"渲染的关键：窗口隐藏时 Flutter 不产帧，
    // 放在它之前的任何等帧操作都会卡死。
    await TrayBridge.instance.showWindow();

    if (!mounted) return;
    // 等一帧再 push 路由，避免在布局过程中改路由栈；
    // 但不能死等——万一这一帧没来（窗口刚恢复、还没开始绘制），
    // 200ms 兜底也要把弹窗弹出来。
    await Future.any<void>([
      WidgetsBinding.instance.endOfFrame,
      Future<void>.delayed(const Duration(milliseconds: 200)),
    ]);

    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        // 不许用返回键蒙混过去，必须给个明确答复。
        canPop: false,
        child: PeerRequestDialog(pending: pending),
      ),
    );
    pending.resolve(accepted ?? false);
    _shown = null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 接收确认弹窗。
///
/// 公开是为了能在测试里直接构造它并断言尺寸——回归背景见类内注释。
class PeerRequestDialog extends StatelessWidget {
  const PeerRequestDialog({super.key, required this.pending});

  final PendingRequest pending;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // Dialog 的外框宽度由 insetPadding 决定，子节点的宽度改不了它。
    // 所以要按当前窗口宽度反算出两侧留白，让弹窗正好 400 宽。
    // 窗口很窄时退回一个最小留白，避免算出负数。
    const dialogWidth = 400.0;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final sideInset = ((viewportWidth - dialogWidth) / 2).clamp(16.0, 4000.0);

    return Dialog(
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? AppTheme.cardDark
          : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rSheet),
      ),
      insetPadding: EdgeInsets.symmetric(
        horizontal: sideInset,
        vertical: AppTheme.s24,
      ),
      // 再给子节点一个确定宽度。
      //
      // Dialog 传给子节点的是"最大到屏幕宽"的宽松约束，而下面那行按钮用了
      // Expanded——Expanded 没有内在宽度，会把 Row 撑到约束允许的最大值。
      child: SizedBox(
        key: const Key('peer-request-card'),
        width: dialogWidth,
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
                    style: const TextStyle(fontSize: AppTheme.tTitle, fontWeight: AppTheme.wStrong),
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
              // 与上一行同为元信息，字号必须一致。
              // 13 和 12 只差 1px，相邻两行看起来会是一粗一细。
              style: const TextStyle(fontSize: AppTheme.tLabel, color: AppTheme.inkMuted),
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
  }

  @override
  void dispose() {
    _giveUpTimer?.cancel();
    _discovery.dispose();
    super.dispose();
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
                  style: const TextStyle(fontSize: AppTheme.tLabel, fontWeight: AppTheme.wStrong),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              // 门槛是「可被发现」开着，不是"停在接收页"：
              // 接收引擎在应用启动时就起来了，停在哪个页面都能被搜到。
              _gaveUp
                  ? '没发现附近设备。请确认对方已开启「可被发现」，并且与本机连接同一个网络。'
                  : '对方需开启「可被发现」，并与本机连接同一个网络',
              style: text.bodySmall,
            ),
            if (_gaveUp) ...[
              const SizedBox(height: AppTheme.s6),
              Text(
                '仍无法连接时，可改用扫码配对。',
                style: theme.textTheme.labelSmall,
              ),
            ],
            if (_gaveUp) ...[
              const SizedBox(height: AppTheme.s12),
              OutlinedButton.icon(
                onPressed: widget.onScan,
                icon: const Icon(Icons.qr_code_scanner, size: 18),
                label: const Text('改用扫码'),
              ),
            ],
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
                style: const TextStyle(fontSize: AppTheme.tLabel, fontWeight: AppTheme.wStrong),
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                '${_peers.length}',
                style: const TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.inkMuted),
              ),
            ],
          ),
        ),
        for (final peer in _peers)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),
            child: SurfaceCard(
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
                          style: const TextStyle(fontSize: AppTheme.tBody, fontWeight: AppTheme.wStrong),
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
        TextButton.icon(
          onPressed: widget.onScan,
          icon: const Icon(Icons.qr_code_scanner, size: 16),
          label: const Text('改用扫码'),
        ),
      ],
    );
  }
}
