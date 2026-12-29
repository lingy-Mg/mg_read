#include "flutter_window.h"
#include "local_import_bridge.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr wchar_t kSettings[] = L"Software\\MgRead";

// Keep the original DPI to avoid rounding the frame on every restart.
struct WindowSize {
  int width;
  int height;
  UINT dpi;
};

void RestoreSizeAndCenter(HWND hwnd) {
  RECT frame{};
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetWindowRect(hwnd, &frame) ||
      !GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY),
                      &monitor)) {
    return;
  }
  int width = frame.right - frame.left;
  int height = frame.bottom - frame.top;
  WindowSize saved{};
  DWORD bytes = sizeof(saved);
  if (RegGetValueW(HKEY_CURRENT_USER, kSettings, L"WindowSize", RRF_RT_REG_BINARY,
                   nullptr, &saved, &bytes) == ERROR_SUCCESS &&
      bytes == sizeof(saved) && saved.dpi > 0 && saved.dpi <= INT_MAX) {
    const int dpi = static_cast<int>(GetDpiForWindow(hwnd));
    const int old_dpi = static_cast<int>(saved.dpi);
    const int w = MulDiv(saved.width, dpi, old_dpi);
    const int h = MulDiv(saved.height, dpi, old_dpi);
    if (w > 0 && h > 0) {
      width = w;
      height = h;
    }
  }
  const RECT& work = monitor.rcWork;
  const int available_width = work.right - work.left;
  const int available_height = work.bottom - work.top;
  if (width > available_width) width = available_width;
  if (height > available_height) height = available_height;
  SetWindowPos(hwnd, nullptr, work.left + (available_width - width) / 2,
               work.top + (available_height - height) / 2, width, height,
               SWP_NOACTIVATE | SWP_NOZORDER);
}

void SaveNormalSize(HWND hwnd) {
  RECT frame{};
  if (IsIconic(hwnd) || IsZoomed(hwnd) ||
      !(GetWindowLongPtr(hwnd, GWL_STYLE) & WS_CAPTION) ||
      !GetWindowRect(hwnd, &frame)) {
    return;
  }
  const WindowSize size{static_cast<int>(frame.right - frame.left),
                        static_cast<int>(frame.bottom - frame.top),
                        GetDpiForWindow(hwnd)};
  RegSetKeyValueW(HKEY_CURRENT_USER, kSettings, L"WindowSize", REG_BINARY,
                  &size, sizeof(size));
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool remember_size)
    : project_(project), remember_size_(remember_size) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  if (remember_size_) RestoreSizeAndCenter(GetHandle());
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
  AttachLocalImportBridge(flutter_controller_->engine(), GetHandle());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  DetachLocalImportBridge();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (HandleLocalImportMessage(hwnd, message, wparam, lparam)) return 0;
  // In-app restarts can exit without a WM_CLOSE.
  if (remember_size_ && (message == WM_EXITSIZEMOVE || message == WM_CLOSE)) {
    SaveNormalSize(hwnd);
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
