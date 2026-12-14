import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'app_prefs.dart';
import 'dirs.dart';
import 'discovery.dart';
import 'protocol.dart';
import 'wire.dart';

enum SendPhase { idle, connecting, handshaking, denied, sending, done, failed }

/// 一个待发送文件：磁盘路径 + 用户看到的原始文件名。
///
/// 两者必须分开传递。选择器返回的路径经常是它自己的缓存副本，
/// 名字可能是 `image_picker.jpg` 这类由插件生成的占位名；
/// 只有 [name] 才是用户在相册/文件管理器里认得的那个。
class PickedFile {
  const PickedFile(this.path, {this.name});

  final String path;

  /// 用户看到的原始文件名。为 null 时退回归到路径里的基名。
  final String? name;
}

class SendItem {
  SendItem(this.entry);

  final FileEntry entry;
  int sent = 0; // bytes already on the receiver for this file
  int acked = 0; // bytes confirmed by a progress frame
  bool done = false;
  String? error;

  /// 这一条已经成功发给过某个接收端。
  ///
  /// 用来把「待发送队列」和「发送记录」区分开：列表里继续显示它，
  /// 但下次点发送时不再带上它——否则用户想再发一个文件，
  /// 会把上一轮发过的又发一遍。
  bool sentAlready = false;

  double get fraction {
    if (entry.size <= 0) return 1;
    return (sent / entry.size).clamp(0.0, 1.0);
  }
}

class SendState {
  const SendState({
    this.phase = SendPhase.idle,
    this.peerName = '',
    this.items = const [],
    this.message,
    this.bytesPerSecond = 0,
    this.currentIndex = -1,
    this.plan = const [],
  });

  final SendPhase phase;
  final String peerName;
  final List<SendItem> items;
  final String? message;
  final double bytesPerSecond;
  final int currentIndex;
  final List<String> plan;

  int get totalBytes => items.fold(0, (a, b) => a + b.entry.size);
  int get sentBytes => items.fold(0, (a, b) => a + b.sent);

  double get fraction {
    final total = totalBytes;
    if (total <= 0) return 0;
    return (sentBytes / total).clamp(0.0, 1.0);
  }

  bool get isBusy =>
      phase == SendPhase.connecting ||
      phase == SendPhase.handshaking ||
      phase == SendPhase.sending;

  SendState copyWith({
    SendPhase? phase,
    String? peerName,
    List<SendItem>? items,
    String? message,
    bool clearMessage = false,
    double? bytesPerSecond,
    int? currentIndex,
    List<String>? plan,
  }) {
    return SendState(
      phase: phase ?? this.phase,
      peerName: peerName ?? this.peerName,
      items: items ?? this.items,
      message: clearMessage ? null : (message ?? this.message),
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      currentIndex: currentIndex ?? this.currentIndex,
      plan: plan ?? this.plan,
    );
  }
}

class SendEngine {
  SendEngine({required this.dirs});

  static SendEngine? _instance;

  /// Swapped out in `main()` once Flutter's directory plugins are available.
  static SendEngine get instance =>
      _instance ??= SendEngine(dirs: _UnsetDirs());

  static set instance(SendEngine? engine) => _instance = engine;

  final AppDirs dirs;
  final _state = StreamController<SendState>.broadcast();
  SendState _current = const SendState();
  Wire? _wire;
  bool _cancelled = false;

  Stream<SendState> get stream => _state.stream;
  SendState get state => _current;

  void _emit(SendState next) {
    _current = next;
    if (!_state.isClosed) _state.add(next);
  }

  /// Queue files taken from the system picker (they live in a cache dir owned
  /// by the picker, so they are copied into our own spool before sending).
  ///
  /// 只传路径，名字从路径推——仅在没有更好来源时使用。
  Future<void> addPaths(List<String> paths) =>
      addPicked([for (final raw in paths) PickedFile(raw)]);

