import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'protocol.dart';

/// One decoded protocol frame.
class Frame {
  const Frame(this.type, this.payload);
  final int type;
  final Uint8List payload;

  Map<String, Object?>? get json {
    if (type != Proto.frameJson) return null;
    final decoded = jsonDecode(utf8.decode(payload, allowMalformed: true));
    if (decoded is Map<String, Object?>) return decoded;
    if (decoded is Map) return decoded.cast<String, Object?>();
    return null;
  }
}

/// A single TCP connection speaking the Pelican framing.
///
/// A background pump decodes frames as they arrive and exposes them through
/// [frames]. Both ends are strictly request/response per file, so consumers use
/// a [StreamIterator] and never have to think about ordering.
class Wire {
  Wire._(this._socket, this.peer) {
    _socket.setOption(SocketOption.tcpNoDelay, true);
    _out = _socket;
    _sub = _socket.listen(
      _onData,
      onError: (Object e) {
        error = e;
        _finish();
      },
      onDone: _finish,
      cancelOnError: false,
    );
  }

  final Socket _socket;
  late final IOSink _out;
  late final StreamSubscription<Uint8List> _sub;
  final String peer;

  final _frames = StreamController<Frame>();
  final _closed = Completer<void>();
  Object? error;

  Uint8List _buf = Uint8List(64 * 1024);
  int _len = 0;

  bool _cancelled = false;

  static Future<Wire> connect(String host, int port,
      {Duration timeout = const Duration(seconds: 8)}) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    return Wire._(socket, '$host:$port');
  }

  /// Wraps a socket accepted by [ServerSocket].
  static Wire fromSocket(Socket socket) {
    final addr = socket.remoteAddress.address;
    return Wire._(socket, '$addr:${socket.remotePort}');
  }

  Stream<Frame> get frames => _frames.stream;
  bool get isClosed => _closed.isCompleted;
  Future<void> get done => _closed.future;

  void cancel() => _cancelled = true;

  void _onData(Uint8List data) {
    _append(data);
    try {
      _drain();
    } on Object catch (e) {
      error = e;
      _finish();
    }
  }

  void _append(Uint8List data) {
    final need = _len + data.length;
    if (need > _buf.length) {
      var next = _buf.length;
      while (next < need) {
        next *= 2;
      }
      final grown = Uint8List(next);
      grown.setRange(0, _len, _buf);
      _buf = grown;
    }
    _buf.setRange(_len, need, data);
    _len = need;
  }

  void _consume(int n) {
    if (n >= _len) {
      _len = 0;
      if (_buf.length > 256 * 1024) _buf = Uint8List(64 * 1024);
      return;
    }
    _buf.setRange(0, _len - n, _buf, n);
    _len -= n;
  }

  void _drain() {
    while (_len >= Proto.headerSize) {
      final type = _buf[0];
      final length =
          (_buf[4] << 24) | (_buf[5] << 16) | (_buf[6] << 8) | _buf[7];
      if (length < 0 || length > Proto.maxControlBytes) {
        throw const FormatException('frame too large');
      }
      final total = Proto.headerSize + length;
      if (_len < total) return;
      final payload = Uint8List.fromList(
        Uint8List.sublistView(_buf, Proto.headerSize, total),
      );
      _consume(total);
      _frames.add(Frame(type, payload));
    }
  }

  void _finish() {
    if (_closed.isCompleted) return;
    _frames.close();
    _closed.complete();
  }

  Future<void> sendJson(Map<String, Object?> message) async {
    if (isClosed) return;
    final body = utf8.encode(jsonEncode(message));
    final frame = Uint8List(Proto.headerSize + body.length);
    frame[0] = Proto.frameJson;
    _writeLength(frame, body.length);
    frame.setRange(Proto.headerSize, frame.length, body);
    _out.add(frame);
    await _out.flush();
  }

  static void _writeLength(Uint8List frame, int length) {
    frame[4] = (length >> 24) & 0xff;
    frame[5] = (length >> 16) & 0xff;
    frame[6] = (length >> 8) & 0xff;
    frame[7] = length & 0xff;
  }

  /// Streams [file] to the peer, resuming at [offset], and returns the SHA-256
  /// of the *whole* file (the prefix is read and hashed but not retransmitted,
  /// so verification still covers every byte).
  Future<String> sendFile(
    File file, {
    required int offset,
    required int totalSize,
    void Function(int sentBytes)? onSent,
  }) async {
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    final raf = await file.open();
    final buffer = Uint8List(Proto.chunkSize);
    try {
      var position = 0;
      while (position < totalSize) {
        if (_cancelled) throw const SocketException('cancelled');
        final want = min(Proto.chunkSize, totalSize - position);
        final n = await raf.readInto(buffer, 0, want);
        if (n <= 0) break;
        final slice = Uint8List.sublistView(buffer, 0, n);
        hasher.add(slice);
        if (position + n > offset) {
          final from = position >= offset ? 0 : offset - position;
          await _writeChunk(Uint8List.sublistView(slice, from));
        }
        position += n;
        onSent?.call(position);
      }
    } finally {
      await raf.close();
    }
    hasher.close();
    return digest.value;
  }

  Future<void> _writeChunk(Uint8List body) async {
    final frame = Uint8List(Proto.headerSize + body.length);
    frame[0] = Proto.frameChunk;
    _writeLength(frame, body.length);
    frame.setRange(Proto.headerSize, frame.length, body);
    _out.add(frame);
    // Flush per chunk: it caps how much of the file can be lost to a Wi-Fi
    // drop, and the socket write itself is what throttles us.
    await _out.flush();
  }

  Future<void> close({bool graceful = false}) async {
    if (_closed.isCompleted) return;

    // 收尾阶段绝不能把异常抛给调用方。
    //
    // 现实里两边会几乎同时关闭同一条连接（一方发完 bye 就关，另一方收到
    // bye 也关），此时往一条已关闭的 socket 冲刷缓冲会抛
    // SocketException: Send failed (Software caused connection abort)。
    // 这不是故障，只是"挂电话"时撞车了，冒到上层就会被误当成崩溃弹红条。
    //
    // [graceful] 为 true 时，先等一小会让对方把最后的数据读完再关，
    // 从源头减少撞车概率。
    if (graceful) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }

    try {
      await _out.flush();
    } on Object {
      // 对方已断开，缓冲区里的残留没有意义。
    }
    try {
      await _out.close();
    } on Object {
      // 同上。
    }
    try {
      await _sub.cancel();
    } on Object {
      // 订阅可能已因 socket 错误自行结束。
    }
    _finish();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? _digest;
  String get value => (_digest ?? sha256.convert(const [])).toString();
  @override
  void add(Digest data) => _digest = data;
  @override
  void close() {}
}

/// 读下一帧；超时按"连接已死"处理（返回 false）。
///
/// 为什么需要它：息屏、切网之后 TCP 常常变成**半开连接**——对端已经没了，
/// 但本地 socket 不知道，`moveNext()` 会永远挂着，界面就一直停在"正在传输"。
Future<bool> waitNextFrame(
  StreamIterator<Frame> frames, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  try {
    return await frames.moveNext().timeout(timeout);
  } on TimeoutException {
    return false;
  }
}
