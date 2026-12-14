#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// 单实例：命名互斥体 + 把已有窗口叫回前台。
//
// 为什么必须有：点 X 只是把窗口藏进托盘，进程和监听都还在跑。用户以为
// "关掉了"，再双击一次桌面图标就会起第二个 Ferry —— 两个进程抢同一个
// 监听端口，托盘里多一个图标，任务栏也多一个窗口。
// 现在的行为：后启动的那个立刻退出，并把已经在跑的那个窗口拉回前台，
// 跟用户按"打开它"的预期一致。
constexpr wchar_t kSingleInstanceMutex[] = L"Local\\Ferry-SingleInstance-6C1D";
constexpr wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kWindowTitle[] = L"Ferry";
constexpr wchar_t kExecutableName[] = L"Ferry.exe";

// 判断某个窗口是不是 Ferry 自己的主窗口。
//
// 只看类名不够——任何 Flutter Windows 应用的窗口类名都是同一个；
// 只看标题也不稳——以后标题要是跟着状态变化就失效了。
// 所以先看标题，认不出来再查拥有该窗口的进程可执行文件名。
bool IsFerryWindow(HWND hwnd) {
  if (hwnd == nullptr) return false;

  wchar_t title[64] = {};
  if (::GetWindowTextW(hwnd, title, 64) > 0 &&
      ::lstrcmpiW(title, kWindowTitle) == 0) {
    return true;
  }

  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  if (pid == 0) return false;

  HANDLE process = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (process == nullptr) return false;

  wchar_t path[MAX_PATH] = {};
  DWORD size = MAX_PATH;
  bool matches = false;
  if (::QueryFullProcessImageNameW(process, 0, path, &size)) {
    const wchar_t* base = path;
    for (const wchar_t* p = path; *p != L'\0'; ++p) {
      if (*p == L'\\' || *p == L'/') base = p + 1;
    }
    matches = ::lstrcmpiW(base, kExecutableName) == 0;
  }
  ::CloseHandle(process);
  return matches;
}

struct FindContext {
  HWND found = nullptr;
};

BOOL CALLBACK FindFerryWindowProc(HWND hwnd, LPARAM lparam) {
  wchar_t class_name[128] = {};
  if (::GetClassNameW(hwnd, class_name, 128) == 0) return TRUE;
  if (::lstrcmpiW(class_name, kWindowClassName) != 0) return TRUE;
  if (!IsFerryWindow(hwnd)) return TRUE;
  reinterpret_cast<FindContext*>(lparam)->found = hwnd;
  return FALSE;  // 找到了就不用再枚举
}

// 把已经在运行的实例叫回前台。找不到窗口返回 false ——
// 对方可能刚启动、窗口还没建好，调用方会短暂重试。
bool ActivateExistingInstance() {
  FindContext ctx;
  ::EnumWindows(FindFerryWindowProc, reinterpret_cast<LPARAM>(&ctx));
  if (ctx.found == nullptr) return false;

  // 藏在托盘时窗口是 SW_HIDE，SW_RESTORE 会把它重新显示出来；
  // 被最小化时也走同一条路。
  if (::IsIconic(ctx.found)) {
    ::ShowWindow(ctx.found, SW_RESTORE);
  } else {
    ::ShowWindow(ctx.found, SW_SHOW);
  }
  ::BringWindowToTop(ctx.found);
  ::SetForegroundWindow(ctx.found);

  // 从别的进程抢前台时，Windows 常常只允许"闪一下任务栏"而不真的置前。
  // 把自己的输入队列临时挂到当前前台线程上，才能稳定地把窗口顶到最前。
  if (::GetForegroundWindow() != ctx.found) {
    DWORD foreground_thread =
        ::GetWindowThreadProcessId(::GetForegroundWindow(), nullptr);
    DWORD target_thread = ::GetWindowThreadProcessId(ctx.found, nullptr);
    if (foreground_thread != 0 && target_thread != 0 &&
        foreground_thread != target_thread) {
      ::AttachThreadInput(foreground_thread, target_thread, TRUE);
      ::SetForegroundWindow(ctx.found);
      ::AttachThreadInput(foreground_thread, target_thread, FALSE);
    }
  }
  return true;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 单实例检查放在最前面：第二个实例连窗口都不建就直接退出，
  // 用户看不到任何闪一下的空窗口。
  //
  // 互斥体句柄故意不关：它要在整个进程生命周期内一直持有，
  // 进程结束时由系统释放，那时才代表"真的没有实例在跑了"。
  HANDLE instance_mutex = ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  if (instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    // 已有实例在跑：把它叫回来。最多等 2 秒，覆盖"对方刚启动、
    // 窗口还没创建完"这个很短的窗口期。
    for (int attempt = 0; attempt < 20; ++attempt) {
      if (ActivateExistingInstance()) break;
      ::Sleep(100);
    }
    ::CloseHandle(instance_mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);

  // 注意这里的数值是**逻辑像素**：Win32Window::Create 内部会按显示器 DPI
  // 自动乘 scale_factor 转成物理像素（见 win32_window.cpp 的 Scale 调用）。
  //
  // 因此不要在这里自己再乘一次 DPI，否则高缩放屏上窗口会超出屏幕、
  // 界面右侧被裁掉。若显示器逻辑尺寸不足，系统仍会把窗口限制在可见区域内。
  //
  // 高度取 820 而不是 700：CreateWindow 的尺寸是**整个窗口**（含标题栏和边框），
  // 标题栏约占 32 逻辑像素，所以 700 的窗口实际只有约 668 的内容区高度，
  // 而首页内容约 690 —— 正好差一点，于是默认打开就多出一条滚动条。
  // 820 留出余量，打开即可看全，不用滚。
  Win32Window::Size size(1040, 820);

  if (!window.Create(L"Ferry", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
