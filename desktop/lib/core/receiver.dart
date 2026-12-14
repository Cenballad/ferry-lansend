import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;

import 'dirs_desktop.dart';
import 'file_saver.dart';
import 'gallery_saver.dart';
import 'net_links.dart';
import 'wire.dart';
import 'protocol.dart';

enum ReceivePhase { idle, listening, paired, receiving, complete, failed }

class IncomingFile {
  IncomingFile({
    required this.entry,
    required this.resumeFrom,
  }) : received = 0;

  final FileEntry entry;
  final int resumeFrom;
  int received;
  String? error;
  bool finished = false;

  int get absoluteReceived => resumeFrom + received;
  int get totalBytes => entry.size;

  double get fraction {
    if (totalBytes <= 0) return 1;
    return (absoluteReceived / totalBytes).clamp(0.0, 1.0);
  }
}

/// One row of the receiver's local timeline.
class GalleryItem {
  const GalleryItem({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    required this.mime,
    required this.fromDevice,
    required this.receivedAtMs,
    required this.isVideo,
    this.inGallery = false,
    this.galleryError,
  });

  final String id;
  final String name;

  /// App 私有目录里的路径。即使没进相册，文件也一定在这里。
  final String path;
  final int size;
  final String mime;
  final String fromDevice;
  final int receivedAtMs;
  final bool isVideo;

  /// 是否已经写进系统相册（用户能在相册里看到）。
  final bool inGallery;

  /// 写相册失败的原因，用于在界面上如实告知用户。
  final String? galleryError;

  DateTime get receivedAt => DateTime.fromMillisecondsSinceEpoch(receivedAtMs);

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'path': path,
        'size': size,
        'mime': mime,
        'from': fromDevice,
        'at': receivedAtMs,
        'video': isVideo,
        'inGallery': inGallery,
        if (galleryError != null) 'galleryError': galleryError,
      };

  static GalleryItem? fromJson(Map<String, Object?> j) {
    final path = j['path'] as String?;
    final id = j['id'] as String?;
    final name = j['name'] as String?;
    if (path == null || id == null || name == null) return null;
    return GalleryItem(
      id: id,
      name: name,
      path: path,
      size: (j['size'] as num?)?.toInt() ?? 0,
      mime: (j['mime'] as String?) ?? mimeFor(name),
      fromDevice: (j['from'] as String?) ?? '',
      receivedAtMs: (j['at'] as num?)?.toInt() ?? 0,
      isVideo: (j['video'] as bool?) ?? false,
      inGallery: (j['inGallery'] as bool?) ?? false,
      galleryError: j['galleryError'] as String?,
    );
  }
}

/// 一台未配对的设备发来的接收请求，等待用户点「接受」或「拒绝」。
class PendingRequest {
  PendingRequest({
    required this.senderName,
    required this.fileCount,
    required this.totalBytes,
    required this.host,
    required this.arrivedAt,
  });

  final String senderName;
  final int fileCount;
  final int totalBytes;
  final String host;
  final DateTime arrivedAt;

  final _decision = Completer<bool>();

  /// 用户的决定。重复点击时只有第一次生效。
  void resolve(bool accepted) {
    if (!_decision.isCompleted) _decision.complete(accepted);
  }

  bool get isResolved => _decision.isCompleted;
  Future<bool> get decision => _decision.future;
}
class ReceiveState {
  const ReceiveState({
    this.phase = ReceivePhase.idle,
    this.deviceName = '我的电脑',
    this.peerName = '',
    this.fingerprint = '',
    this.token = '',
    this.link = LinkSnapshot.empty,
    this.port = Proto.defaultPort,
    this.current,
    this.queue = const [],
    this.completed = const [],
    this.error,
    this.savedThisSession = 0,
    this.pending,
    this.discoverable = false,
  });

  final ReceivePhase phase;
  final String deviceName;
  final String peerName;
  final String fingerprint;
  final String token;
  /// 当前网络地址快照。二维码、主页提示条都从这里取，保证三处一致。
  final LinkSnapshot link;
  final int port;
  final IncomingFile? current;
  final List<IncomingFile> queue;
  final List<GalleryItem> completed;
  final String? error;
  final int savedThisSession;

