#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <windows.h>

#include <functional>
#include <string>

// 系统托盘图标。
//
// 为什么自己写而不是用 tray_manager：那个包 0.8.0 走的是 nativeapi 那套新架构，
// 但 nativeapi / cnativeapi 都没有可编译的 Windows 原生代码，Flutter 因此
// 根本没把它注册成 Windows 插件（.flutter-plugins-dependencies 的 windows
// 列表里没有它）。用它会在运行期直接失败。
//
// 这里只用 Win32 的 Shell_NotifyIcon，几十行就够，也不用跟着第三方包走。
class TrayIcon {
 public:
  static TrayIcon& Instance();

  // 创建托盘图标。|owner| 用于接收托盘回调消息，|instance| 用来加载图标资源。
  void Create(HWND owner, HINSTANCE instance);
  void Destroy();

  // 是否已经挂在托盘上（也就是"关窗口只是隐藏"的开关）。
  bool active() const { return active_; }

  // 悬停提示文字。要让用户一眼看出程序还在跑、当前状态是什么。
  void SetTooltip(const std::wstring& text);

  // 菜单里「可被发现」的勾选状态。
  void SetDiscoverable(bool value);

  // 用户点菜单项时的回调。
  void SetCallbacks(std::function<void()> on_open,
                    std::function<void()> on_toggle_discoverable,
                    std::function<void()> on_quit);

  // 把窗口显到最前（托盘菜单「打开主界面」用）。
  void ShowOwnerWindow();

  // 拦截窗口关闭：返回 true 表示这次关闭已被处理（改成隐藏）。
  bool HandleClose();

  // 处理托盘相关消息；返回 true 表示消息已被消费。
  bool HandleMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
                     LRESULT* result);

 private:
  TrayIcon() = default;

  void ShowContextMenu();

  static constexpr UINT kTrayCallbackMessage = WM_APP + 1;
  static constexpr int kCmdOpen = 40001;
  static constexpr int kCmdToggleDiscoverable = 40002;
  static constexpr int kCmdQuit = 40003;

  HWND owner_ = nullptr;
  HINSTANCE instance_ = nullptr;
  bool active_ = false;
  bool discoverable_ = false;

  std::function<void()> on_open_;
  std::function<void()> on_toggle_discoverable_;
  std::function<void()> on_quit_;
};

#endif  // RUNNER_TRAY_ICON_H_
