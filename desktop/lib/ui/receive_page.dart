import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/device_name.dart';
import '../core/net_links.dart';
import '../core/protocol.dart';
import '../core/receiver.dart';
import 'file_icon.dart';
import 'theme.dart';

/// 接收页。
///
/// 与发送页相反，这里**必须保留二维码**：电脑没有摄像头扫不了别人，
/// 但电脑可以"显示"二维码让手机来扫。这是"手机 → 电脑"方向唯一的入口。
class ReceivePage extends StatefulWidget {
  const ReceivePage({super.key});

  @override
  State<ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends State<ReceivePage> {
  final _engine = ReceiveEngine.instance;
  StreamSubscription<ReceiveState>? _sub;
  ReceiveState _state = const ReceiveState();
  bool _starting = true;

  @override
  void initState() {
    super.initState();
    _state = _engine.state;
    _sub = _engine.stream.listen((s) {
      if (mounted) setState(() => _state = s);
    });
    _start();
  }

  Future<void> _start() async {
    try {
      await _engine.start(deviceName: await DeviceName.resolve());
    } on Object catch (e) {
      if (mounted) {
        setState(() => _starting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('启动接收失败：$e')),
        );
      }
      return;
    }
    if (mounted) setState(() => _starting = false);
  }

  @override
  void dispose() {
    _sub?.cancel();
    // 只退订状态流，**不能** stop 引擎。
    //
    // 接收引擎在应用启动时就由 main.dart 起来了（那样才可能"缩进托盘也能被搜到"）。
    // 之前这里 stop 掉，等于"离开接收页就不再被发现"——用户看到的那句
    // 「请对方停留在接收页」正是这么来的：文案没错，行为错了。
    // 现在和手机端一致：监听归应用级管，页面只负责显示二维码和进度。
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final receiving = _state.current != null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('接收'),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 940),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.gutter,
              AppTheme.s8,
              AppTheme.gutter,
              AppTheme.s24,
            ),
            children: [
              if (receiving)
                _ReceivingCard(job: _state.current!, peer: _state.peerName)
              else
                _ReadyRow(state: _state, starting: _starting),
              if (_state.error != null) ...[
                const SizedBox(height: AppTheme.s12),
                _ErrorCard(message: _state.error!),
              ],
              if (_state.completed.isNotEmpty) ...[
                const SizedBox(height: AppTheme.s24),
                _CompletedList(items: _state.completed),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 未开始接收时：左边二维码，右边状态与说明。
///
/// 桌面上横向空间充足，用左右分栏比手机端的上下堆叠更省纵向空间，
/// 也让"扫码"和"等待自动发现"两条路径并排展示，用户一眼能看全。
class _ReadyRow extends StatelessWidget {
  const _ReadyRow({required this.state, required this.starting});

  final ReceiveState state;
  final bool starting;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: _QrPanel(state: state, starting: starting),
        ),
        const SizedBox(width: AppTheme.s16),
        Expanded(
          flex: 5,
          child: Column(
            children: [
              _StatusPanel(state: state, starting: starting),
              const SizedBox(height: AppTheme.s12),
              _NetworkGuide(state: state),
            ],
          ),
        ),
      ],
    );
  }
}

/// 二维码面板。
class _QrPanel extends StatelessWidget {
  const _QrPanel({required this.state, required this.starting});

  final ReceiveState state;
  final bool starting;