  /// 是否正在回应 UDP 探测包（「可被发现」）。
  ///
  /// 与 [isListening] 是两件事：监听 TCP 一直开着（扫码随时可用），
  /// 而是否回应探测由用户开关决定。
  final bool discoverable;

  /// 正在等待用户确认的请求。界面据此弹出确认框。
  final PendingRequest? pending;

  String get primaryAddress => link.selected?.address ?? '0.0.0.0';
  bool get isListening => phase == ReceivePhase.listening || phase == ReceivePhase.paired;

  String? get pairLink {
    if (!isListening || token.isEmpty) return null;
    return PairTicket(
      host: primaryAddress,
      port: port,
      token: token,
      deviceName: deviceName,
      fingerprint: fingerprint,
    ).encode();
  }

  ReceiveState copyWith({
    ReceivePhase? phase,
    String? deviceName,
    String? peerName,
    String? fingerprint,
    String? token,
    LinkSnapshot? link,
    int? port,
    IncomingFile? current,
    bool clearCurrent = false,
    List<IncomingFile>? queue,
    List<GalleryItem>? completed,
    String? error,
    bool clearError = false,
    int? savedThisSession,
    PendingRequest? pending,
    bool clearPending = false,
    bool? discoverable,
  }) {
    return ReceiveState(
      phase: phase ?? this.phase,
      deviceName: deviceName ?? this.deviceName,
      peerName: peerName ?? this.peerName,
      fingerprint: fingerprint ?? this.fingerprint,
      token: token ?? this.token,
      link: link ?? this.link,
      port: port ?? this.port,
      current: clearCurrent ? null : (current ?? this.current),
      queue: queue ?? this.queue,
      completed: completed ?? this.completed,
      error: clearError ? null : (error ?? this.error),
      savedThisSession: savedThisSession ?? this.savedThisSession,
      pending: clearPending ? null : (pending ?? this.pending),
      discoverable: discoverable ?? this.discoverable,
    );
  }
}

class ReceiveEngine {
  ReceiveEngine({
    required this.dirs,
    this.port = Proto.defaultPort,
    this.discoveryPort = Proto.discoveryPort,
  }) : _saver = const GallerySaver();

  static ReceiveEngine? _instance;

  final AppDirs dirs;
  final int port;

  /// 发现用的 UDP 端口。
  ///
  /// 单独暴露出来是为了让测试能换一个端口跑：真实端口 47822 上可能
  /// 已经有别的实例在监听，测试会互相打架。
  final int discoveryPort;
  final GallerySaver _saver;
  late final FileSaver _fileSaver = FileSaver(dirs);

  /// 本次会话协商出的对端能力。空表示对端是旧版本或没声明。
  List<String> _peerCaps = const [];

  /// Swapped out in `main()` once Flutter's directory plugins are available.
  static ReceiveEngine get instance =>
      _instance ??= ReceiveEngine(dirs: _UnsetDirs());

  static set instance(ReceiveEngine? engine) => _instance = engine;

  final _state = StreamController<ReceiveState>.broadcast();
  ReceiveState _current = const ReceiveState();

  ServerSocket? _server;
  RawDatagramSocket? _udp;

  /// 主动宣告「我在」的定时器。开着「可被发现」时才跑。
  Timer? _announcer;
  Timer? _addressRefresher;
  Timer? _tokenRotator;
  final _rng = Random.secure();
  bool _busy = false;

  /// The connection currently carrying a transfer, so [stop] can tear it down
  /// immediately instead of letting an in-flight file run to completion.
  Wire? _activeWire;

  /// 是否回应 UDP 探测包（即「可被发现」）。
  ///
  /// 只影响发现，**不影响 TCP 监听**：扫码配对走的是 47821 那条连接，
  /// 由 [_bindServer] 独立负责，跟这个标志无关。
  bool _discoverable = false;

