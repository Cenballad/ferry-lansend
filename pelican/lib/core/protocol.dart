import 'dart:io';

/// Wire constants and small helpers shared by both ends of the link.
///
/// See PROTOCOL.md for the frame layout and the message catalogue.
class Proto {
  /// 协议主版本。
  ///
  /// 兼容规则（写死在两端握手校验里，不要凭感觉判断）：
  ///   * 主版本相同 —— 一定能通，能力差异靠 [caps] 协商。
  ///   * 主版本不同 —— 直接拒绝并提示升级，不做任何"尽力而为"的尝试。
  ///
  /// 什么时候才需要提升主版本？只有下面这些**破坏性**改动：
  ///   * 帧头结构（type/flags/length 的布局）
  ///   * 握手顺序或消息含义
  ///   * 校验算法（目前是 SHA-256）
  ///
  /// 加字段、加消息类型、改块大小都**不需要**提升版本：
  /// 前两者靠 JSON 的宽容性 + caps 协商，块大小本来就是逐文件协商的。
  static const int version = 1;

  /// 本端支持的能力，握手时随 hello 一起发出。
  ///
  /// 对端取交集后决定实际行为。老客户端不认识这个字段时会直接忽略，
  /// 所以加上它本身不构成破坏性变更。
  static const List<String> caps = <String>[
    'sha256', // 传输结束时做整文件校验
    'resume', // 支持从字节偏移续传
    'batch', // 一次会话可连续发送多个文件
    'discover', // 支持 UDP 局域网发现
    'progress', // 接收端会周期性回报进度
  ];

  /// Control messages: a JSON object in UTF-8.
  static const int frameJson = 1;

  /// Binary payload: one slice of a file, sent right after an `accept`.
  static const int frameChunk = 2;

  /// 4-byte header: type, flags, reserved(2). Kept aligned on purpose.
  static const int headerSize = 8;

  static const int defaultPort = 47821;
  static const int discoveryPort = 47822;

  /// 发现用的组播组。
  ///
  /// 比 255.255.255.255 可靠得多：广播在多数安卓 ROM 的省电策略下会被丢掉，
  /// 而加入一个组播组（配合 MulticastLock）能收得更稳。
  /// 选 224.0.0.167 是跟 LocalSend 对齐的实践值（它在 224.0.0.0/24 段里选了一个固定地址）。
  static const String discoveryGroup = '224.0.0.167';

  /// 接收端主动宣告「我在」的间隔。太短费电，太长列表刷新迟钝。
  static const Duration announceInterval = Duration(seconds: 3);

  static const int chunkSize = 256 * 1024;
  static const int maxControlBytes = 1024 * 1024;

  /// Receiver acknowledges every N bytes so the sender's UI can show live
  /// speed even though the sender never blocks on those frames.
  static const int progressEvery = 2 * 1024 * 1024;
}

/// A file the sender has queued up.
class FileEntry {
  const FileEntry({
    required this.id,
    required this.path,
    required this.name,
    required this.size,
    required this.mime,
    required this.modifiedMs,
    required this.isVideo,
  });

  final String id;
  final String path;
  final String name;
  final int size;
  final String mime;
  final int modifiedMs;
  final bool isVideo;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'size': size,
        'mime': mime,
        'modifiedMs': modifiedMs,
        'video': isVideo,
      };

  static FileEntry fromJson(Map<String, Object?> j, {String path = ''}) {
    return FileEntry(
      id: j['id'] as String,
      path: path,
      name: j['name'] as String,
      size: (j['size'] as num).toInt(),
      mime: (j['mime'] as String?) ?? 'application/octet-stream',
      modifiedMs: (j['modifiedMs'] as num?)?.toInt() ?? 0,
      isVideo: (j['video'] as bool?) ?? false,
    );
  }
}