  @override
  Widget build(BuildContext context) {
    final link = state.pairLink;
    final ready = state.isListening && link != null;

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s20),
      child: Column(
        children: [
          const Text(
            '用手机扫描此二维码',
            style: TextStyle(fontSize: AppTheme.tTitle, fontWeight: AppTheme.wStrong),
          ),
          const SizedBox(height: AppTheme.s4),
          Text(
            '扫码后可直接连接，无需确认',
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: AppTheme.s20),
          if (ready)
            Container(
              padding: const EdgeInsets.all(AppTheme.s12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppTheme.rMedium),
                border: Border.all(color: const Color(0xFFEDF1F7)),
              ),
              child: QrImageView(
                data: link,
                size: 196,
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
              width: 220,
              height: 220,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                // 占位底板跟随主题，别写死浅灰。
                color: Theme.of(context).brightness == Brightness.dark
                    ? AppTheme.cardDark
                    : const Color(0xFFF4F7FC),
                borderRadius: BorderRadius.circular(AppTheme.rMedium),
              ),
              child: starting
                  ? const CircularProgressIndicator()
                  : const Icon(Icons.qr_code_2_rounded,
                      size: 40, color: AppTheme.inkFaint),
            ),
          const SizedBox(height: AppTheme.s16),
          if (ready) _AddressRow(address: state.primaryAddress, ok: true),
          const SizedBox(height: AppTheme.s8),
          Text(
            '本机名称：${state.deviceName}',
            style: const TextStyle(
              fontSize: AppTheme.tCaption,
              color: AppTheme.inkFaint,
            ),
          ),
        ],
      ),
    );
  }
}

/// 状态面板：明确告诉用户"现在能不能被找到"。
class _StatusPanel extends StatelessWidget {
  const _StatusPanel({required this.state, required this.starting});

  final ReceiveState state;
  final bool starting;

  @override
  Widget build(BuildContext context) {
    final discoverable = state.link.selected != null;
    final listening = state.isListening;

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: !listening
                      ? AppTheme.inkFaint
                      : (discoverable ? AppTheme.success : AppTheme.warning),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: AppTheme.s12),
              Text(
                starting
                    ? '正在启动…'
                    : (listening
                        ? (discoverable ? '本机可被自动发现' : '本机当前无法被发现')
                        : '未在接收状态'),
                style: const TextStyle(
                  fontSize: AppTheme.tTitle,
                  fontWeight: AppTheme.wStrong,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s12),
          Text(
            discoverable && listening
                // 不用"停留在接收页"：开着「可被发现」就一直回包，
                // 窗口缩进托盘也算——这正是电脑端比手机端宽松的地方。
                ? '对方开启「可被发现」后，在「附近的设备」里就能看到本机，'
                    '点一下即可发送；本机缩进托盘也算。也可以让对方直接扫描左侧二维码。'
                : '本机没有可用的局域网地址，对方既发现不了本机，扫码也连不上。'
                    '请先让本机连接 Wi-Fi 或与手机处于同一热点下。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (listening && !discoverable) ...[
            const SizedBox(height: AppTheme.s12),
            _AddressRow(address: '无可用地址', ok: false),
          ],
        ],
      ),
    );
  }
}

/// 联网方式引导。
class _NetworkGuide extends StatelessWidget {
  const _NetworkGuide({required this.state});

  final ReceiveState state;

  @override
  Widget build(BuildContext context) {
    final selected = state.link.selected;
    final onWifi = selected?.kind == LinkKind.wifi;
    final onHotspot = selected?.kind == LinkKind.hotspot;
    final onEthernet = selected?.kind == LinkKind.ethernet;
    final connected = selected != null;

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
          _GuideRow(
            index: '1',
            title: '连接同一个 Wi-Fi',
            detail: '电脑和手机连接同一个路由器发出的 Wi-Fi',
            active: onWifi,
          ),
          const SizedBox(height: AppTheme.s12),
          _GuideRow(
            index: '2',
            title: '用手机开热点',
            detail: '没有 Wi-Fi 时，由手机开启热点，电脑连接该热点',
            active: onHotspot,
          ),
          const SizedBox(height: AppTheme.s12),
          _GuideRow(
            index: '3',
            title: '用电脑开热点',
            detail: 'Windows 设置 → 网络和 Internet → 移动热点',
            active: false,
          ),
          if (onEthernet) ...[
            const SizedBox(height: AppTheme.s12),
            const Text(
              '当前通过有线连接，只要手机与电脑在同一路由器下即可传输。',
              style: TextStyle(
                fontSize: AppTheme.tCaption,
                height: 1.4,
                color: AppTheme.inkFaint,
              ),
            ),
          ],
          const SizedBox(height: AppTheme.s16),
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
    // 未激活的圆点跟随主题：写死浅灰会在深色底上变成一块亮斑。
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppTheme.success : scheme.outline,
            shape: BoxShape.circle,
          ),
          child: Text(
            index,
            style: TextStyle(
              fontSize: AppTheme.tMicro,
              fontWeight: AppTheme.wHeavy,
              color: active ? Colors.white : AppTheme.inkFaint,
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
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: AppTheme.wStrong,
                  color: active ? null : AppTheme.inkMuted,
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

/// 地址行。可点击复制，桌面上比手机更常用。
class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.address, required this.ok});