  /// 由 [Discoverability] 在状态变化时调用。
  ///
  /// 关掉时不做任何拆连接的动作：已经建立的传输照常跑完，
  /// 只是不再回答新的探测包。
  void setDiscoverable(bool value) {
    if (_discoverable == value) return;
    _discoverable = value;
    _emit(_current.copyWith(discoverable: value));
    _syncAnnouncer();
  }

  /// 按当前状态启停「主动宣告」。
  ///
  /// 比"等对方来问"更稳：广播丢一个不用等下一轮探测，接收端每 3 秒自己喊一声。
  void _syncAnnouncer() {
    if (_discoverable && _udp != null) {
      _announce();
      _announcer ??= Timer.periodic(Proto.announceInterval, (_) => _announce());
    } else {
      _announcer?.cancel();
      _announcer = null;
    }
  }

  /// 「我在这」的载荷。探测回应和主动宣告共用。
  Map<String, Object?> _herePayload() => {
        'pelican': 'here',
        'v': Proto.version,
        'caps': Proto.caps,
        'n': _current.deviceName,
        'p': _current.port,
        'f': _current.fingerprint,
        // 忙碌时也宣告：否则传输中这台设备会从别人列表里消失。
        'busy': _busy,
      };

  void _announce() {
    final socket = _udp;
    if (socket == null || !_discoverable) return;
    final payload = utf8.encode(jsonEncode(_herePayload()));
    final subnet = _subnetBroadcast();
    final targets = <(InternetAddress, int)>[
      (InternetAddress('255.255.255.255'), Proto.discoveryPort),
      (InternetAddress(Proto.discoveryGroup), Proto.discoveryPort),
      if (subnet != null) (subnet, Proto.discoveryPort),
    ];
    for (final (addr, port) in targets) {
      try {
        socket.send(payload, addr, port);
      } on Object {
        // 单个目标失败不影响其它目标。
      }
    }
  }

  InternetAddress? _subnetBroadcast() {
    final parts = _current.link.selected?.address.split('.');
    if (parts == null || parts.length != 4) return null;
    return InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255');
  }

  bool get discoverable => _discoverable;

  Stream<ReceiveState> get stream => _state.stream;
  ReceiveState get state => _current;

  void _emit(ReceiveState next) {
    _current = next;
    if (!_state.isClosed) _state.add(next);
  }

  Future<void> start({String? deviceName}) async {
    if (deviceName != null && deviceName.isNotEmpty) {
      _current = _current.copyWith(deviceName: deviceName);
    }
    if (_server != null) return;

    final links = await LinkSnapshot.scan();
    _emit(_current.copyWith(phase: ReceivePhase.listening, link: links));

    _addressRefresher = Timer.periodic(const Duration(seconds: 4), (_) async {
      if (_busy) return;
      final now = await LinkSnapshot.scan();
      final oldAddr = _current.link.selected?.address;
      final newAddr = now.selected?.address;
      final changed =
          newAddr != oldAddr || now.links.length != _current.link.links.length;
      if (!changed) return;
      _emit(_current.copyWith(link: now));
      // 换网后旧 socket 还绑在旧网卡上，必须重绑，否则"看着在线、实际连不上"。
      if (newAddr != oldAddr) await _rebindNetwork();
    });

    await _bindServer();
    await _bindDiscovery();
    _rotateToken();
    _tokenRotator = Timer.periodic(const Duration(minutes: 10), (_) {
      if (!_busy) _rotateToken();
    });
  }

  Future<void> _bindServer() async {
    try {
      await _server?.close();
    } on Object {
      // ignore
    }
    try {
      _server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
      _server!.listen(_onConnection, onError: (Object e) {
        _emit(_current.copyWith(phase: ReceivePhase.failed, error: '监听失败：$e'));
      });
      _emit(_current.copyWith(port: _server!.port));
    } on Object catch (e) {
      _emit(_current.copyWith(
        phase: ReceivePhase.failed,
        error: '无法监听 $port 端口：$e',
      ));
    }
  }

