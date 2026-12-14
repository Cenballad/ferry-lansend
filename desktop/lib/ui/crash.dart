import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';

import 'theme.dart';

/// 全局错误捕获。
///
/// 这个 App 是在没有 adb 的条件下靠截图沟通的，闪退时用户只看得到"打开就退了"。
/// 所以把异常直接压到屏幕上，用户截一张图就够了，不需要连电脑。
class CrashLog {
  CrashLog._();

  static final CrashLog instance = CrashLog._();

  final _entries = StreamController<CrashEntry>.broadcast();
  final List<CrashEntry> _history = [];

  Stream<CrashEntry> get stream => _entries.stream;
  List<CrashEntry> get history => List.unmodifiable(_history);
  int get unseen => _history.where((e) => !e.seen).length;

  void record(Object error, StackTrace? stack, {String? context}) {
    final entry = CrashEntry(
      message: _describe(error),
      stack: stack?.toString(),
      context: context,
      at: DateTime.now(),
    );
    _history.insert(0, entry);
    if (_history.length > 50) _history.removeLast();
    _entries.add(entry);
  }

  void markSeen() {
    for (final e in _history) {
      e.seen = true;
    }
  }

  void clear() => _history.clear();

  static String _describe(Object error) {
    if (error is SocketException) {
      return '网络错误：${error.message}${error.osError != null ? ' (${error.osError!.message})' : ''}';
    }
    if (error is FileSystemException) {
      return '文件错误：${error.message}\n${error.path ?? ''}';
    }
    return error.toString();
  }
}

class CrashEntry {
  CrashEntry({
    required this.message,
    required this.stack,
    required this.at,
    this.context,
  });

  final String message;
  final String? stack;
  final String? context;
  final DateTime at;
  bool seen = false;
}

/// 把未捕获异常接进 [CrashLog]。
void installCrashHandlers() {
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    CrashLog.instance.record(
      details.exception,
      details.stack,
      context: details.context?.toString(),
    );
    original?.call(details);
  };

  // 异步世界里漏出去的异常（比如 socket 回调里抛的），
  // 在 debug 下会被 Flutter 吞掉，这里必须显式兜住。
  PlatformDispatcher.instance.onError = (error, stack) {
    // 网络收尾时的 socket 噪音不是崩溃。它每天都在发生（双方同时关连接），
    // 如果也弹红条，用户会被吓到，而且真正的问题会被淹掉。
    if (isSilentNetworkNoise(error)) {
      return true;
    }
    CrashLog.instance.record(error, stack, context: '未捕获的异步异常');
    return true;
  };
}

/// 这类异常属于"连接正常结束时撞车"，不算故障。
///
/// 典型报错：`SocketException: Send failed (Software caused connection abort)`。
/// 传输本身是成功的，只是两边几乎同时关闭了同一条 socket。
bool isSilentNetworkNoise(Object error) {
  if (error is SocketException) return true;
  final text = error.toString().toLowerCase();
  return text.contains('software caused connection abort') ||
      text.contains('connection reset') ||
      text.contains('broken pipe') ||
      text.contains('connection closed');
}
/// 一个常驻的红色小条：有未读错误时出现，点开看全文。
class CrashBanner extends StatelessWidget {
  const CrashBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<CrashEntry>(
      stream: CrashLog.instance.stream,
      builder: (context, snapshot) {
        if (snapshot.data == null) return const SizedBox.shrink();
        return Material(
          color: AppTheme.danger,
          child: InkWell(
            onTap: () => _showLog(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s16,
                vertical: AppTheme.s12,
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: Colors.white, size: 18),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: Text(
                      snapshot.data!.message.split('\n').first,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: AppTheme.tLabel,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  const Text(
                    '查看',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: AppTheme.tLabel,
                      fontWeight: AppTheme.wStrong,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

void _showLog(BuildContext context) {
  CrashLog.instance.markSeen();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (context, controller) {
        final items = CrashLog.instance.history;
        return ListView(
          controller: controller,
          padding: const EdgeInsets.all(AppTheme.s20),
          children: [
            const Text('错误日志', style: TextStyle(fontSize: AppTheme.tTitle, fontWeight: AppTheme.wHeavy)),
            const SizedBox(height: AppTheme.s4),
            const Text(
              '截图这一页发给开发者即可定位问题',
              style: TextStyle(fontSize: AppTheme.tLabel, color: AppTheme.inkMuted),
            ),
            const SizedBox(height: AppTheme.s16),
            if (items.isEmpty)
              const Text('暂无错误')
            else
              for (final e in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s16),
                  child: SelectableText(
                    '${e.at.toIso8601String()}\n${e.context ?? ''}\n${e.message}\n\n${e.stack ?? ''}',
                    style: const TextStyle(
                      fontSize: AppTheme.tMicro,
                      fontFamily: 'monospace',
                      height: 1.4,
                    ),
                  ),
                ),
          ],
        );
      },
    ),
  );
}
