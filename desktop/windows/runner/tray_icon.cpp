#include "tray_icon.h"

#include <shellapi.h>

#include "resource.h"

namespace {

// 托盘图标在任务栏里的唯一标识。同一个进程固定用一个 id 即可。
constexpr UINT kTrayIconId = 1;

// 用这个字符串做窗口属性标记，避免重复创建。
constexpr const wchar_t* kTooltipDefault = L"Ferry";

}  // namespace

TrayIcon& TrayIcon::Instance() {
  static TrayIcon instance;
  return instance;
}

void TrayIcon::Create(HWND owner, HINSTANCE instance) {
  if (active_) return;
  owner_ = owner;
  instance_ = instance;

  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = owner_;
  data.uID = kTrayIconId;
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  data.uCallbackMessage = kTrayCallbackMessage;
  // 复用 exe 自带的图标资源，不额外加载文件。
  data.hIcon = static_cast<HICON>(
      ::LoadImageW(instance_, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, 0, 0,
                   LR_DEFAULTSIZE | LR_SHARED));
  ::wcsncpy_s(data.szTip, kTooltipDefault, _TRUNCATE);

  if (::Shell_NotifyIconW(NIM_ADD, &data)) {
    active_ = true;
  }
}

void TrayIcon::Destroy() {
  if (!active_) return;
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = owner_;
  data.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  active_ = false;
}

void TrayIcon::SetTooltip(const std::wstring& text) {
  if (!active_) return;
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = owner_;
  data.uID = kTrayIconId;
  data.uFlags = NIF_TIP;
  ::wcsncpy_s(data.szTip, text.c_str(), _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &data);
}

void TrayIcon::SetDiscoverable(bool value) { discoverable_ = value; }

void TrayIcon::SetCallbacks(std::function<void()> on_open,
                            std::function<void()> on_toggle_discoverable,
                            std::function<void()> on_quit) {
  on_open_ = std::move(on_open);
  on_toggle_discoverable_ = std::move(on_toggle_discoverable);
  on_quit_ = std::move(on_quit);
}

void TrayIcon::ShowOwnerWindow() {
  if (!owner_) return;
  // 先恢复（可能被最小化），再置前并抢焦点。
  ::ShowWindow(owner_, SW_RESTORE);
  ::SetForegroundWindow(owner_);
  ::BringWindowToTop(owner_);
}

bool TrayIcon::HandleClose() {
  // 托盘常驻时，"关闭"只隐藏窗口——Dart 引擎继续跑，监听也继续，
  // 这样对方还能搜到本机。真正退出走托盘菜单里的「退出」。
  if (!active_ || !owner_) return false;
  ::ShowWindow(owner_, SW_HIDE);
  return true;
}

bool TrayIcon::HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                             LPARAM lparam, LRESULT* result) {
  if (message != kTrayCallbackMessage) return false;

  switch (LOWORD(lparam)) {
    case WM_LBUTTONUP:
      // 左键单击：把窗口叫回来，这是最直觉的动作。
      if (on_open_) on_open_();
      *result = 0;
      return true;
    case WM_RBUTTONUP:
    case WM_CONTEXTMENU:
      ShowContextMenu();
      *result = 0;
      return true;
  }
  return false;
}

void TrayIcon::ShowContextMenu() {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;

  ::AppendMenuW(menu, MF_STRING, kCmdOpen, L"打开主界面");
  ::AppendMenuW(menu, MF_STRING | (discoverable_ ? MF_CHECKED : MF_UNCHECKED),
                kCmdToggleDiscoverable, L"可被发现");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kCmdQuit, L"退出");

  // 托盘菜单必须先把窗口设为前台，否则点别处菜单不会消失。
  ::SetForegroundWindow(owner_);

  POINT cursor{};
  ::GetCursorPos(&cursor);

  // 用 TPM_RETURNCMD 直接拿到用户点了哪一项，省掉转发 WM_COMMAND 的绕路。
  const int command = ::TrackPopupMenu(
      menu, TPM_RIGHTBUTTON | TPM_RETURNCMD, cursor.x, cursor.y, 0, owner_,
      nullptr);

  // 官方推荐：菜单关闭后补一个空消息，避免菜单卡住。
  ::PostMessageW(owner_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  switch (command) {
    case kCmdOpen:
      if (on_open_) on_open_();
      break;
    case kCmdToggleDiscoverable:
      if (on_toggle_discoverable_) on_toggle_discoverable_();
      break;
    case kCmdQuit:
      if (on_quit_) on_quit_();
      break;
    default:
      break;
  }
}