  Future<void> _bindDiscovery() async {
    try {
      final socket =
          await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort);
      socket.broadcastEnabled = true;
      try {
        socket.joinMulticast(InternetAddress(Proto.discoveryGroup));
      } on Object catch (e) {
        debugPrint('[Ferry] joinMulticast failed: $e');
      }
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket.receive();
        if (dg == null) return;
        _handleProbe(socket, dg);
      });
      _udp = socket;
      _syncAnnouncer();
    } on Object {
      // Discovery is a convenience; the QR code still works without it.
    }
  }

  /// 收到探测包就回「我在这」。关掉「可被发现」时不回应。
  void _handleProbe(RawDatagramSocket socket, Datagram dg) {
    final text = utf8.decode(dg.data, allowMalformed: true);
    if (!text.contains('"pelican":"discover"')) return;
    // 忙时不回探测；主动宣告仍在发（带 busy:true），列表里不会消失。
    if (_busy || !_discoverable) return;
    try {
      socket.send(utf8.encode(jsonEncode(_herePayload())), dg.address, dg.port);
    } on Object {
      // 对方端口已消失，忽略。
    }
  }

  /// 网络换了之后重绑监听与发现 socket。
  Future<void> _rebindNetwork() async {
    debugPrint('[Ferry] network changed, rebinding sockets');
    try {
      await _server?.close();
    } on Object {
      // 已经关了
    }
    _server = null;
    _udp?.close();
    _udp = null;
    _announcer?.cancel();
    _announcer = null;
    await _bindServer();
    await _bindDiscovery();
  }

  void _rotateToken() {
    final bytes = List<int>.generate(6, (_) => _rng.nextInt(256));
    final token = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _emit(_current.copyWith(phase: ReceivePhase.listening, token: token, fingerprint: token));
  }

  Future<void> _denyBusy(Socket socket) async {
    final wire = Wire.fromSocket(socket);
    try {
      await wire.sendJson({'t': 'deny', 'reason': 'busy'});
    } on Object {
      // 对方已经走了。
    }
    await wire.close(graceful: true);
  }

  // ---------------------------------------------------------------------------
  // One TCP session. Frames arrive in order, so this reads like a script.
  // ---------------------------------------------------------------------------
  Future<void> _onConnection(Socket socket) async {
    if (_busy) {
      // 明确拒绝：发送端有「对方正在接收其它设备」的文案，前提是这边说了。
      await _denyBusy(socket);
      return;
    }
    _busy = true;
    final wire = Wire.fromSocket(socket);
    _activeWire = wire;
    final frames = StreamIterator<Frame>(wire.frames);
    final catcher = _DigestCatcher();
    var hasher = sha256.startChunkedConversion(catcher);

    try {
      if (!await waitNextFrame(frames)) return;
      final hello = frames.current.json;
      if (hello == null || hello['t'] != 'hello') return;

      // 版本必须校验。
      //
      // 之前只是把版本号发出去、从不检查，后果是：协议改动后老客户端
      // 不会报错，而是静默地把数据传坏。明确拒绝比静默错误好排查得多。
      final remoteVersion = hello['v'];
      if (remoteVersion is! int || remoteVersion != Proto.version) {
        await wire.sendJson({
          't': 'deny',
          'reason': 'version',
          'want': Proto.version,
        });
        _emit(_current.copyWith(
          error: '对方版本不兼容（对方 v$remoteVersion，本机 v${Proto.version}），请将两台设备升级到同一版本。',
        ));
        return;
      }

      // 对端能力，用于决定本次会话可以启用哪些特性。
      final peerCaps = negotiateCaps(hello['caps']);

      await wire.sendJson({
        't': 'hello',
        'v': Proto.version,
        'caps': Proto.caps,
        'name': _current.deviceName,
        'fp': _current.fingerprint,
      });

      if (!await waitNextFrame(frames)) return;
      final pair = frames.current.json;
      if (pair == null) return;

      String senderName;

      if (pair['t'] == 'pair') {
        // 扫码路径：对方带着配对码来的，直接放行。
        final token = _current.token;
        if (token.isEmpty || pair['token'] != token) {
          await wire.sendJson({'t': 'deny', 'reason': 'bad-token'});
          return;
        }
        senderName = (pair['name'] as String?) ?? '附近设备';
        await wire.sendJson({'t': 'ack', 'ok': true});
      } else if (pair['t'] == 'request') {
        // 自动发现路径：对方没有配对码，先在界面上问用户。
        senderName = (pair['name'] as String?) ?? '附近设备';
        final files = (pair['files'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => FileEntry.fromJson(m.cast<String, Object?>()))
            .toList();
        final totalBytes = files.fold<int>(0, (a, b) => a + b.size);

        // 对端不支持 progress 时就不必频繁回报，省得白占带宽。
        _peerCaps = peerCaps;

        final granted = await _askPermission(
          senderName: senderName,
          fileCount: files.length,
          totalBytes: totalBytes,
          host: socket.remoteAddress.address,
        );
        if (!granted) {
          await wire.sendJson({'t': 'deny', 'reason': 'rejected'});
          _emit(_current.copyWith(pending: null));
          return;
        }
        await wire.sendJson({'t': 'ack', 'ok': true});
        _emit(_current.copyWith(pending: null));
      } else {
        return;
      }

      _emit(_current.copyWith(phase: ReceivePhase.paired, peerName: senderName));

      while (await waitNextFrame(frames)) {
        final msg = frames.current.json;
        if (msg == null) continue;
        if (msg['t'] == 'bye') break;
        if (msg['t'] != 'offer') continue;

        final list = (msg['files'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => FileEntry.fromJson(m.cast<String, Object?>()))
            .toList();
        if (list.isEmpty) continue;

        _emit(_current.copyWith(
          phase: ReceivePhase.receiving,
          queue: [for (final e in list) IncomingFile(entry: e, resumeFrom: 0)],
        ));

        final spool = await _spoolDir();
        final media = await _mediaDir();

        for (var i = 0; i < list.length; i++) {
          final entry = list[i];
          final part = File(p.join(spool.path, '${entry.id}.part'));
          final onDisk = await part.exists() ? await part.length() : 0;
          final resumeFrom = onDisk >= entry.size ? entry.size : onDisk;

          final job = IncomingFile(entry: entry, resumeFrom: resumeFrom);
          _installJob(i, job);

          // Re-hash whatever survived a previous attempt so the final digest
          // still covers every byte of the file.
          hasher = sha256.startChunkedConversion(catcher);
          if (resumeFrom > 0) {
            await _hashPrefix(part, resumeFrom, hasher);
          }

          await wire.sendJson({
            't': 'accept',
            'id': entry.id,
            'offset': resumeFrom,
            'chunk': Proto.chunkSize,
          });

          var clean = true;
          if (resumeFrom < entry.size) {
            clean = await _absorbChunks(
              frames: frames,
              wire: wire,
              part: part,
              job: job,
              hasher: hasher,
            );
          }

          if (!clean) {
            job.error = '连接中断，进度已保存';
            _emit(_current.copyWith(clearCurrent: true, error: job.error));
            return; // keep the .part file for resume
          }

          // Wait for the sender's closing `end` frame (digest).
          String? remoteDigest;
          while (await waitNextFrame(frames)) {
            final m = frames.current.json;
            if (m == null) continue;
            if (m['t'] == 'end') {
              remoteDigest = m['sha256'] as String?;
              break;
            }
            if (m['t'] == 'abort') {
              clean = false;
              break;
            }
          }
          hasher.close();

          if (!clean) {
            job.error = '发送端中止';
            _emit(_current.copyWith(clearCurrent: true, error: job.error));
            continue;
          }

          if (remoteDigest != null && catcher.value != remoteDigest) {
            try {
              await part.delete();
            } on Object {
              // ignore
            }
            await wire.sendJson({'t': 'fail', 'id': entry.id, 'reason': 'checksum'});
            job.error = '校验失败，文件已丢弃';
            _emit(_current.copyWith(clearCurrent: true, error: job.error));
            continue;
          }

          final target = await _moveIntoPlace(part, media, entry.name);

          // 把文件真正放到用户能看见的地方。
          //
          // 只有图片和视频能进系统相册；其它类型（PDF、压缩包、APK……）
          // 相册根本不接受，必须走公共存储目录。
          var inGallery = false;
          String? galleryError;
          final kind = kindOf(entry.mime, entry.name);

          if (kind == FileKind.image || kind == FileKind.video) {
            try {
              await _saver.save(
                target,
                isVideo: kind == FileKind.video,
              );
              inGallery = true;
            } on GallerySaveException catch (e) {
              galleryError = e.message;
            } on Object catch (e) {
              galleryError = '保存失败：$e';
            }
          } else {
            try {
              final saved = await _fileSaver.save(target, kind: kind);
              inGallery = saved;
              if (!saved) {
                galleryError = '未能写入接收目录';
              }
            } on FileSaveException catch (e) {
              galleryError = e.message;
            } on Object catch (e) {
              galleryError = '保存失败：$e';
            }
          }

          final item = GalleryItem(
            id: entry.id,
            name: p.basename(target.path),
            path: target.path,
            size: entry.size,
            mime: entry.mime,
            fromDevice: senderName,
            receivedAtMs: DateTime.now().millisecondsSinceEpoch,
            isVideo: entry.isVideo,
            inGallery: inGallery,
            galleryError: galleryError,
          );
          await _appendIndex(item);
          job.finished = true;
          await wire.sendJson({'t': 'done', 'id': entry.id, 'path': target.path});

          _emit(_current.copyWith(
            clearCurrent: true,
            completed: [item, ..._current.completed],
            savedThisSession: _current.savedThisSession + 1,
            error: galleryError,
          ));
        }

        _emit(_current.copyWith(
          phase: ReceivePhase.listening,
          clearCurrent: true,
          queue: const [],
        ));
      }
    } on Object catch (e) {
      _emit(_current.copyWith(
        phase: ReceivePhase.listening,
        clearCurrent: true,
        error: '传输中断：$e',
      ));
    } finally {
      await frames.cancel();
      // 收到 bye 后让对方先收尾，减少双方抢关同一条 socket。
      await wire.close(graceful: true);
      if (identical(_activeWire, wire)) _activeWire = null;
      _busy = false;
    }
  }

  /// 把请求挂到状态上，等界面里的确认框调用 [PendingRequest.resolve]。
  ///
  /// 超时 30 秒没有回应按拒绝处理：否则对方的发送端会一直挂着，
  /// 而且我们会一直占用那条连接。
  Future<bool> _askPermission({
    required String senderName,
    required int fileCount,
    required int totalBytes,
    required String host,
  }) async {
    final pending = PendingRequest(
      senderName: senderName,
      fileCount: fileCount,
      totalBytes: totalBytes,
      host: host,
      arrivedAt: DateTime.now(),
    );
    _emit(_current.copyWith(pending: pending, peerName: senderName));

    final answered = await pending.decision
        .timeout(const Duration(seconds: 30), onTimeout: () => false);
    _emit(_current.copyWith(clearPending: true));
    return answered;
  }
  void _installJob(int index, IncomingFile job) {
    if (index < _current.queue.length) {
      final q = [..._current.queue];
      q[index] = job;
      _emit(_current.copyWith(current: job, queue: q));
    } else {
      _emit(_current.copyWith(current: job));
    }
  }

  Future<void> _hashPrefix(
    File part,
    int length,
    ByteConversionSink hasher,
  ) async {
    final raf = await part.open();
    try {
      final buf = Uint8List(256 * 1024);
      var read = 0;
      while (read < length) {
        final n = await raf.readInto(buf);
        if (n <= 0) break;
        hasher.add(Uint8List.sublistView(buf, 0, n));
        read += n;
      }
    } finally {
      await raf.close();
    }
  }

  /// Consumes chunk frames until the file is complete. Returns false if the
  /// connection dropped first.
  Future<bool> _absorbChunks({
    required StreamIterator<Frame> frames,
    required Wire wire,
    required File part,
    required IncomingFile job,
    required ByteConversionSink hasher,
  }) async {
    final raf = await part.open(mode: FileMode.append);
    var lastPing = 0;
    try {
      while (job.absoluteReceived < job.totalBytes) {
        if (!await waitNextFrame(frames)) return false;
        final frame = frames.current;
        if (frame.type != Proto.frameChunk) {
          final m = frame.json;
          if (m != null && m['t'] == 'abort') return false;
          continue;
        }
        await raf.writeFrom(frame.payload);
        hasher.add(frame.payload);
        job.received += frame.payload.length;

        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastPing > 200) {
          lastPing = now;
          _emit(_current.copyWith(current: job));
          // 对端没声明 progress 能力（或没带 caps）时，跳过回报，
          // 免得往一个不认识这类消息的实现上灌无用帧。
          if (_peerCaps.contains('progress')) {
            await wire.sendJson({
              't': 'progress',
              'id': job.entry.id,
              'received': job.absoluteReceived,
            });
          }
        }
      }
      await raf.flush();
    } on Object {
      return false;
    } finally {
      await raf.close();
    }
    _emit(_current.copyWith(current: job));
    return true;
  }

  // ---------------------------------------------------------------------------
  // Storage
  // ---------------------------------------------------------------------------

  Future<Directory> _spoolDir() => dirs.spool();

  Future<Directory> _mediaDir() => dirs.media();

  Future<File> _moveIntoPlace(File part, Directory dir, String name) async {
    var target = File(p.join(dir.path, name));
    if (await target.exists()) {
      final stem = p.basenameWithoutExtension(name);
      final ext = p.extension(name);
      var n = 1;
      while (await File(p.join(dir.path, '$stem ($n)$ext')).exists()) {
        n++;
      }
      target = File(p.join(dir.path, '$stem ($n)$ext'));
    }
    await part.rename(target.path);
    return target;
  }

  Future<void> _appendIndex(GalleryItem item) async {
    try {
      final file = await dirs.indexPath();
      await file.writeAsString('${jsonEncode(item.toJson())}\n', mode: FileMode.append);
    } on Object {
      // Index is a convenience; the media file is already safe.
    }
  }

  Future<List<GalleryItem>> loadHistory() async {
    try {
      final file = await dirs.indexPath();
      if (!await file.exists()) return const [];
      final items = <GalleryItem>[];
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final decoded = jsonDecode(line);
          if (decoded is Map) {
            final item = GalleryItem.fromJson(decoded.cast<String, Object?>());
            if (item != null) items.add(item);
          }
        } on Object {
          // Skip a torn line rather than losing the whole history.
        }
      }
      items.sort((a, b) => b.receivedAtMs.compareTo(a.receivedAtMs));
      return items;
    } on Object {
      return const [];
    }
  }

  Future<int> pendingSpoolBytes() async {
    try {
      final dir = await _spoolDir();
      var total = 0;
      await for (final e in dir.list()) {
        if (e is File && e.path.endsWith('.part')) {
          total += await e.length();
        }
      }
      return total;
    } on Object {
      return 0;
    }
  }

  Future<void> stop() async {
    _addressRefresher?.cancel();
    _addressRefresher = null;
    _tokenRotator?.cancel();
    _tokenRotator = null;
    _announcer?.cancel();
    _announcer = null;
    _udp?.close();
    _udp = null;
    // Drop any in-flight session first; otherwise closing the listener alone
    // lets an already-accepted transfer run to completion.
    final wire = _activeWire;
    _activeWire = null;
    if (wire != null) {
      await wire.close();
    }
    try {
      await _server?.close();
    } on Object {
      // ignore
    }
    _server = null;
    _busy = false;
    _emit(_current.copyWith(phase: ReceivePhase.idle, clearCurrent: true));
  }
}

class _DigestCatcher implements Sink<Digest> {
  Digest? _last;
  String get value => _last?.toString() ?? '';
  @override
  void add(Digest data) => _last = data;
  @override
  void close() {}
}

/// Placeholder used only if the singleton is touched before [main] installs
/// the Flutter-backed one; every call fails loudly rather than writing to cwd.
class _UnsetDirs extends AppDirs {
  _UnsetDirs();
  @override
  Future<Directory> support() async =>
      throw StateError('ReceiveEngine.instance used before wiring AppDirs');
  @override
  Future<Directory> documents() async =>
      throw StateError('ReceiveEngine.instance used before wiring AppDirs');
}
