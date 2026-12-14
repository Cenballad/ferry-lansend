import 'dart:async';

import 'package:flutter/material.dart';

import 'core/android_pick.dart';
import 'core/app_prefs.dart';
import 'core/device_name.dart';
import 'core/dirs_flutter.dart';
import 'core/discoverability.dart';
import 'core/privacy.dart';
import 'core/receiver.dart';
import 'ui/crash.dart';
import 'ui/peer_request.dart';
import 'ui/privacy_page.dart';
import 'ui/send_page.dart';
import 'ui/shell.dart';
import 'ui/system_bars.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  installCrashHandlers();

  // 一次性探针：只有带 --dart-define=ALBUM_PROBE=true 编译时才跑，
  // 用来验证"应用自己能看到几个相册"。正常构建里这段代码等于不存在。
  if (const bool.fromEnvironment('ALBUM_PROBE')) {
    unawaited(_probeAlbums());
  }

  // 传输引擎需要路径插件，插件在 ensureInitialized 之后才可用，放这里注入。
  configureEngines(FlutterDirs());

  runApp(const PelicanApp());
}

/// 把本机能看到的相册个数打到 logcat（配合 `adb logcat -s flutter` 读）。
Future<void> _probeAlbums() async {
  final images = await const AndroidPicker().listAlbums();
  debugPrint('ALBUM_PROBE image albums=${images?['albumCount']} total=${images?['total']}');
  for (final item in (images?['albums'] as List<Object?>? ?? const [])) {
    if (item is Map) {
      debugPrint('ALBUM_PROBE   ${item['name']} = ${item['count']}');
    }
  }
  final videos = await const AndroidPicker().listAlbums(type: 'video');
  debugPrint('ALBUM_PROBE video albums=${videos?['albumCount']} total=${videos?['total']}');
}

/// 持有全局的「可被发现」控制器，并把应用生命周期接上去。
///
/// 为什么需要它：监听时机不再由"是否停在接收页"决定，而是由
/// **应用是否在前台**决定。这样用户在首页也能被搜到。
class PelicanApp extends StatefulWidget {
  const PelicanApp({super.key});

  @override
  State<PelicanApp> createState() => _PelicanAppState();
}

class _PelicanAppState extends State<PelicanApp> with WidgetsBindingObserver {
  late final Discoverability _discoverability;
  late final AppPrefs _prefs;
  bool _ready = false;
  bool _privacyAccepted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final dirs = FlutterDirs();
    _prefs = AppPrefs(dirs);
    _discoverability = Discoverability(prefs: _prefs);
    Discoverability.instance = _discoverability;

    _boot();
  }

  Future<void> _boot() async {
    // 先读用户设置，再启动监听，避免用默认值闪一下。
    await _discoverability.load();

    // 隐私政策同意状态：没同意过就先停在同意页，不让进主界面。
    final accepted = await _prefs.privacyAccepted(kPrivacyPolicyVersion);

    // 收件箱兜底清理：删掉过期（7 天）和超额度的**已导出**副本，
    // 未导出的永远不动。跑在启动早期、不 await，不拖慢首屏。
    unawaited(ReceiveEngine.instance.cleanupExported());

    final name = await DeviceName.resolve();
    await ReceiveEngine.instance.start(deviceName: name);
    // 引擎起来之后再确认一次：确保"可被发现"从一开始就是生效的，
    // 而不是等用户去拨一下开关才生效。
    _discoverability.applyNow();

    if (mounted) {
      setState(() {
        _privacyAccepted = accepted;
        _ready = true;
      });
    }
  }

  /// 用户点了「同意并继续」：记下同意的政策版本，再进主界面。
  Future<void> _acceptPrivacy() async {
    await _prefs.acceptPrivacy(kPrivacyPolicyVersion);
    if (!mounted) return;
    setState(() => _privacyAccepted = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 只认 paused / resumed。
    //
    // **不能把 inactive 当后台**：Android 在弹权限框、拉通知栏时都会发
    // inactive，拿它当"进后台"会出现"弹个框就搜不到了"的怪行为。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      _discoverability.setLifecycle(state);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ferry',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      // 让系统栏图标颜色跟随主题。
      builder: (context, child) {
        SystemBars.apply(context);
        return child ?? const SizedBox.shrink();
      },
      // 确认弹窗挂在根部：请求可能在任何页面到达。
      home: PeerRequestGate(
        child: !_ready
            ? const _Booting()
            : (_privacyAccepted
                ? const ShellPage()
                : PrivacyGate(onAccept: _acceptPrivacy)),
      ),
    );
  }
}

/// 启动期间的一小段占位：读设置 + 起监听通常只有几十毫秒，
/// 但真机上偶发慢一点，给个中性画面比闪一下白屏好。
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