  /// 与 [addPaths] 相同，但额外接收「用户看到的原始文件名」。
  ///
  /// 必须分开传：选择器给的路径往往是它自己的缓存副本。image_picker 在
  /// 拿不到 display name 时会把文件直接命名成 `image_picker.jpg`，
  /// 若从路径推名字，用户的 `IMG_20261019.jpg` 传过去就变成了 `image_picker.jpg`。
  Future<void> addPicked(List<PickedFile> picked) async {
    final spool = await _spoolDir();
    final items = <SendItem>[];
    for (final f in picked) {
      try {
        final source = File(f.path);
        if (!await source.exists()) continue;
        final size = await source.length();
        // 以传入的名字为准；没有就退回路径里的基名。无论如何再做一次净化，
        // 防止对方发来/选择器给出带路径分隔符的名字，落到 spool 里变成子目录。
        final name = _cleanName(f.name) ?? _cleanName(p.basename(f.path));
        if (name == null) continue;
        final stat = await source.stat();
        final id = fileIdFor(name, size, stat.modified.millisecondsSinceEpoch);
        final destination = File(p.join(spool.path, '${id}_$name'));
        if (!await destination.exists() || await destination.length() != size) {
          await source.copy(destination.path);
        }
        items.add(SendItem(FileEntry(
          id: id,
          path: destination.path,
          name: name,
          size: size,
          mime: mimeFor(name),
          modifiedMs: stat.modified.millisecondsSinceEpoch,
          isVideo: looksLikeVideo(mimeFor(name)),
        )));
      } on Object {
        // A single unreadable pick should not sink the batch.
      }
    }
    final merged = [..._current.items];
    for (final item in items) {
      // 已经发过的同名文件不当作重复：用户主动又选了一次，就说明要再发一遍。
      // 那种情况下把旧记录移除，用新条目（未发送状态）顶替。
      final sameIndex = merged.indexWhere((e) => e.entry.id == item.entry.id);
      if (sameIndex >= 0) {
        if (!merged[sameIndex].sentAlready) continue; // 队列里已有待发的，忽略重复
        merged.removeAt(sameIndex);
      }
      merged.add(item);
    }
    _emit(_current.copyWith(items: merged, phase: SendPhase.idle));
  }

  /// 净化文件名：只保留最后一段，去掉路径分隔符和首尾空白。
  ///
  /// 返回 null 表示这个名字没法用（空串、只有分隔符等），调用方应回退。
  static String? _cleanName(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    // basename 会砍掉 `a/b` `a\\b` 这类路径前缀，同时也去掉结尾的分隔符。
    final base = p.basename(trimmed.replaceAll('\\', '/')).trim();
    if (base.isEmpty || base == '.' || base == '..') return null;
    return base;
  }

  void removeAt(int index) {
    if (_current.isBusy) return;
    final items = [..._current.items]..removeAt(index);
    _emit(_current.copyWith(items: items));
  }

  void clear() {
    if (_current.isBusy) return;
    _emit(const SendState());
  }

  Future<Directory> _spoolDir() => dirs.outgoing();

  /// Dials the receiver described by [ticket] and pushes every queued file.
  /// 发往一台已发现的设备。没有配对码，靠对方弹窗确认。
  ///
  /// 与扫码路径的唯一差别是握手消息用 `request` 而不是 `pair`，
  /// 之后的数据流完全一致。
  Future<void> sendToPeer(
    DiscoveredPeer peer, {
    String deviceName = '我的手机',
  }) {
    return _send(
      host: peer.host,
      port: peer.port,
      peerLabel: peer.name,
      token: null,
      deviceName: deviceName,
    );
  }

  /// 扫码路径：带着配对码直接连。
  Future<void> sendTo(PairTicket ticket, {String deviceName = '我的手机'}) {
    return _send(
      host: ticket.host,
      port: ticket.port,
      peerLabel: ticket.deviceName,
      token: ticket.token,
      deviceName: deviceName,
    );
  }