/// Identity is derived without touching the file contents, so queueing 200
/// photos is instant. The SHA-256 rides along with the last data frame and is
/// what actually proves integrity.
String fileIdFor(String name, int size, int modifiedMs) {
  final raw = '$name|$size|$modifiedMs';
  var h = 0xcbf29ce484222325;
  for (final unit in raw.codeUnits) {
    h ^= unit;
    h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  final hex = h.toRadixString(16).padLeft(16, '0');
  return '${hex.substring(0, 8)}${hex.substring(8)}';
}

String mimeFor(String fileName, {bool? video}) {
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
  final m = mimeTable[ext];
  if (m != null) return m;
  return (video ?? false) ? 'video/mp4' : 'application/octet-stream';
}

/// 扩展名 -> MIME。覆盖常见的图片、视频、音频、文档、压缩包和安装包。
///
/// 认不出来的会落到 application/octet-stream —— 传输本身不关心类型，
/// 这个值只用于接收端决定存到哪、以及界面显示什么图标。
const mimeTable = <String, String>{
  // 图片
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'bmp': 'image/bmp',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  'svg': 'image/svg+xml',
  'dng': 'image/x-adobe-dng',
  'raw': 'image/x-dcraw',

  // 视频
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'm4v': 'video/x-m4v',
  '3gp': 'video/3gpp',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  'webm': 'video/webm',
  'flv': 'video/x-flv',
  'wmv': 'video/x-ms-wmv',
  'ts': 'video/mp2t',

  // 音频
  'mp3': 'audio/mpeg',
  'flac': 'audio/flac',
  'wav': 'audio/wav',
  'aac': 'audio/aac',
  'm4a': 'audio/mp4',
  'ogg': 'audio/ogg',
  'opus': 'audio/opus',
  'amr': 'audio/amr',
  'wma': 'audio/x-ms-wma',

  // 文档
  'pdf': 'application/pdf',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'txt': 'text/plain',
  'md': 'text/markdown',
  'csv': 'text/csv',
  'json': 'application/json',
  'xml': 'application/xml',
  'html': 'text/html',
  'epub': 'application/epub+zip',

  // 压缩包
  'zip': 'application/zip',
  'rar': 'application/vnd.rar',
  '7z': 'application/x-7z-compressed',
  'tar': 'application/x-tar',
  'gz': 'application/gzip',
  'bz2': 'application/x-bzip2',

  // 安装包与其它
  'apk': 'application/vnd.android.package-archive',
  'exe': 'application/vnd.microsoft.portable-executable',
  'msi': 'application/x-msi',
  'dmg': 'application/x-apple-diskimage',
  'iso': 'application/x-iso9660-image',
  'vcf': 'text/vcard',
  'ics': 'text/calendar',
};

/// 取双方能力的交集。
///
/// 双方各自只做自己声明过的能力，没交集的部分按最保守的方式处理。
/// 例如对端不支持 `resume`，本端就不会尝试从偏移续传。
List<String> negotiateCaps(Object? remote) {
  if (remote is! List) return const [];
  final mine = Proto.caps.toSet();
  return <String>[
    for (final c in remote)
      if (c is String && mine.contains(c)) c,
  ];
}

/// 文件的大类。决定接收端存到哪、以及列表里显示什么图标。
enum FileKind { image, video, audio, document, archive, apk, other }

/// 按 MIME 分类。不依赖平台，纯字符串判断，方便测试。
FileKind kindOf(String mime, String fileName) {
  if (mime.startsWith('image/')) return FileKind.image;
  if (mime.startsWith('video/')) return FileKind.video;
  if (mime.startsWith('audio/')) return FileKind.audio;
  if (mime == 'application/vnd.android.package-archive') return FileKind.apk;
  if (mime.startsWith('text/') ||
      mime.contains('word') ||
      mime.contains('excel') ||
      mime.contains('spreadsheet') ||
      mime.contains('powerpoint') ||
      mime.contains('presentation') ||
      mime == 'application/pdf' ||
      mime == 'application/json' ||
      mime == 'application/xml' ||
      mime == 'application/epub+zip') {
    return FileKind.document;
  }
  if (mime.contains('zip') ||
      mime.contains('rar') ||
      mime.contains('7z') ||
      mime.contains('tar') ||
      mime.contains('gzip') ||
      mime.contains('bzip2')) {
    return FileKind.archive;
  }

  // MIME 认不出来时，退回看扩展名。
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
  if (const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'bmp'}
      .contains(ext)) {
    return FileKind.image;
  }
  if (const {'mp4', 'mov', 'mkv', 'avi', 'webm', '3gp'}.contains(ext)) {
    return FileKind.video;
  }
  if (const {'mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg'}.contains(ext)) {
    return FileKind.audio;
  }
  if (ext == 'apk') return FileKind.apk;
  return FileKind.other;
}

bool looksLikeVideo(String mime) => mime.startsWith('video/');

/// Every non-loopback IPv4 this phone currently owns, best guess first.
///
/// Wi-Fi / hotspot interfaces are ranked above VPN and cellular ones so the QR
/// code points at an address the other phone can actually reach.
Future<List<String>> localIPv4Addresses() async {
  final List<NetworkInterface> ifaces;
  try {
    ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
  } on Object {
    return const [];
  }

  int rank(String ifaceName) {
    final n = ifaceName.toLowerCase();
    if (n.startsWith('wlan') || n.contains('wi-fi') || n.contains('wifi')) return 0;
    if (n.startsWith('ap') || n.contains('softap') || n.contains('hotspot')) return 1;
    if (n.startsWith('eth')) return 2;
    if (n.contains('tun') || n.contains('ppp') || n.contains('rmnet')) return 9;
    return 5;
  }

  final entries = <({int rank, String addr})>[];
  for (final iface in ifaces) {
    for (final addr in iface.addresses) {
      if (addr.isLoopback) continue;
      final ip = addr.address;
      if (ip.startsWith('169.254.')) continue; // link-local, unusable
      entries.add((rank: rank(iface.name), addr: ip));
    }
  }
  entries.sort((a, b) => a.rank.compareTo(b.rank));
  return [for (final e in entries) e.addr];
}

/// Parses `pelican://pair?h=1.2.3.4&p=47821&t=abcd...&n=Pixel&f=a1b2c3`.
class PairTicket {
  const PairTicket({
    required this.host,
    required this.port,
    required this.token,
    required this.deviceName,
    required this.fingerprint,
  });

  final String host;
  final int port;
  final String token;
  final String deviceName;
  final String fingerprint;

  String encode() {
    final q = Uri(queryParameters: {
      'h': host,
      'p': '$port',
      't': token,
      'n': deviceName,
      'f': fingerprint,
    });
    return 'pelican://pair?${q.query}';
  }

  static PairTicket? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return null;
    if (uri.scheme != 'pelican') return null;
    if (uri.host != 'pair') return null;
    final q = uri.queryParameters;
    final host = q['h'];
    final token = q['t'];
    if (host == null || token == null) return null;
    final port = int.tryParse(q['p'] ?? '') ?? Proto.defaultPort;
    return PairTicket(
      host: host,
      port: port,
      token: token,
      deviceName: q['n'] ?? '附近设备',
      fingerprint: q['f'] ?? '',
    );
  }
}