  final String address;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: ok ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        onTap: ok
            ? () {
                Clipboard.setData(ClipboardData(text: address));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('地址已复制')),
                );
              }
            : null,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: ok ? AppTheme.success : AppTheme.warning,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: AppTheme.s8),
            Text(
              address,
              style: TextStyle(
                fontSize: AppTheme.tLabel,
                fontFamily: 'Consolas',
                color: ok ? null : AppTheme.inkMuted,
              ),
            ),
            if (ok) ...[
              const SizedBox(width: 6),
              const Icon(Icons.copy_rounded, size: 13, color: AppTheme.inkFaint),
            ],
          ],
        ),
      ),
    );
  }
}

/// 正在接收：进度 + 队列。
class _ReceivingCard extends StatelessWidget {
  const _ReceivingCard({required this.job, required this.peer});

  final IncomingFile job;
  final String peer;

  @override
  Widget build(BuildContext context) {
    final kind = kindOf(job.entry.mime, job.entry.name);

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              const SizedBox(width: AppTheme.s12),
              Expanded(
                child: Text(
                  '正在接收来自「$peer」的文件',
                  style: const TextStyle(
                    fontSize: AppTheme.tTitle,
                    fontWeight: AppTheme.wStrong,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s20),
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: AppTheme.softGradient,
                  borderRadius: BorderRadius.circular(AppTheme.rSmall),
                ),
                child: Icon(iconForKind(kind), size: 22, color: AppTheme.brandDeep),
              ),
              const SizedBox(width: AppTheme.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      job.entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: AppTheme.tBody,
                        fontWeight: AppTheme.wStrong,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${labelForKind(kind)} · '
                      '${formatBytes(job.absoluteReceived)} / '
                      '${formatBytes(job.entry.size)}',
                      style: const TextStyle(
                        fontSize: AppTheme.tCaption,
                        color: AppTheme.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: job.fraction,
              minHeight: 7,
              // 跟随主题：写死浅灰会让深色模式下的进度槽变成一条亮线。
              backgroundColor: Theme.of(context).colorScheme.outlineVariant,
              valueColor: const AlwaysStoppedAnimation(AppTheme.accent),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: AppTheme.warning, size: 20),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: AppTheme.tLabel,
                color: AppTheme.inkMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 本次会话收到的文件列表。
class _CompletedList extends StatelessWidget {
  const _CompletedList({required this.items});

  final List<GalleryItem> items;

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
                '本次接收',
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: AppTheme.wStrong,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                '${items.length}',
                style: const TextStyle(
                  fontSize: AppTheme.tCaption,
                  color: AppTheme.inkFaint,
                ),
              ),
            ],
          ),
        ),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),
            child: SurfaceCard(
              padding: const EdgeInsets.all(AppTheme.s12),
              borderRadius: AppTheme.rMedium,
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded,
                      color: AppTheme.success, size: 18),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: AppTheme.tBody,
                            fontWeight: AppTheme.wStrong,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${formatBytes(item.size)} · ${item.path}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: AppTheme.tCaption,
                            color: AppTheme.inkFaint,
                          ),
                        ),
                      ],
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

/// 人眼友好的体积文案。
String formatBytes(num bytes) {
  if (bytes < 1024) return '${bytes.toInt()} B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
