import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'core/close_to_tray.dart';
import 'core/device_name.dart';
import 'core/dirs_desktop.dart';
import 'core/discoverability.dart';
import 'core/prefs.dart';
import 'core/receiver.dart';
import 'core/sender.dart';
import 'core/tray_bridge.dart';
import 'ui/crash.dart';
import 'ui/peer_request.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installCrashHandlers();

  // window_manager 要在 runApp 之前初始化，否则窗口控制会失效。
  await windowManager.ensureInitialized();

  // 先把用户上次选的保存路径读进来，保证之后所有 DesktopDirs()
  // （导航栏、偏好、引擎）看到的是同一个目录。
  await DesktopDirs.restore();

  // 传输引擎需要目录，插件在 ensureInitialized 之后才可用，放这里注入。
  final dirs = DesktopDirs();
  SendEngine.instance = SendEngine(dirs: dirs);
  ReceiveEngine.instance = ReceiveEngine(dirs: dirs);


  // 托盘桥要先连上，可发现性状态变化时才能同步到托盘菜单。
  await TrayBridge.instance.init();

  // 点 X 不退出，改成藏进托盘（托盘不可用时自动退回正常关闭）。
  await installCloseToTray();

  runApp(const ShiguangDesktopApp());
}

/// 持有全局的「可被发现」控制器。
///
/// 与手机端的差别：**没有前台判定**。窗口关掉只是藏进托盘，
/// 进程和 Dart 引擎都还活着，监听也继续跑，所以只要开关开着就一直可被发现。
class ShiguangDesktopApp extends StatefulWidget {
  const ShiguangDesktopApp({super.key});

  @override
  State<ShiguangDesktopApp> createState() => _ShiguangDesktopAppState();
}

class _ShiguangDesktopAppState extends State<ShiguangDesktopApp> {
  late final Discoverability _discoverability;
  StreamSubscription<void>? _trayToggleSub;
  bool _ready = false;

  @override
  void initState() {
    super.initState();

    _discoverability = Discoverability(prefs: const DiscoverabilityPrefsAdapter());
    Discoverability.instance = _discoverability;

    // 托盘菜单里的「可被发现」和界面上的开关是同一件事，走同一个控制器。
    _trayToggleSub = TrayBridge.instance.onToggleDiscoverable.listen((_) {
      unawaited(_discoverability.toggle());
    });

    _boot();
  }

  Future<void> _boot() async {
    await _discoverability.load();

    final name = await DeviceName.resolve();
    await ReceiveEngine.instance.start(deviceName: name);

    if (mounted) setState(() => _ready = true);
  }

  @override
  void dispose() {
    _trayToggleSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ferry',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      darkTheme: AppTheme.build(dark: true),
      themeMode: ThemeMode.system,
      // 确认弹窗挂在根部：请求可能在任何页面到达。
      home: PeerRequestGate(
        child: _ready ? const ShellPage() : const _Booting(),
      ),
    );
  }
}

/// 启动期间的一小段占位：读设置 + 起监听通常只有几十毫秒。
class _Booting extends StatelessWidget {
  const _Booting();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2.2),
        ),
      ),
    );
  }
}