  Future<void> _send({
    required String host,
    required int port,
    required String peerLabel,
    required String? token,
    required String deviceName,
  }) async {
    if (_current.isBusy) return;
    // 只挑还没发过的：已发送的条目留在列表里当记录，但不能再进这一轮。
    final items = [
      for (final it in _current.items)
        if (!it.sentAlready) it,
    ];
    if (items.isEmpty) return;

    _cancelled = false;
    _emit(_current.copyWith(
      phase: SendPhase.connecting,
      peerName: peerLabel,
      clearMessage: true,
      items: items,
    ));

    // 整轮最多 3 次：第一次正常，后两次是断线后的自动重连。
    // 接收端按 offset 续传，所以重连不会把已经传完的部分再传一遍。
    const maxAttempts = 3;
    var peerName = peerLabel;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        peerName = await _runOnce(
          host: host,
          port: port,
          peerLabel: peerLabel,
          token: token,
          deviceName: deviceName,
          items: items,
          attempt: attempt,
        );
        break;
      } on _SendRejected catch (r) {
        // 被对方明确拒绝（版本不符 / 配对码失效 / 用户拒绝 / 对方忙）：
        // 重试没有意义，直接把原因给用户。
        _emit(_current.copyWith(phase: r.phase, message: r.message));
        return;
      } on Object catch (e) {
        if (_cancelled) {
          _emit(_current.copyWith(phase: SendPhase.idle, message: '已取消'));
          return;
        }
        if (items.every((i) => i.done)) break;
        if (attempt >= maxAttempts) {
          _emit(_current.copyWith(
            phase: SendPhase.failed,
            message: '传输中断，已重试 $maxAttempts 次：${_friendlyError(e)}',
          ));
          return;
        }
        _emit(_current.copyWith(
          phase: SendPhase.connecting,
          message: '连接中断，正在重连（$attempt/$maxAttempts）…',
        ));
        await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
      }
    }

    if (_cancelled) {
      _emit(_current.copyWith(phase: SendPhase.idle, message: '已取消'));
      return;
    }

    _markSent(items);
    _emit(_current.copyWith(
      phase: SendPhase.done,
      bytesPerSecond: 0,
      clearMessage: true,
    ));
    await _rememberPeer(host, port, peerName);
  }

  /// 跑一轮完整会话：连接 → 握手 → 逐个文件 offer/发送 → bye。
  ///
  /// 每个文件单独 offer 一次（而不是整批一次）：断线重连后只需续传当前这个文件，
  /// 接收端也不必为一批文件维护复杂状态。
  /// 正常结束时返回对端名字；被拒绝或异常时抛出，由 [_send] 决定要不要重试。
  Future<String> _runOnce({
    required String host,
    required int port,
    required String peerLabel,
    required String? token,
    required String deviceName,
    required List<SendItem> items,
    required int attempt,
  }) async {
    Wire wire;
    try {
      wire = await Wire.connect(host, port,
          timeout: const Duration(seconds: 10));
    } on Object {
      if (attempt >= 3) {
        throw _SendRejected(
          SendPhase.failed,
          '连不上 $host:$port，确认两台手机在同一个 Wi-Fi。',
        );
      }
      rethrow;
    }

    _wire = wire;
    final frames = StreamIterator<Frame>(wire.frames);
    final clock = _Clock();
    var peerName = peerLabel;
    var completed = false;

    try {
      await wire.sendJson({
        't': 'hello',
        'v': Proto.version,
        'caps': Proto.caps,
        'name': deviceName,
      });
      _emit(_current.copyWith(phase: SendPhase.handshaking));

      if (!await waitNextFrame(frames)) {
        throw const SocketException('对端没有响应');
      }

      final first = frames.current.json;
      if (first != null && first['t'] == 'deny') {
        throw _SendRejected(
          SendPhase.denied,
          _denyMessage(first['reason'], first['want']),
        );
      }

      final hello = first;
      if (hello == null || hello['t'] != 'hello') {
        throw const FormatException('握手格式不对');
      }

      final remoteVersion = hello['v'];
      if (remoteVersion is! int || remoteVersion != Proto.version) {
        throw _SendRejected(
          SendPhase.denied,
          '对方版本不兼容（对方 v$remoteVersion，本机 v${Proto.version}），'
          '请将两台设备升级到同一版本。',
        );
      }
      peerName = (hello['name'] as String?) ?? peerLabel;

      if (token != null) {
        await wire.sendJson({'t': 'pair', 'token': token, 'name': deviceName});
      } else {
        // 自动发现路径：附带文件清单，让对方在弹窗里能看清要收什么。
        await wire.sendJson({
          't': 'request',
          'name': deviceName,
          'files': [for (final item in items) item.entry.toJson()],
        });
      }

      if (!await waitNextFrame(frames)) {
        throw const SocketException('对端没有响应');
      }
      final ack = frames.current.json;
      if (ack == null || ack['t'] != 'ack') {
        final reason = ack?['reason'];
        throw _SendRejected(
          SendPhase.denied,
          reason == 'rejected'
              ? '对方拒绝接收。'
              : (reason == 'busy'
                  ? '对方正在接收其它设备，请稍后再试。'
                  : (token != null
                      ? '配对码已失效，让对方刷新二维码后重扫。'
                      : '对方没有接受这次发送。')),
        );
      }

      _emit(_current.copyWith(phase: SendPhase.sending, peerName: peerName));

      for (var i = 0; i < items.length; i++) {
        if (_cancelled) break;
        final item = items[i];
        if (item.done) continue;

        _emit(_current.copyWith(currentIndex: i));

        // 每个文件单独 offer：接收端据此回 offset，断点续传落在单个文件上。
        await wire.sendJson({
          't': 'offer',
          'files': [item.entry.toJson()],
        });

        if (!await waitNextFrame(frames)) {
          throw const SocketException('连接中断');
        }
        final accept = frames.current.json;
        if (accept == null ||
            accept['t'] != 'accept' ||
            accept['id'] != item.entry.id) {
          item.error = '接收端拒绝了这个文件';
          _emit(_current.copyWith(items: [...items]));
          continue;
        }
        final offset = (accept['offset'] as num?)?.toInt() ?? 0;
        item.sent = offset;
        item.acked = offset;
        clock.reset(offset);

        final digest = await wire.sendFile(
          File(item.entry.path),
          offset: offset,
          totalSize: item.entry.size,
          onSent: (sent) {
            item.sent = sent;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now % 4 == 0) {
              _emit(_current.copyWith(
                items: [...items],
                bytesPerSecond: clock.rate(sent),
              ));
            }
          },
        );

        await wire.sendJson({
          't': 'end',
          'id': item.entry.id,
          'sha256': digest,
        });

        // 收 progress 直到对方确认。
        while (await waitNextFrame(frames)) {
          final m = frames.current.json;
          if (m == null) continue;
          switch (m['t']) {
            case 'progress':
              item.acked = (m['received'] as num?)?.toInt() ?? item.acked;
              _emit(_current.copyWith(
                items: [...items],
                bytesPerSecond: clock.rate(item.sent),
              ));
            case 'done':
              item.done = true;
              _emit(_current.copyWith(items: [...items]));
            case 'fail':
              item.error = '接收端校验失败';
              _emit(_current.copyWith(items: [...items]));
          }
          if (m['t'] == 'done' || m['t'] == 'fail') break;
        }
      }

      completed = items.every((i) => i.done);
      await _safeSend(wire, {'t': 'bye'});
      return peerName;
    } finally {
      await frames.cancel();
      // 优雅关闭：给对方一点时间读完最后的 bye，避免双方抢着关同一条 socket。
      await wire.close(graceful: completed);
      if (identical(_wire, wire)) _wire = null;
    }
  }

  /// 记下最近一次连上的设备，供发送页「上次的设备」一键重连。
  Future<void> _rememberPeer(String host, int port, String name) async {
    try {
      await AppPrefs(dirs).saveLastPeer(host: host, port: port, name: name);
    } on Object {
      // 偏好写失败不影响本次传输。
    }
  }

  String _friendlyError(Object e) {
    if (e is SocketException) return '连接已断开';
    if (e is TimeoutException) return '对方长时间无响应';
    if (e is FormatException) return '对方返回的数据格式不对';
    return e.toString();
  }

  /// 把这轮真正传完的条目标记为「已发送」。
  ///
  /// 只标成功完成的那些：失败或没轮到的条目要留在队列里，
  /// 让用户能重试。
  void _markSent(List<SendItem> round) {
    for (final it in round) {
      if (it.done) it.sentAlready = true;
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    _wire?.cancel();
    await _wire?.close();
    _emit(_current.copyWith(phase: SendPhase.idle, message: '已取消'));
  }
}

