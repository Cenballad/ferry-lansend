import 'dart:io';

import 'package:flutter/material.dart';

import '../core/android_pick.dart';
import '../core/media_library.dart';
import '../core/sender.dart' show PickedFile;
import 'theme.dart';

/// 自绘的相册选择器。
///
/// 为什么不用系统选择器：那台机器（HONOR 50 / Android 14）的系统相册选择器
/// 只列出 3 个相册，而 MediaStore 里有 16 个。系统选择器不能定制，我们只能自己画。
///
/// 数据来自 [MediaLibrary]（原生直查 MediaStore），所以相册是全的。
///
/// 返回值：选中的文件列表，用户取消则为 null。
class GalleryPickerPage extends StatefulWidget {
  const GalleryPickerPage({super.key, this.maxSelect = 100});

  final int maxSelect;

  @override
  State<GalleryPickerPage> createState() => _GalleryPickerPageState();
}

class _GalleryPickerPageState extends State<GalleryPickerPage> {
  static const _lib = MediaLibrary();

  bool _loading = true;
  bool _denied = false;
  String? _error;

  /// 读不到媒体库（兼容运行时不支持直读）时置位，给一个走系统选择器的出口。
  bool _unsupported = false;

  List<MediaAlbum> _albums = const [];
  List<MediaItem> _all = const [];

  /// null 表示"全部照片"，非 null 表示进了某个相册。
  MediaAlbum? _album;

  /// 进相册后按需加载，避免一次性把 700 张的路径全塞进来。
  List<MediaItem>? _albumItems;

  final _selected = <String, MediaItem>{};

  /// "全部照片"在数据层是个 id 为空的伪相册。
  MediaAlbum get _allPseudo => MediaAlbum(
    id: '',
    name: '全部照片',
    count: _all.length,
    cover: _all.isNotEmpty ? _all.first.preview : '',
  );

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      var ok = await _lib.hasPermission();
      if (!ok) ok = await _lib.requestPermission();
      if (!ok) {
        if (mounted) {
          setState(() {
            _loading = false;
            _denied = true;
          });
        }
        return;
      }

      // 一次调用拿全：不再连发 4 个请求（那样最坏要等 50 秒，必 ANR）
      final bundle = await _lib.bootstrap();
      if (!mounted) return;
      if (bundle == null || bundle.items.isEmpty) {
        // 读不到媒体库：多半是兼容运行时不支持直读
        setState(() {
          _loading = false;
          _unsupported = true;
        });
        return;
      }

