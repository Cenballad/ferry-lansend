import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/gallery_saver.dart';
import '../core/file_saver.dart';
import '../core/protocol.dart';
import '../core/net_links.dart';
import '../core/receiver.dart';
import 'send_page.dart' show formatBytes;
import 'theme.dart';

/// 接收流程：一进来就开始监听，把二维码亮出来等对方扫。
class ReceivePage extends StatefulWidget {
  const ReceivePage({super.key});

  @override
  State<ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends State<ReceivePage> {
  final _engine = ReceiveEngine.instance;
  StreamSubscription<ReceiveState>? _sub;
  ReceiveState _state = const ReceiveState();

  @override
  void initState() {
    super.initState();
    _state = _engine.state;
    _sub = _engine.stream.listen((s) {
      if (mounted) setState(() => _state = s);
    });
    // 这里不再负责"开始/停止监听"。
    //
    // 监听改由应用级驱动（main.dart 里读设置后启动一次），原因是
    // 用户现在在**首页**也应该能被搜到，而不再要求必须停在接收页。
    // 如果这里还在 dispose 时 stop，就会把整机发现能力一起关掉。
    //
    // 页面只做两件事：显示二维码、显示进度。
  }

  @override
  void dispose() {
    // 只退订状态流；监听归应用级管，这里**不能** stop。
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('接收')),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.gutter,
                  AppTheme.s8,
                  AppTheme.gutter,
                  AppTheme.s24,
                ),
                child: Column(
                  children: [
                    if (_state.current != null)
                      _ReceivingCard(job: _state.current!, peer: _state.peerName)
                    else
                      _QrCard(state: _state),
                    // 引导放在二维码下方：先看到「怎么做」，再决定用哪条路。
                    if (_state.current == null) ...[
                      const SizedBox(height: AppTheme.s12),
                      _NetworkGuide(state: _state),
                    ],
                    if (_state.error != null) ...[
                      const SizedBox(height: AppTheme.s12),
                      SurfaceCard(
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: AppTheme.warning, size: 20),
                            const SizedBox(width: AppTheme.s12),
                            Expanded(
                              child: Text(
                                _state.error!,
                                style: const TextStyle(fontSize: AppTheme.tLabel),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_state.completed.isNotEmpty) ...[
                      const SizedBox(height: AppTheme.s24),
                      _CompletedList(items: _state.completed),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QrCard extends StatelessWidget {
  const _QrCard({required this.state});

  final ReceiveState state;

  @override
  Widget build(BuildContext context) {
    final link = state.pairLink;
    final scheme = Theme.of(context).colorScheme;
    final hasAddress = state.link.selected != null;

    return SurfaceCard(
      borderRadius: AppTheme.rLarge,
      padding: const EdgeInsets.all(AppTheme.s20),
      child: Column(
        children: [
          Text(
            state.isListening ? '等待对方连接' : '正在准备…',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppTheme.s6),
          // 关键在于让用户知道「这台手机现在可以被自动发现」，
          // 否则他会以为必须让对方扫码，或者不知道对方那边能看到什么。
          //
          // 注意：这里必须看网络状态，不能只看 isListening。
          // 端口监听成功 ≠ 对方能找到你——没有可用的局域网地址时，
          // 绿标会给出完全错误的暗示（曾经出现过这个问题）。
          if (state.isListening)
            _DiscoverableBadge(
              discoverable: state.link.selected != null,
            ),
          const SizedBox(height: AppTheme.s20),
          if (link != null)
            Container(
              padding: const EdgeInsets.all(AppTheme.s12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppTheme.rMedium),
              ),
              child: QrImageView(
                data: link,
                size: 208,
                version: QrVersions.auto,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Color(0xFF14161C),
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Color(0xFF14161C),
                ),
              ),
            )
          else
            Container(
              width: 232,
              height: 232,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppTheme.rMedium),
              ),
              child: const CircularProgressIndicator(),
            ),
          const SizedBox(height: AppTheme.s16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: hasAddress ? AppTheme.success : AppTheme.warning,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                hasAddress ? state.primaryAddress : '无可用地址',
                style: TextStyle(
                  fontSize: AppTheme.tMono,
                  fontFamily: 'monospace',
                  color: hasAddress
                      ? null
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          Text(
            '本机名称：${state.deviceName}',
            style: const TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.inkFaint),
          ),
        ],
      ),
    );
  }
}

/// 「本机可被自动发现」的状态徽标。
///
/// 接收方进入这个页面后，发送方那边就能在列表里看到他。这件事对用户是隐形的，
/// 必须显式说明，否则他只会盯着二维码，不知道还有另一条更快的路径。
class _DiscoverableBadge extends StatelessWidget {
  const _DiscoverableBadge({required this.discoverable});

  /// 是否具备被对方发现的条件（已选中一个可用的局域网地址）。
  final bool discoverable;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bg = discoverable
        ? (isDark ? AppTheme.success.withValues(alpha: 0.16) : AppTheme.successSoft)
        : (isDark
            ? AppTheme.warning.withValues(alpha: 0.16)
            : const Color(0xFFFEF3E2));
    final fg = discoverable
        ? (isDark ? const Color(0xFF6EE7A8) : const Color(0xFF0B7A3E))
        : (isDark ? const Color(0xFFF3C77B) : const Color(0xFF9A5B00));
    final dot = discoverable ? AppTheme.success : AppTheme.warning;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s12,
        vertical: AppTheme.s6,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppTheme.s6),
          Text(
            discoverable ? '对方可与本机自动配对' : '当前无法被对方发现',
            style: TextStyle(
              fontSize: AppTheme.tCaption,
              fontWeight: FontWeight.w500,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// 联网方式引导。
///
/// 「局域网」是个技术词，普通用户并不理解它等价于「两台手机连同一个 Wi-Fi 或热点」。
/// 所以这里不用术语，直接列出两种可行做法，并说明当前属于哪一种。
class _NetworkGuide extends StatelessWidget {
  const _NetworkGuide({required this.state});

  final ReceiveState state;

  @override
  Widget build(BuildContext context) {
    final selected = state.link.selected;
    final onWifi = selected?.kind == LinkKind.wifi;
    final onHotspot = selected?.kind == LinkKind.hotspot;
    final connected = selected != null;

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.wifi_tethering_rounded,
                size: 17,
                color: connected
                    ? Theme.of(context).colorScheme.primary
                    : AppTheme.warning,
              ),
              const SizedBox(width: AppTheme.s8),
              const Text(
                '两台手机如何互通',
                style: TextStyle(fontSize: AppTheme.tLabel, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s12),
          _GuideRow(
            index: '1',
            title: '连同一个 Wi-Fi',
            detail: '两台手机连接同一个路由器发出的 Wi-Fi',
            active: onWifi,
          ),
          const SizedBox(height: AppTheme.s8),
          _GuideRow(
            index: '2',
            title: '用其中一台开热点',
            detail: '没有 Wi-Fi 时，由一台开启热点，另一台连接该热点',
            active: onHotspot,
          ),
          const SizedBox(height: AppTheme.s12),
          Row(
            children: [
              Icon(
                connected ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                size: 14,
                color: connected ? AppTheme.success : AppTheme.warning,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  connected
                      ? '当前已满足条件，对方可自动找到本机'
                      : '当前未连接到可用网络，请先完成以上任一方式',
                  style: TextStyle(
                    fontSize: AppTheme.tCaption,
                    height: 1.4,
                    color: connected ? AppTheme.success : AppTheme.warning,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 引导里的一行。已生效的那条会被高亮，让用户知道自己现在走的是哪条路。
class _GuideRow extends StatelessWidget {
  const _GuideRow({
    required this.index,
    required this.title,
    required this.detail,
    required this.active,
  });

  final String index;
  final String title;
  final String detail;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppTheme.success : scheme.outlineVariant,
            shape: BoxShape.circle,
          ),
          child: Text(
            index,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: active ? Colors.white : scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: AppTheme.s8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: FontWeight.w600,
                  color: active ? null : scheme.onSurfaceVariant,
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
class _ReceivingCard extends StatelessWidget {
  const _ReceivingCard({required this.job, required this.peer});

  final IncomingFile job;
  final String peer;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      borderRadius: AppTheme.rLarge,
      padding: const EdgeInsets.all(AppTheme.s20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.downloading_rounded, size: 20),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                child: Text(
                  peer.isEmpty ? '正在接收' : '来自 $peer',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),
          Text(
            job.entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: AppTheme.s8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: job.fraction, minHeight: 8),
          ),
          const SizedBox(height: AppTheme.s8),
          Row(
            children: [
              Text(
                '${formatBytes(job.absoluteReceived)} / ${formatBytes(job.entry.size)}',
                style: const TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.inkMuted),
              ),
              const Spacer(),
              Text(
                '${(job.fraction * 100).toStringAsFixed(0)}%',
                style: const TextStyle(
                  fontSize: AppTheme.tCaption,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 相册分组名，跟 GallerySaver 保持一致。
const albumName = GallerySaver.album;

class _CompletedList extends StatelessWidget {
  const _CompletedList({required this.items});

  final List<GalleryItem> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: AppTheme.s4, bottom: AppTheme.s8),
          child: Text(
            '本次已收到',
            style: TextStyle(fontSize: AppTheme.tLabel, fontWeight: FontWeight.w600),
          ),
        ),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),
            child: SurfaceCard(
              padding: const EdgeInsets.all(AppTheme.s12),
              child: Row(
                children: [
                  Icon(
                    item.inGallery ? Icons.check_circle : Icons.warning_amber_rounded,
                    color: item.inGallery ? AppTheme.success : AppTheme.warning,
                    size: 18,
                  ),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          savedLocationText(
                            kind: kindOf(item.mime, item.name),
                            inGallery: item.inGallery,
                            error: item.galleryError,
                          ),
                          style: TextStyle(
                            fontSize: 11,
                            color: item.inGallery ? AppTheme.success : AppTheme.warning,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Text(
                    formatBytes(item.size),
                    style: const TextStyle(
                      fontSize: AppTheme.tCaption,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