/// 被对方明确拒绝：重试没有意义，直接把原因展示给用户。
class _SendRejected implements Exception {
  _SendRejected(this.phase, this.message);
  final SendPhase phase;
  final String message;
}

/// 把对端的拒绝原因翻译成用户能看懂的一句话。
String _denyMessage(Object? reason, Object? want) {
  switch (reason) {
    case 'version':
      final v = want is int ? 'v$want' : '其它版本';
      return '对方要求 $v，与本机 v${Proto.version} 不兼容，请将两台设备升级到同一版本。';
    case 'bad-token':
      return '配对码已失效，请让对方刷新二维码后重新扫描。';
    case 'rejected':
      return '对方拒绝了本次接收。';
    case 'busy':
      return '对方正在接收其它设备，请稍后再试。';
    default:
      return '对方拒绝了连接。';
  }
}

/// 发送控制帧，但吞掉"对方已经走了"这类错误。
///
/// 收尾时的 bye 只是礼貌性通知，发不出去也无所谓。
Future<void> _safeSend(Wire wire, Map<String, Object?> message) async {
  try {
    await wire.sendJson(message);
  } on Object {
    // 对端已关闭，忽略。
  }
}
/// Sliding-window throughput meter; a raw instantaneous rate jumps around too
/// much to be readable on a progress screen.
class _Clock {
  final _samples = <(int ms, int bytes)>[];
  static const _windowMs = 1500;

  void reset(int startBytes) {
    _samples
      ..clear()
      ..add((DateTime.now().millisecondsSinceEpoch, startBytes));
  }

  double rate(int bytes) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _samples.add((now, bytes));
    _samples.removeWhere((s) => now - s.$1 > _windowMs);
    if (_samples.length < 2) return 0;
    final first = _samples.first;
    final elapsed = (now - first.$1) / 1000.0;
    if (elapsed <= 0.2) return 0;
    return max(0, (bytes - first.$2) / elapsed);
  }
}

/// Placeholder; [main] replaces it via [SendEngine.instance].
class _UnsetDirs extends AppDirs {
  _UnsetDirs();
  @override
  Future<Directory> support() async =>
      throw StateError('SendEngine.instance used before wiring AppDirs');
  @override
  Future<Directory> documents() async =>
      throw StateError('SendEngine.instance used before wiring AppDirs');
}