      setState(() {
        _albums = _mergeAlbums(bundle.imageAlbums, bundle.videoAlbums);
        _all = bundle.items;
        // 直接落在「全部照片」：用户点"照片和视频"就是想看照片，
        // 不该再让他先过一个"选相册"的中转页。换相册走顶部胶囊。
        _album = _allPseudo;
        _albumItems = bundle.items;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  /// 自绘读不到媒体库时的出口：交给系统的相册选择器（它不需要读媒体权限）。
  Future<void> _useSystemPicker() async {
    final picked = await const AndroidPicker().pickMedia();
    if (!mounted) return;
    if (picked == null || picked.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop(picked);
  }

  /// 合并同名相册（同一目录下的图片桶和视频桶 id 相同，计数相加）。
  List<MediaAlbum> _mergeAlbums(
    List<MediaAlbum> images,
    List<MediaAlbum> videos,
  ) {
    final byId = <String, MediaAlbum>{};
    for (final a in [...images, ...videos]) {
      final prev = byId[a.id];
      byId[a.id] = prev == null
          ? a
          : MediaAlbum(
              id: a.id,
              name: prev.name,
              count: prev.count + a.count,
              cover: prev.cover.isNotEmpty ? prev.cover : a.cover,
            );
    }
    return byId.values.toList()..sort((a, b) => b.count.compareTo(a.count));
  }

  Future<void> _openAlbum(MediaAlbum album) async {
    setState(() {
      _album = album;
      _albumItems = null;
    });
    final img = await _lib.items(albumId: album.id);
    final vid = await _lib.items(albumId: album.id, type: 'video');
    final items = [...img, ...vid]..sort((a, b) => b.date.compareTo(a.date));
    if (!mounted) return;
    setState(() => _albumItems = items);
  }

  void _toggle(MediaItem item) {
    setState(() {
      if (_selected.remove(item.path) == null) {
        if (_selected.length >= widget.maxSelect) return;
        _selected[item.path] = item;
      }
    });
  }

  void _done() {
    final picked = [
      for (final it in _selected.values)
        PickedFile(it.path, name: it.name.isEmpty ? null : it.name),
    ];
    Navigator.of(context).pop(picked);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final topPad = MediaQuery.of(context).padding.top;

    // 不用 AppBar 的 title：它会在"去掉左侧返回按钮宽度"之后居中，
    // 结果胶囊会偏右半个按钮宽（实测偏 28px）。这里用 Stack 自己摆，
    // 左右各留 72 的等宽安全区，中间就是屏幕正中。
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(kToolbarHeight + topPad),
        child: Material(
          color: dark ? AppTheme.surfaceDark : AppTheme.surface,
          child: Padding(
            padding: EdgeInsets.only(top: topPad),
            child: SizedBox(
              height: kToolbarHeight,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton(
                      icon: const Icon(Icons.arrow_back),
                      // 只有一层了，返回就是退出选择器
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 72),
                    // 加载中也直接显示胶囊，避免"标题先变一下再变胶囊"
                    child: _titlePill(_album?.name ?? '全部照片'),
                  ),
                  if (_selected.isNotEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _done,
                        child: Text('完成(${_selected.length})'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: _buildBody(),
    );
  }

  /// 居中的胶囊形相册名：宽度跟着名字走，点了从上往下弹出相册列表。
  ///
  /// 参考 QQ 的样式——比"标题左边一行字"更明确地告诉用户"这里可以点"。
  Widget _titlePill(String name) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Material(
        color: dark ? const Color(0xFF2A2E36) : const Color(0xFFEDEDED),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: _showAlbumSheet,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                const Icon(Icons.keyboard_arrow_down, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 从上往下弹出的相册面板（不是底部弹窗，跟 QQ 一致）。
  Future<void> _showAlbumSheet() async {
    final chosen = await showGeneralDialog<MediaAlbum>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭相册列表',
      barrierColor: Colors.black26,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (ctx, _, _) => Align(
        alignment: Alignment.topCenter,
        child: Padding(
          // 正好从 AppBar 下沿开始，再留 6px 缝隙。
          // 卡片四角都是圆角，如果紧贴标题栏，上沿的圆角会和标题栏底色糊在一起、
          // 看起来像直角（用户反馈过"上面是直角下面是圆角"）。留一点缝就看得出来了。
          padding: EdgeInsets.only(
            top: MediaQuery.of(ctx).padding.top + kToolbarHeight + 6,
          ),
          child: _AlbumPanel(
            albums: [_allPseudo, ..._albums],
            currentId: _album?.id ?? '',
          ),
        ),
      ),
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween(
            begin: const Offset(0, -0.12),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: anim, child: child),
        );
      },
    );
    if (chosen != null && mounted) {
      await _openAlbum(chosen);
    }
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (_unsupported) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '这台设备上读不到相册列表',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              const Text(
                '可能是不支持直接读取媒体库的运行环境（例如通过兼容层运行安卓应用）。',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.inkMuted, fontSize: 13),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _useSystemPicker,
                child: const Text('改用系统选择器'),
              ),
            ],
          ),
        ),
      );
    }
    if (_denied) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '没有读取相册的权限。\n可以在系统设置里给 Ferry 打开「照片和视频」权限后重试。',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.inkMuted),
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(child: Text('读取相册失败：$_error'));
    }
    return _buildPhotoGrid();
  }

  Widget _buildPhotoGrid() {
    final items = _albumItems;
    if (items == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (items.isEmpty) {
      return const Center(child: Text('这个相册是空的'));
    }

    return GridView.builder(
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount: items.length,
      itemBuilder: (_, i) => _thumb(items[i]),
    );
  }

  Widget _thumb(MediaItem item) {
    final index = _selected.keys.toList().indexOf(item.path);
    final picked = index >= 0;

    return GestureDetector(
      onTap: () => _toggle(item),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 视频要用原生生成的缩略图（preview 会优先取 thumb），
          // 直接喂 mp4 给 Image.file 只会走到 errorBuilder，表现就是一片白。
          Image.file(
            File(item.preview),
            fit: BoxFit.cover,
            cacheWidth: 240,
            errorBuilder: (_, _, _) => Container(color: AppTheme.surface),
          ),
          if (item.video)
            Positioned(
              right: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0x99000000),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  _duration(item.durationMs),
                  style: const TextStyle(color: Colors.white, fontSize: 10),
                ),
              ),
            ),
          if (picked)
            Container(color: const Color(0x33000000))
          else
            const SizedBox.shrink(),
          Positioned(
            right: 4,
            top: 4,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: picked ? AppTheme.brandBright : const Color(0x66000000),
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: picked
                  ? Center(
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  String _duration(int ms) {
    final total = (ms / 1000).round();
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// 从顶部下拉的相册面板：白卡片 + 圆角（只有下沿圆），列表可滚动。
class _AlbumPanel extends StatelessWidget {
  const _AlbumPanel({required this.albums, required this.currentId});

  final List<MediaAlbum> albums;
  final String currentId;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final maxHeight = MediaQuery.of(context).size.height * 0.55;
    const radius = BorderRadius.all(Radius.circular(18));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      // 外层再包一层 ClipRRect：Material 的 borderRadius 负责画底色，
      // 但子树里的 ListView/Tile 若自带 background 会盖住圆角，双保险。
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          color: dark ? AppTheme.cardDark : AppTheme.card,
          // 四角统一圆角；上沿不要留直角（用户明确要求与下沿一致）
          shape: const RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          elevation: 10,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(
                    children: [
                      const Text(
                        '选择相册',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      Text(
                        '${albums.length} 个',
                        style: const TextStyle(
                          color: AppTheme.inkMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: albums.length,
                    itemBuilder: (_, i) {
                      final a = albums[i];
                      final active = currentId == a.id;
                      return ListTile(
                        dense: true,
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: a.cover.isEmpty
                                ? Container(color: AppTheme.surface)
                                : Image.file(
                                    File(a.cover),
                                    fit: BoxFit.cover,
                                    cacheWidth: 120,
                                    errorBuilder: (_, _, _) =>
                                        Container(color: AppTheme.surface),
                                  ),
                          ),
                        ),
                        title: Text(
                          a.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: active
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: active ? AppTheme.brandBright : null,
                          ),
                        ),
                        subtitle: Text('${a.count} 项'),
                        trailing: active
                            ? const Icon(
                                Icons.check,
                                size: 18,
                                color: AppTheme.brandBright,
                              )
                            : null,
                        onTap: () => Navigator.of(context).pop(a),
                      );
                    },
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
