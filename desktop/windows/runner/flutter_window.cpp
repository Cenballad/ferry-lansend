#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "tray_icon.h"

namespace {

// Dart 侧控制托盘用的通道。
constexpr const char* kTrayChannel = "shiguang/tray";

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  SetUpTray();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetUpTray() {
  auto& tray = TrayIcon::Instance();
  tray.Create(GetHandle(), GetModuleHandle(nullptr));

  // 托盘菜单里的动作转发给 Dart，由它统一决定（避免 C++ 和 Dart 各持一份状态）。
  tray.SetCallbacks(
      [this]() { TrayIcon::Instance().ShowOwnerWindow(); },
      [this]() {
        if (tray_channel_) {
          tray_channel_->InvokeMethod(
              "onToggleDiscoverable",
              std::make_unique<flutter::EncodableValue>());
        }
      },
      [this]() {
        // 真退出：先摘掉托盘图标，再正常关窗口。
        TrayIcon::Instance().Destroy();
        tray_quitting_ = true;
        ::PostMessageW(GetHandle(), WM_CLOSE, 0, 0);
      });

  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kTrayChannel,
          &flutter::StandardMethodCodec::GetInstance());

  tray_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        auto& icon = TrayIcon::Instance();
        const std::string& method = call.method_name();

        if (method == "setDiscoverable") {
          // 托盘菜单的勾选状态跟着 Dart 走，两边始终一致。
          const auto* value = std::get_if<bool>(call.arguments());
          icon.SetDiscoverable(value != nullptr && *value);
          result->Success();
        } else if (method == "setTooltip") {
          const auto* text = std::get_if<std::string>(call.arguments());
          if (text != nullptr) {
            icon.SetTooltip(std::wstring(text->begin(), text->end()));
          }
          result->Success();
        } else if (method == "show") {
          icon.ShowOwnerWindow();
          result->Success();
        } else if (method == "isSupported") {
          // 托盘是 Windows 专属能力，Dart 侧据此决定是否显示相关设置。
          result->Success(flutter::EncodableValue(icon.active()));
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::OnDestroy() {
  TrayIcon::Instance().Destroy();
  tray_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  // 托盘消息优先处理。
  LRESULT tray_result = 0;
  if (TrayIcon::Instance().HandleMessage(hwnd, message, wparam, lparam,
                                         &tray_result)) {
    return tray_result;
  }

  switch (message) {
    case WM_CLOSE:
      // 点 X 不退出，改成藏进托盘——Dart 引擎继续跑，监听也继续，
      // 这样对方仍然能搜到本机。真正退出走托盘菜单的「退出」。
      if (!tray_quitting_ && TrayIcon::Instance().HandleClose()) {
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

