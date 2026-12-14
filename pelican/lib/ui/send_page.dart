import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../core/dirs.dart';
import '../core/android_pick.dart';
import '../core/media_library.dart';
import '../core/device_name.dart';
import '../core/discovery.dart';
import '../core/protocol.dart';
import '../core/receiver.dart';
import '../core/sender.dart';
import 'file_icon.dart';
import 'gallery_picker.dart';
import 'peer_request.dart';
import 'scan_page.dart';
import 'motion.dart';
import 'theme.dart';

/// 发送流程：选素材 → 发现/扫码配对 → 传输。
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

  /// 从相册选图片和视频。
  ///
  /// 这里刻意用 file_picker 而不是 image_picker：后者在拿不到 display name 时
  /// 会把文件命名成 `image_picker.jpg`，只传路径的话用户的
  /// `IMG_20261019.jpg` 就会被改名。file_picker 的 PlatformFile.name
  /// 是从系统拿到的原始显示名，能保证传过去的名字和用户看到的一致。
  Future<void> _pickMedia() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await _pickFromSystem(mediaOnly: true);
      if (picked.isEmpty) return;
      await _engine.addPicked(picked);
    } on Object catch (e) {
      _toast('选择失败：$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// 从系统文件选择器选任意类型的文件。
  ///
  /// 传输层本来就是按字节流走的，跟文件类型无关；限制一直只在入口这里。
  Future<void> _pickFiles() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await _pickFromSystem(mediaOnly: false);
      if (picked.isEmpty) return;
      await _engine.addPicked(picked);
    } on Object catch (e) {
      _toast('选择失败：$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// 打开系统的选文件界面。
  ///

  /// 安卓选图片/视频时优先用系统相册选择器（Android 13+）：file_picker 走的是
  /// DocumentsUI，那是个文件浏览器，翻相册很难用。低版本没有这个选择器，回退。
  Future<List<PickedFile>> _pickFromSystem({required bool mediaOnly}) async {

    if (mediaOnly && Platform.isAndroid) {
      // 安卓走自绘相册：系统选择器在这台 ROM 上只列 3 个相册，而媒体库里有 16 个。
      // 需要读媒体权限；用户不给就退回系统选择器（那个不需要权限）。
      try {
        final lib = const MediaLibrary();
        var granted = await lib.hasPermission();
        if (!granted) granted = await lib.requestPermission();
        if (granted) {
          if (!mounted) return const [];
          final picked = await Navigator.of(context).push<List<PickedFile>>(
            MaterialPageRoute(builder: (_) => const GalleryPickerPage()),
          );
          return picked ?? const [];
        }
        // 没授权就退回系统相册选择器（它不需要权限），再不行才落到 file_picker。
        final byGallery = await const AndroidPicker().pickMedia();
        if (byGallery != null) return byGallery;
      } on Object {
        // 兜底：某些定制 ROM 上权限模型可能不通，
        // 任何一步失败都退回通用文件选择器，绝不让界面卡在"选择中"。
      }
    }
    // file_picker 13.x 是静态 API，直接返回选中的文件列表。
    final files = await FilePicker.pickFiles(
      type: mediaOnly ? FileType.media : FileType.any,
    );
    // 显式带上原始名，不从缓存路径去推。
    return [
      for (final f in files)
        if (f.path != null) PickedFile(f.path!, name: f.name),
    ];
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 让用户在"相册"和"任意文件"之间选。
  Future<void> _pick() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => const _PickSheet(),
    );
    if (choice == 'media') {
      await _pickMedia();
    } else if (choice == 'files') {
      await _pickFiles();
    }
  }

  Future<void> _scan() async {
    final ticket = await _scanTicket();
    if (ticket == null) return;
    await _engine.sendTo(ticket, deviceName: await DeviceName.resolve());
  }

  /// 扫码拿到配对票据。用户取消或扫到的不是 Ferry 的码时返回 null。
  Future<PairTicket?> _scanTicket() async {

    return Navigator.of(context).push<PairTicket>(
      MaterialPageRoute<PairTicket>(builder: (_) => const ScanPage()),
    );
  }

  Future<void> _sendToPeer(DiscoveredPeer peer) async {
    await _engine.sendToPeer(peer, deviceName: await DeviceName.resolve());
  }

  @override
  Widget build(BuildContext context) {
    final busy = _state.isBusy;
    final hasFiles = _state.items.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: hasFiles ? kToolbarHeight : 0,
        title: Text(hasFiles ? '发送' : ''),
        actions: [
          if (hasFiles && !busy)
            TextButton(
              onPressed: _engine.clear,
              child: const Text('清空'),
            ),
        ],
      ),
      body: SafeArea(
        top: !hasFiles,
        child: hasFiles ? _content(busy) : _empty(),
      ),
      // 空状态下没有底部按钮：屏幕中间的加号整块就是唯一入口。
      // 有文件时才有底部操作条（添加 / 选择设备）。
      bottomNavigationBar: hasFiles ? _bottomBar(busy) : null,
    );
  }

  // -------------------------------------------------------------------------
  // 空状态：把画面本身做成主体，而不是「一个小图标飘在中间」
  // -------------------------------------------------------------------------
  /// 空状态。
  ///
  /// 用 Center + mainAxisSize.min：内容少时整体垂直居中，内容超出时自然滚动。
  /// 之前的 ConstrainedBox(minHeight) + Column.center 在有无底部按钮两种情况下
  /// 会算出不同的可视高度，视觉上会偏上，这里换成更直接的写法。
  Widget _empty() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.gutter,
          vertical: AppTheme.s24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _HeroPicker(onTap: _picking ? null : _pick, picking: _picking),
            const SizedBox(height: AppTheme.s24),
            const Text(
              '选择要发送的内容',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: AppTheme.s8),
            const Text(
              '照片、视频与各类文件，原样传输，不经过任何服务器',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTheme.tLabel,
                height: 1.5,
                color: AppTheme.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 有文件时的内容
  // -------------------------------------------------------------------------
  Widget _content(bool busy) {
    // 已发送的条目留在列表里当记录，但不再参与下一次发送。
    final sentCount = _state.items.where((e) => e.sentAlready).length;
    final pendingCount = _state.items.length - sentCount;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.gutter,
        AppTheme.s8,
        AppTheme.gutter,
        AppTheme.s20,
      ),
      children: [
        _summary(),
        const SizedBox(height: AppTheme.s16),
        if (!busy) ...[
          NearbyDevices(
            enabled: !busy,
            onPick: _sendToPeer,
            onScan: _scan,
          ),
          const SizedBox(height: AppTheme.s24),
        ],
        Padding(
          padding: const EdgeInsets.only(left: 4, right: 4, bottom: AppTheme.s8),
          child: Row(
            children: [
              const Text(
                '已选文件',
                style: TextStyle(
                  fontSize: AppTheme.tLabel,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.inkMuted,
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              // 计数做成小胶囊：它是"属性"不是"标题"，不该和标题同权重。
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  // 只数还会发的那些。把历史记录也算进去的话，
                  // 用户看到"3"却只发出去 1 个，数字对不上。
                  '$pendingCount',
                  style: const TextStyle(
                    fontSize: AppTheme.tCaption,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.inkMuted,
                  ),
                ),
              ),
              const Spacer(),
              if (sentCount > 0)
                Text(
                  '$sentCount 个已发送',
                  style: const TextStyle(
                    fontSize: AppTheme.tCaption,
                    color: AppTheme.success,
                  ),
                ),
            ],
          ),
        ),
        for (var i = 0; i < _state.items.length; i++)
          FadeSlideIn(
            index: i,
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s8),
              child: _FileRow(
                item: _state.items[i],
                onRemove: busy ? null : () => _engine.removeAt(i),
              ),
            ),
          ),
      ],
    );
  }

  Widget _summary() {
    // 和"已选文件"那行保持一致：只统计还会发的条目。
    final pending = [
      for (final it in _state.items)
        if (!it.sentAlready) it,
    ];
    final doneCount = _state.items.length - pending.length;
    final total = pending.fold<int>(0, (a, b) => a + b.entry.size);
    final done = _state.sentBytes;
    final sending = _state.phase == SendPhase.sending;
    final finished = _state.phase == SendPhase.done;
    final scheme = Theme.of(context).colorScheme;

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                finished ? Icons.check_circle_rounded : Icons.folder_open_rounded,
                size: 18,
                color: finished ? AppTheme.success : scheme.primary,
              ),
              const SizedBox(width: AppTheme.s8),
              Text(
                pending.isEmpty && doneCount > 0
                    ? '$doneCount 个文件已发送'
                    : '${pending.length} 个文件 · ${formatBytes(total)}',
                style: const TextStyle(fontSize: AppTheme.tLabel, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (sending)
                Text(
                  '${formatBytes(_state.bytesPerSecond.toDouble())}/s',
                  style: const TextStyle(fontSize: AppTheme.tCaption, color: AppTheme.accent),
                ),
            ],
          ),
          if (sending) ...[
            const SizedBox(height: AppTheme.s12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: TweenAnimationBuilder<double>(
                tween: Tween(
                  begin: 0,
                  end: total == 0 ? 0 : (done / total).clamp(0.0, 1.0),
                ),
                duration: Motion.standard,
                curve: Motion.curve,
                builder: (_, value, _) => LinearProgressIndicator(
                  value: value,
                  minHeight: 6,
                  backgroundColor: scheme.outlineVariant,
                  valueColor: const AlwaysStoppedAnimation(AppTheme.accent),
                ),
              ),
            ),
          ],
          if (_state.message != null) ...[
            const SizedBox(height: AppTheme.s12),
            Text(
              _state.message!,
              style: TextStyle(
                fontSize: AppTheme.tCaption,
                color: _state.phase == SendPhase.failed || _state.phase == SendPhase.denied
                    ? AppTheme.danger
                    : AppTheme.inkMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bottomBar(bool busy) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.gutter,
          AppTheme.s8,
          AppTheme.gutter,
          AppTheme.s16,
        ),
        // 两个按钮等宽。
        //
        // 主路径是「自动配对」——它就在上方的设备列表里，点一下即可，
        // 所以底部这两个都属于次要操作，不该有谁特别抢眼。
        // 「扫码配对」同样是次要路径，用同样的白底描边样式即可。
        child: Row(
          children: [
            if (!busy)
              Expanded(
                child: PressableScale(
                  child: _SecondaryButton(
                    onPressed: _pick,
                    icon: Icons.add_rounded,
                    label: '添加',
                  ),
                ),
              ),
            if (!busy) const SizedBox(width: AppTheme.s12),
            Expanded(
              child: PressableScale(
                child: busy
                    ? _SecondaryButton(
                        onPressed: _engine.cancel,
                        icon: Icons.close_rounded,
                        label: '取消传输',
                        tone: AppTheme.danger,
                      )
                    : _SecondaryButton(
                        onPressed: _scan,
                        icon: Icons.qr_code_scanner_rounded,
                        label: '扫码配对',
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 视觉主体：一块会呼吸的渐变区域，外围配斜向箭头水印。
///
/// 这块本身就是「选择内容」的入口，所以不需要在页面中间再放一个重复的按钮。
class _HeroPicker extends StatefulWidget {
  const _HeroPicker({required this.onTap, required this.picking});

  final VoidCallback? onTap;
  final bool picking;

  @override
  State<_HeroPicker> createState() => _HeroPickerState();
}

class _HeroPickerState extends State<_HeroPicker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..repeat(reverse: true);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 尊重系统的「减少动态效果」：一直呼吸的圆在水波纹关闭时很打扰人。
    if (Motion.reduced(context)) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = Curves.easeInOut.transform(_controller.value);
          return SizedBox(
            height: 236,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 外层柔和光晕，缓慢呼吸。
                Container(
                  width: 236,
                  height: 236,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        AppTheme.accent.withValues(alpha: 0.18 + 0.06 * t),
                        AppTheme.accent.withValues(alpha: 0.0),
                      ],
                      stops: const [0.55, 1.0],
                    ),
                  ),
                ),
                // 斜向双箭头水印：呼应 App 图标的语言。
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ArrowWatermarkPainter(phase: t),
                    ),
                  ),
                ),
                // 内层渐变圆盘。
                Container(
                  width: 168 + 6 * t,
                  height: 168 + 6 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [AppTheme.brandBright, AppTheme.brandDeep],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.brandBright.withValues(alpha: 0.30),
                        blurRadius: 34 + 8 * t,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Center(
                    child: widget.picking
                        ? const SizedBox(
                            width: 32,
                            height: 32,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              valueColor: AlwaysStoppedAnimation(Colors.white),
                            ),
                          )
                        : const Icon(
                            Icons.add_rounded,
                            color: Colors.white,
                            size: 54,
                          ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 在圆盘外围画两条极淡的斜向箭头，暗示「东西在两端之间流动」。
class _ArrowWatermarkPainter extends CustomPainter {
  _ArrowWatermarkPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    // 45° 方向上的单位向量，和 App 图标里的双箭头同向。
    const dx = 0.7071;
    const dy = -0.7071;

    final reach = size.height * 0.46;
    final drift = 5 * phase;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 11;

    paint.color = AppTheme.accent.withValues(alpha: 0.13);
    canvas.drawLine(
      Offset(cx - dx * reach - drift, cy - dy * reach + drift),
      Offset(cx - dx * reach * 0.55 - drift, cy - dy * reach * 0.55 + drift),
      paint,
    );

    paint.color = AppTheme.brandDeep.withValues(alpha: 0.10);
    canvas.drawLine(
      Offset(cx + dx * reach + drift, cy + dy * reach - drift),
      Offset(cx + dx * reach * 0.55 + drift, cy + dy * reach * 0.55 - drift),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ArrowWatermarkPainter old) => old.phase != phase;
}

/// 次要按钮：白底、细描边、和主按钮等高。
///
/// 用自绘而不是 OutlinedButton，是为了保证左侧图标与文字的组合在不同
/// 宽度下都居中——OutlinedButton 的 padding 会让窄按钮里的内容偏右。
class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({
    required this.onPressed,
    required this.icon,
    required this.label,
    this.tone,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String label;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = tone ?? scheme.onSurface;
    final radius = BorderRadius.circular(28);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: onPressed == null ? 0.45 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark ? AppTheme.cardDark : Colors.white,
          borderRadius: radius,
          border: Border.all(color: scheme.outline),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              height: 56,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 选择来源：相册（图片视频）还是任意文件。
///
/// 分开放是为了两个目的：相册入口能直接看到缩略图、选择体验更快；
/// 文件入口覆盖 PDF、压缩包、安装包这些相册里根本不会出现的东西。
class _PickSheet extends StatelessWidget {
  const _PickSheet();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(AppTheme.s12),
        padding: const EdgeInsets.symmetric(vertical: AppTheme.s8),
        decoration: BoxDecoration(
          color: isDark ? AppTheme.cardDark : Colors.white,
          borderRadius: BorderRadius.circular(AppTheme.rSheet),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(
                AppTheme.s20,
                AppTheme.s12,
                AppTheme.s20,
                AppTheme.s8,
              ),
              child: Text(
                '选择要发送的内容',
                style: TextStyle(fontSize: AppTheme.tTitle, fontWeight: FontWeight.w600),
              ),
            ),
            _PickOption(
              icon: Icons.photo_library_rounded,
              title: '照片和视频',
              subtitle: '从相册中选择，保持原始画质',
              onTap: () => Navigator.of(context).pop('media'),
              scheme: scheme,
            ),
            _PickOption(
              icon: Icons.folder_rounded,
              title: '其它文件',
              subtitle: '文档、压缩包、安装包等任意类型',
              onTap: () => Navigator.of(context).pop('files'),
              scheme: scheme,
            ),
            const SizedBox(height: AppTheme.s8),
          ],
        ),
      ),
    );
  }
}

class _PickOption extends StatelessWidget {
  const _PickOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    required this.scheme,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.s20,
          vertical: AppTheme.s12,
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: AppTheme.softGradient,
                borderRadius: BorderRadius.circular(AppTheme.rSmall),
              ),
              child: Icon(icon, size: 21, color: AppTheme.brandDeep),
            ),
            const SizedBox(width: AppTheme.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: AppTheme.tCaption,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// 一行里同时给出类型和大小，例如「图片 · 265 KB」。
String _describe(FileEntry entry) {
  final kind = kindOf(entry.mime, entry.name);
  return '${labelForKind(kind)} · ${formatBytes(entry.size)}';
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.item, required this.onRemove});

  final SendItem item;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final entry = item.entry;
    final failed = item.error != null;
    final scheme = Theme.of(context).colorScheme;

    return SurfaceCard(
      padding: const EdgeInsets.all(AppTheme.s12),
      borderRadius: AppTheme.rMedium,
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              gradient: AppTheme.softGradient,
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
            ),
            child: Icon(
              iconForKind(kindOf(entry.mime, entry.name)),
              size: 21,
              color: AppTheme.brandDeep,
            ),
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
                  // Subhead 档（15pt）：列表主标题要比说明文字明显一档。
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 3),
                Text(
                  failed
                      ? item.error!
                      // 已发送的条目明确标出来：它留在列表里只是记录，
                      // 下次点发送不会带上它。
                      : item.sentAlready
                          ? '已发送 · ${_describe(entry)}'
                          : _describe(entry),
                  style: TextStyle(
                    fontSize: AppTheme.tLabel,
                    color: failed
                        ? AppTheme.danger
                        : (item.sentAlready ? AppTheme.success : AppTheme.inkMuted),
                  ),
                ),
                if (item.sent > 0 && !item.done) ...[
                  const SizedBox(height: AppTheme.s6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: item.fraction),
                      duration: Motion.standard,
                      curve: Motion.curve,
                      builder: (_, value, _) => LinearProgressIndicator(
                        value: value,
                        minHeight: 3,
                        backgroundColor: scheme.outlineVariant,
                        valueColor: const AlwaysStoppedAnimation(AppTheme.accent),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (item.done)
            const Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 20)
          else if (onRemove != null)
            IconButton(
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded, size: 18),
              visualDensity: VisualDensity.compact,
              color: scheme.onSurfaceVariant,
            ),
        ],
      ),
    );
  }
}

/// 人眼友好的体积文案。传输速度也复用它。
String formatBytes(num bytes) {
  if (bytes < 1024) return '${bytes.toInt()} B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// 应用级单例的目录注入入口，main() 里调用一次。
void configureEngines(AppDirs dirs) {
  SendEngine.instance = SendEngine(dirs: dirs);
  ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
}



