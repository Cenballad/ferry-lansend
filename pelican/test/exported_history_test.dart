import 'dart:convert';
import 'dart:io';

import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/receiver.dart';
import 'package:test/test.dart';

/// 「收到的文件」的收件箱语义：哪些算已导出、什么时候自动清掉。
///
/// 这一组测试保的是两条底线：
///   1. 只有**真的写成功**的文件才会被标成已导出，否则用户会以为拿到了；
///   2. 自动清理只碰已导出的，未导出的哪怕放一年也不许删——那是还没拿走的数据。
void main() {
  late Directory root;
  late AppDirs dirs;
  late ReceiveEngine receiver;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ferry_export_test_');
    dirs = FixedDirs(root.path);
    receiver = ReceiveEngine(dirs: dirs, port: 49150);
  });

  tearDown(() async {
    try {
      await root.delete(recursive: true);
    } on Object {
      // best effort
    }
  });

  /// 造一条"已接收"的记录：文件真的落在盘上，索引追加一行。
  ///
  /// [storageName] 用来模拟"同一个文件重传"：两次的 id 相同、落在同一个分桶里，
  /// 但第二次会被存成 `名字 (1).ext`，所以路径不同——这正是线上会发生的情况。
  Future<GalleryItem> seed(
    String name, {
    String? storageName,
    int size = 10,
    int ageDays = 0,
    int? exportedAtMs,
  }) async {
    final id = 'id_${name}_${exportedAtMs ?? 0}';
    final bucket = Directory('${root.path}/documents/Ferry/$id');
    await bucket.create(recursive: true);
    final file = File('${bucket.path}/${storageName ?? name}');
    await file.writeAsBytes(List<int>.filled(size, 7));

    final item = GalleryItem(
      id: id,
      name: name,
      path: file.path,
      size: size,
      mime: 'application/octet-stream',
      fromDevice: '测试设备',
      receivedAtMs: DateTime.now()
          .subtract(Duration(days: ageDays))
          .millisecondsSinceEpoch,
      isVideo: false,
      exportedAtMs: exportedAtMs,
    );
    final index = await dirs.indexPath();
    await index.writeAsString(
      '${jsonEncode(item.toJson())}\n',
      mode: FileMode.append,
    );
    return item;
  }

  test('旧索引没有 exportedAtMs 字段时按未导出处理', () async {
    // 老版本写的行，没有导出标记。
    final index = await dirs.indexPath();
    await index.writeAsString(
      '${jsonEncode({'id': 'x', 'name': 'x.txt', 'path': '/nowhere/x.txt', 'size': 3, 'at': 1})}\n',
    );

    final items = await receiver.loadHistory();
    expect(items, hasLength(1));
    expect(items.single.exported, isFalse);
  });

  test('标记导出只影响指定路径，其它字段原样保留', () async {
    final a = await seed('a.txt');
    await seed('b.txt');

    await receiver.markExported([a.path]);

    final byName = {for (final item in await receiver.loadHistory()) item.name: item};
    expect(byName['a.txt']!.exported, isTrue);
    expect(byName['b.txt']!.exported, isFalse);
    // 重写索引时不能把别的字段弄丢。
    expect(byName['a.txt']!.size, a.size);
    expect(byName['a.txt']!.fromDevice, '测试设备');
  });

  test('同名文件各自独立：标记一条不会带上另一条', () async {
    // 同一张图发两次：显示名相同、id 相同，但第二次存成「照片 (1).png」，
    // 所以是两条路径不同的独立记录。
    final first = await seed('照片.png');
    final second = await seed('照片.png', storageName: '照片 (1).png');

    await receiver.markExported([first.path]);

    final items = await receiver.loadHistory();
    expect(items.where((i) => i.exported).length, 1);
    expect(
      items.firstWhere((i) => i.path == second.path).exported,
      isFalse,
    );
  });

  test('清理只删过期的已导出副本，未导出的再老也留着', () async {
    final now = DateTime.now();
    final expired = await seed(
      'expired.txt',
      ageDays: 30,
      exportedAtMs: now.subtract(const Duration(days: 30)).millisecondsSinceEpoch,
    );
    final pendingOld = await seed('pending-old.txt', ageDays: 30);
    final fresh = await seed(
      'fresh.txt',
      exportedAtMs: now.millisecondsSinceEpoch,
    );

    final removed = await receiver.cleanupExported(
      maxAge: const Duration(days: 7),
    );

    expect(removed, 1);
    expect(await File(expired.path).exists(), isFalse);
    expect(await File(pendingOld.path).exists(), isTrue);
    expect(await File(fresh.path).exists(), isTrue);

    final names = (await receiver.loadHistory()).map((i) => i.name).toSet();
    expect(names, {'pending-old.txt', 'fresh.txt'});
  });

  test('清理顺手删掉文件已不存在的死链', () async {
    final gone = await seed('gone.txt');
    await File(gone.path).delete();

    final removed = await receiver.cleanupExported();
    expect(removed, 1);
    expect(await receiver.loadHistory(), isEmpty);
  });

  test('已导出总量超限时从最旧的开始删，未导出不受影响', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final older = await seed('older.bin', size: 100, exportedAtMs: now - 2000);
    final newer = await seed('newer.bin', size: 100, exportedAtMs: now - 1000);
    final pending = await seed('pending.bin', size: 100);

    // 上限 150：两条已导出共 200，必须删掉一条；未导出那条不算在内。
    final removed = await receiver.cleanupExported(
      maxAge: const Duration(days: 3650),
      maxBytes: 150,
    );

    expect(removed, 1);
    expect(await File(older.path).exists(), isFalse);
    expect(await File(newer.path).exists(), isTrue);
    expect(await File(pending.path).exists(), isTrue);
  });
}
