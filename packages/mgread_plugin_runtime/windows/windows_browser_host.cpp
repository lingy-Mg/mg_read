#include "windows_browser_host.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <mutex>
#include <utility>
#include <vector>

namespace mgread_plugin_runtime {
namespace {

constexpr wchar_t kWindowClass[] = L"MgReadBrowserSessionWindow";
constexpr int kToolbarHeight = 62;
constexpr UINT_PTR kHiddenInputTimer = 1;

int64_t UnixMillis() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch()).count();
}
constexpr COLORREF kHeaderColor = RGB(255, 255, 255);
constexpr COLORREF kAddressColor = RGB(244, 247, 251);
constexpr COLORREF kBorderColor = RGB(226, 232, 240);
constexpr COLORREF kBodyColor = RGB(71, 85, 105);

std::wstring Utf8ToWide(const std::string& value) {
  if (value.empty()) return {};
  const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                        value.data(), static_cast<int>(value.size()),
                                        nullptr, 0);
  if (count <= 0) return {};
  std::wstring output(count, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
                      static_cast<int>(value.size()), output.data(), count);
  return output;
}

std::string WideToUtf8(const wchar_t* value) {
  if (value == nullptr || *value == L'\0') return {};
  const int length = static_cast<int>(wcslen(value));
  const int count = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value,
                                        length, nullptr, 0, nullptr, nullptr);
  if (count <= 0) return {};
  std::string output(count, '\0');
  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value, length,
                      output.data(), count, nullptr, nullptr);
  return output;
}

const flutter::EncodableValue* Find(const flutter::EncodableMap& map,
                                    const char* key) {
  const auto found = map.find(flutter::EncodableValue(key));
  return found == map.end() ? nullptr : &found->second;
}

const std::string* FindString(const flutter::EncodableMap& map,
                              const char* key) {
  const auto* value = Find(map, key);
  return value == nullptr ? nullptr : std::get_if<std::string>(value);
}

const flutter::EncodableMap* FindMap(const flutter::EncodableMap& map,
                                    const char* key) {
  const auto* value = Find(map, key);
  return value == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(value);
}

const flutter::EncodableList* FindList(const flutter::EncodableMap& map,
                                      const char* key) {
  const auto* value = Find(map, key);
  return value == nullptr ? nullptr : std::get_if<flutter::EncodableList>(value);
}

bool FindBool(const flutter::EncodableMap& map, const char* key,
              bool fallback = false) {
  const auto* value = Find(map, key);
  const auto* result = value == nullptr ? nullptr : std::get_if<bool>(value);
  return result == nullptr ? fallback : *result;
}

int64_t FindInt64(const flutter::EncodableMap& map, const char* key,
                  int64_t fallback = -1) {
  const auto* value = Find(map, key);
  if (value == nullptr) return fallback;
  if (const auto* number = std::get_if<int64_t>(value)) return *number;
  if (const auto* number = std::get_if<int32_t>(value)) return *number;
  return fallback;
}

double FindDouble(const flutter::EncodableMap& map, const char* key,
                  double fallback = -1.0) {
  const auto* value = Find(map, key);
  if (value == nullptr) return fallback;
  if (const auto* number = std::get_if<double>(value)) return *number;
  if (const auto* number = std::get_if<int64_t>(value)) {
    return static_cast<double>(*number);
  }
  if (const auto* number = std::get_if<int32_t>(value)) {
    return static_cast<double>(*number);
  }
  return fallback;
}

std::string NewSessionId() {
  GUID guid{};
  if (FAILED(CoCreateGuid(&guid))) return {};
  wchar_t value[40]{};
  if (StringFromGUID2(guid, value, 40) <= 0) return {};
  return WideToUtf8(value);
}

void SafeError(const std::shared_ptr<MethodResult>& result,
               const std::string& code) {
  result->Error(code, "The Windows browser session could not complete the operation.");
}

// Observe DOM identity only. Text and key data never enter this script.
// A single weak reference follows reflow but cannot match a replacement node.
std::string HiddenTargetScript(const flutter::EncodableMap& args) {
  const auto id = FindInt64(args, "targetId");
  const auto* action = FindString(args, "action");
  if (!action || id < 1) return {};
  const std::string prefix = "(()=>{const nonce='" + std::to_string(id) + "';";
  if (*action == "clear") {
    return prefix + "const k=Symbol.for('mgread.webview.tap');"
                    "if(globalThis[k]?.nonce===nonce)delete globalThis[k];return true})()";
  }
  if (*action == "capture") {
    const auto x = FindDouble(args, "x");
    const auto y = FindDouble(args, "y");
    if (!std::isfinite(x) || !std::isfinite(y) || x < 0 || y < 0) return {};
    return prefix + "const x=" + std::to_string(x) + ",y=" + std::to_string(y) +
        R"JS(;
        const key=Symbol.for('mgread.webview.tap');
        delete globalThis[key];
        let hit=document.elementFromPoint(x,y);
        while(hit && hit.shadowRoot) {
          const child=hit.shadowRoot.elementFromPoint(x,y);
          if(child===hit) return false;
          hit=child;
        }
        if(!hit) return false;
        let target=hit.closest('label')?.control || hit;
        while(target.isContentEditable && target.parentElement?.isContentEditable) target=target.parentElement;
        const editor=target.isContentEditable || target.tagName==='INPUT' || target.tagName==='TEXTAREA';
        if(!editor) target=target.closest('button,a[href],[tabindex]') || target;
        globalThis[key]={nonce:nonce,
          nodes:new WeakSet([target]),allowBody:!editor};
        return true;
        })())JS";
  }
  if (*action != "text" && *action != "key") return {};
  return prefix + "const text=" + (*action == "text" ? "true;" : "false;") +
      R"JS(
        const saved=globalThis[Symbol.for('mgread.webview.tap')];
        if(!saved || saved.nonce!==nonce) return false;
        let active=document.activeElement;
        while(active?.shadowRoot?.activeElement) active=active.shadowRoot.activeElement;
        if(!active || active.tagName==='IFRAME' || active.tagName==='FRAME') return false;
        if(!text && active===document.body && !active.isContentEditable) return saved.allowBody;
        if(!saved.nodes.has(active)) return false;
        const editor=active.isContentEditable || active.tagName==='INPUT' || active.tagName==='TEXTAREA';
        return !text || (editor && !active.disabled && !active.readOnly);
      })())JS";
}

// WebView input may belong to a different GUI thread. A hung target must
// not permanently block the STA's message pump or host shutdown.
bool SendInputMessage(HWND window, UINT message, WPARAM key, LPARAM data) {
  return SendMessageTimeoutW(window, message, key, data,
                             SMTO_ABORTIFHUNG | SMTO_ERRORONEXIT, 250,
                             nullptr) != 0;
}

template <typename T>
Microsoft::WRL::ComPtr<T> Query(Microsoft::WRL::ComPtr<ICoreWebView2> webview) {
  Microsoft::WRL::ComPtr<T> result;
  if (webview != nullptr) webview.As(&result);
  return result;
}

HWND FocusedWebViewTarget(HWND input) {
  // The child that owns keyboard focus may be on a WebView2 GUI thread.
  // Never redirect focus to the browser from the address bar or another app.
  GUITHREADINFO info{};
  info.cbSize = sizeof(info);
  if (!GetGUIThreadInfo(0, &info) || info.hwndFocus == nullptr ||
      !IsWindowVisible(info.hwndFocus)) {
    return nullptr;
  }
  return info.hwndFocus == input || IsChild(input, info.hwndFocus)
             ? info.hwndFocus
             : nullptr;
}

HWND FindWebViewWindow(HWND parent) {
  for (HWND child = GetWindow(parent, GW_CHILD); child != nullptr;
       child = GetWindow(child, GW_HWNDNEXT)) {
    wchar_t class_name[128]{};
    GetClassName(child, class_name, ARRAYSIZE(class_name));
    if (wcsstr(class_name, L"Chrome_WidgetWin") != nullptr) return child;
    if (const HWND nested = FindWebViewWindow(child); nested != nullptr) {
      return nested;
    }
  }
  return nullptr;
}

}  // namespace

struct WindowsBrowserHost::Session {
  std::string plugin_id;
  std::wstring plugin_name;
  std::string session_id;
  std::wstring profile_path;
  HWND window = nullptr;
  bool disposed = false;
  HWND url_text = nullptr;
  HWND input_window = nullptr;
  UINT dpi = 96;
  HFONT body_font = nullptr;
  HBRUSH header_brush = nullptr;
  HBRUSH address_brush = nullptr;
  Microsoft::WRL::ComPtr<ICoreWebView2Environment> environment;
  Microsoft::WRL::ComPtr<ICoreWebView2Controller> controller;
  Microsoft::WRL::ComPtr<ICoreWebView2> webview;
  struct HiddenInput {
    std::shared_ptr<MethodResult> result;
    std::shared_ptr<MethodResult> stop;
    int64_t deadline;
    std::wstring method;
    std::wstring release;
    bool failed = false;
  };
  std::shared_ptr<HiddenInput> hidden_input;

  void FinishHiddenInput(const char* error = nullptr) {
    auto action = std::move(hidden_input);
    if (!action) return;
    KillTimer(window, kHiddenInputTimer);
    // A lost press callback must not leave a held button on a live page.
    // The normal path takes release before submitting it, so it cannot repeat.
    if (!disposed && !action->release.empty() && webview) {
      webview->CallDevToolsProtocolMethod(
          action->method.c_str(), action->release.c_str(),
          Microsoft::WRL::Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
              [](HRESULT, LPCWSTR) -> HRESULT { return S_OK; }).Get());
    }
    if (action->stop) error = "cancelled";
    if (error) SafeError(action->result, error);
    else if (action->failed) SafeError(action->result, "plugin_execution_failed");
    else action->result->Success();
    if (action->stop) action->stop->Success();
  }

  // WebView2 can process CDP messages out of order. Chain the two callbacks
  // on the owning STA without waiting on Flutter or pumping a nested loop.
  static void SendHiddenStep(const SessionPtr& session, const std::wstring& params) {
    const auto action = session->hidden_input;
    const auto callback = Microsoft::WRL::Callback<
        ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
        [weak = std::weak_ptr<Session>(session), action](
            HRESULT error, LPCWSTR value) -> HRESULT {
          const auto owner = weak.lock();
          if (!owner || owner->hidden_input != action) return S_OK;
          if (FAILED(error) || !value) action->failed = true;
          if (!action->release.empty()) {
            const auto up = std::exchange(action->release, std::wstring());
            SendHiddenStep(owner, up);
          } else {
            owner->FinishHiddenInput(UnixMillis() >= action->deadline ? "timeout" : nullptr);
          }
          return S_OK;
        });
    if (FAILED(session->webview->CallDevToolsProtocolMethod(
            action->method.c_str(), params.c_str(), callback.Get())) &&
        session->hidden_input == action) {
      // A synchronous failure did not enqueue a press.
      action->release.clear();
      session->FinishHiddenInput("plugin_execution_failed");
    }
  }

  ~Session() {
    if (body_font != nullptr) DeleteObject(body_font);
    if (header_brush != nullptr) DeleteObject(header_brush);
    if (address_brush != nullptr) DeleteObject(address_brush);
  }

  int Scale(int value) const {
    return MulDiv(value, static_cast<int>(dpi), 96);
  }

  int ToolbarHeight() const { return Scale(kToolbarHeight); }

  void RecreateFonts() {
    if (body_font != nullptr) DeleteObject(body_font);
    body_font = CreateFontW(-Scale(13), 0, 0, 0, FW_NORMAL, FALSE, FALSE,
                            FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                            CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                            DEFAULT_PITCH | FF_DONTCARE, L"Segoe UI");
    if (url_text != nullptr) {
      SendMessage(url_text, WM_SETFONT, reinterpret_cast<WPARAM>(body_font),
                  TRUE);
    }
  }

  void DrawRoundedRect(HDC device_context, const RECT& bounds, int radius,
                       COLORREF fill_color, COLORREF border_color) const {
    const HBRUSH brush = CreateSolidBrush(fill_color);
    const HPEN pen = CreatePen(PS_SOLID, std::max(1, Scale(1)), border_color);
    const auto old_brush = SelectObject(device_context, brush);
    const auto old_pen = SelectObject(device_context, pen);
    RoundRect(device_context, bounds.left, bounds.top, bounds.right,
              bounds.bottom, radius, radius);
    SelectObject(device_context, old_pen);
    SelectObject(device_context, old_brush);
    DeleteObject(pen);
    DeleteObject(brush);
  }

  void PaintToolbar(HDC device_context) const {
    RECT bounds{};
    GetClientRect(window, &bounds);
    RECT header_bounds{0, 0, bounds.right, ToolbarHeight()};
    FillRect(device_context, &header_bounds, header_brush);

    RECT address_bounds{Scale(16), Scale(12),
                        std::max<LONG>(Scale(16), bounds.right - Scale(16)),
                        Scale(47)};
    DrawRoundedRect(device_context, address_bounds, Scale(12), kAddressColor,
                    kBorderColor);

    const HPEN icon_pen =
        CreatePen(PS_SOLID, std::max(1, Scale(1)), kBodyColor);
    const auto old_pen = SelectObject(device_context, icon_pen);
    const auto old_brush =
        SelectObject(device_context, GetStockObject(NULL_BRUSH));
    Ellipse(device_context, Scale(25), Scale(22), Scale(39), Scale(36));
    MoveToEx(device_context, Scale(27), Scale(29), nullptr);
    LineTo(device_context, Scale(37), Scale(29));
    MoveToEx(device_context, Scale(32), Scale(22), nullptr);
    LineTo(device_context, Scale(32), Scale(36));
    SelectObject(device_context, old_brush);
    SelectObject(device_context, old_pen);
    DeleteObject(icon_pen);

    RECT separator{0, ToolbarHeight() - std::max(1, Scale(1)), bounds.right,
                   ToolbarHeight()};
    const HBRUSH separator_brush = CreateSolidBrush(kBorderColor);
    FillRect(device_context, &separator, separator_brush);
    DeleteObject(separator_brush);
  }

  void Resize() const {
    if (window == nullptr) return;
    RECT bounds{};
    GetClientRect(window, &bounds);
    if (url_text != nullptr) {
      MoveWindow(url_text, Scale(48), Scale(19),
                 std::max(0L, bounds.right - Scale(68)), Scale(22), TRUE);
    }
    if (controller != nullptr) {
      RECT browser_bounds{0, ToolbarHeight(), bounds.right,
                          std::max<LONG>(ToolbarHeight(), bounds.bottom)};
      controller->put_Bounds(browser_bounds);
    }
    InvalidateRect(window, nullptr, FALSE);
  }

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) {
    auto* session = reinterpret_cast<Session*>(
        GetWindowLongPtr(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      const auto* create = reinterpret_cast<CREATESTRUCT*>(lparam);
      session = static_cast<Session*>(create->lpCreateParams);
      SetWindowLongPtr(window, GWLP_USERDATA,
                       reinterpret_cast<LONG_PTR>(session));
    }
    switch (message) {
      case WM_TIMER:
        if (wparam == kHiddenInputTimer && session && session->hidden_input &&
            UnixMillis() >= session->hidden_input->deadline) {
          session->FinishHiddenInput("timeout");
        }
        return 0;
      case WM_CLOSE:
        ShowWindow(window, SW_HIDE);
        return 0;
      case WM_SIZE:
        if (session != nullptr) session->Resize();
        return 0;
      case WM_DPICHANGED:
        if (session != nullptr) {
          session->dpi = HIWORD(wparam);
          session->RecreateFonts();
          const auto* suggested = reinterpret_cast<RECT*>(lparam);
          SetWindowPos(window, nullptr, suggested->left, suggested->top,
                       suggested->right - suggested->left,
                       suggested->bottom - suggested->top,
                       SWP_NOACTIVATE | SWP_NOZORDER);
          session->Resize();
        }
        return 0;
      case WM_PAINT:
        if (session != nullptr) {
          PAINTSTRUCT paint{};
          const HDC device_context = BeginPaint(window, &paint);
          session->PaintToolbar(device_context);
          EndPaint(window, &paint);
          return 0;
        }
        break;
      case WM_CTLCOLOREDIT:
        if (session != nullptr &&
            reinterpret_cast<HWND>(lparam) == session->url_text) {
          const HDC device_context = reinterpret_cast<HDC>(wparam);
          SetBkColor(device_context, kAddressColor);
          SetTextColor(device_context, kBodyColor);
          return reinterpret_cast<LRESULT>(session->address_brush);
        }
        break;
      default:
        break;
    }
    return DefWindowProc(window, message, wparam, lparam);
  }
};

WindowsBrowserHost::WindowsBrowserHost(HWND flutter_window)
    : flutter_window_(flutter_window) {
  static std::once_flag registration;
  std::call_once(registration, [] {
    WNDCLASS window_class{};
    window_class.lpfnWndProc = Session::WindowProc;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.lpszClassName = kWindowClass;
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    RegisterClass(&window_class);
  });
}

WindowsBrowserHost::~WindowsBrowserHost() {
  while (!sessions_.empty()) DisposeSession(sessions_.begin()->first);
}

void WindowsBrowserHost::Handle(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<MethodResult> unique_result) {
  auto result = std::shared_ptr<MethodResult>(std::move(unique_result));
  const auto* arguments =
      std::get_if<flutter::EncodableMap>(call.arguments());
  if (arguments == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  if (call.method_name() == "create") {
    Create(*arguments, result);
    return;
  }
  const auto session = FindSession(*arguments);
  if (session == nullptr) {
    SafeError(result, "unsupported");
    return;
  }
  if (call.method_name() == "dispose") {
    DisposeSession(session->session_id);
    result->Success();
  } else if (call.method_name() == "show") {
    ShowSession(session);
    result->Success();
  } else if (call.method_name() == "hide") {
    ShowWindow(session->window, SW_HIDE);
    result->Success();
  } else if (call.method_name() == "isVisible") {
    // WM_CLOSE and switching sources hide HWNDs outside the Dart event loop.
    result->Success(flutter::EncodableValue(IsWindowVisible(session->window) != FALSE));
  } else if (call.method_name() == "stop") {
    if (session->webview != nullptr) session->webview->Stop();
    // Drain an accepted pair before acknowledging stop. The STA stays free
    // to handle other profiles, disposal and the input deadline.
    if (session->hidden_input && !session->hidden_input->stop) {
      session->hidden_input->stop = result;
    } else {
      result->Success();
    }
  } else if (call.method_name() == "load") {
    const auto* url = FindString(*arguments, "url");
    const auto wide = url == nullptr ? std::wstring() : Utf8ToWide(*url);
    if ((wide.rfind(L"https://", 0) != 0 && wide.rfind(L"http://", 0) != 0) ||
        session->webview == nullptr ||
        FAILED(session->webview->Navigate(wide.c_str()))) {
      SafeError(result, "plugin_execution_failed");
    } else {
      result->Success();
    }
  } else if (call.method_name() == "executeScript") {
    ExecuteScript(session, *arguments, result);
  } else if (call.method_name() == "callDevToolsProtocolMethod") {
    CallDevToolsProtocolMethod(session, *arguments, result);
  } else if (call.method_name() == "checkHiddenTarget") {
    if (IsWindowVisible(session->window)) {
      SafeError(result, "interaction_required");
      return;
    }
    ExecuteScript(session, {{flutter::EncodableValue("script"),
                             flutter::EncodableValue(HiddenTargetScript(*arguments))}}, result);
  } else if (call.method_name() == "dispatchHiddenInput") {
    DispatchHiddenInput(session, *arguments, result);
  } else if ((call.method_name() == "dispatchMouseInput" ||
              call.method_name() == "insertText" ||
              call.method_name() == "dispatchKey") &&
             (!IsWindowVisible(session->window) || IsIconic(session->window) ||
              GetForegroundWindow() != session->window)) {
    SafeError(result, "interaction_required");
  } else if (call.method_name() == "dispatchMouseInput") {
    DispatchMouseInput(session, *arguments, result);
  } else if (call.method_name() == "insertText") {
    InsertText(session, *arguments, result);
  } else if (call.method_name() == "dispatchKey") {
    DispatchKey(session, *arguments, result);
  } else if (call.method_name() == "updateStatus") {
    UpdateStatus(session, *arguments, result);
  } else if (call.method_name() == "getCookies") {
    GetCookies(session, *arguments, result);
  } else if (call.method_name() == "setCookie") {
    SetCookie(session, *arguments, result);
  } else {
    result->NotImplemented();
  }
}

void WindowsBrowserHost::Create(const flutter::EncodableMap& arguments,
                                std::shared_ptr<MethodResult> result) {
  const auto* plugin_id = FindString(arguments, "pluginId");
  const auto* plugin_name = FindString(arguments, "pluginName");
  const auto* profile_path = FindString(arguments, "profilePath");
  if (plugin_id == nullptr || plugin_id->empty() || plugin_name == nullptr ||
      plugin_name->empty() || profile_path == nullptr ||
      profile_path->empty()) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const auto existing = plugin_sessions_.find(*plugin_id);
  if (existing != plugin_sessions_.end()) {
    result->Success(flutter::EncodableValue(existing->second));
    return;
  }
  const auto session = std::make_shared<Session>();
  session->plugin_id = *plugin_id;
  session->plugin_name = Utf8ToWide(*plugin_name);
  session->session_id = NewSessionId();
  session->profile_path = Utf8ToWide(*profile_path);
  if (session->session_id.empty() || session->profile_path.empty()) {
    SafeError(result, "unsupported");
    return;
  }
  const std::wstring initial_status =
      session->plugin_name + L"正在进行探测 - 已打开";
  session->window = CreateWindowEx(
      WS_EX_APPWINDOW, kWindowClass, initial_status.c_str(),
      WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 980, 760,
      flutter_window_, nullptr, GetModuleHandle(nullptr), session.get());
  if (session->window == nullptr) {
    SafeError(result, "unsupported");
    return;
  }
  session->dpi = GetDpiForWindow(session->window);
  if (session->dpi == 0) session->dpi = 96;
  session->header_brush = CreateSolidBrush(kHeaderColor);
  session->address_brush = CreateSolidBrush(kAddressColor);
  session->RecreateFonts();
  session->url_text = CreateWindowEx(
      0, L"EDIT", L"about:blank",
      WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_LEFT | ES_AUTOHSCROLL |
          ES_READONLY | ES_NOHIDESEL,
      0, 0, 100, 24, session->window, nullptr, GetModuleHandle(nullptr), nullptr);
  session->RecreateFonts();
  SendMessage(session->url_text, EM_SETMARGINS,
              EC_LEFTMARGIN | EC_RIGHTMARGIN, MAKELPARAM(0, 0));
  sessions_[session->session_id] = session;
  plugin_sessions_[session->plugin_id] = session->session_id;

  const HRESULT started = CreateCoreWebView2EnvironmentWithOptions(
      nullptr, session->profile_path.c_str(), nullptr,
      Microsoft::WRL::Callback<
          ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [this, session, result](HRESULT environment_result,
                                  ICoreWebView2Environment* environment) -> HRESULT {
            // STA teardown may still deliver completions for a closed window.
            // Check the retained session before touching the host or its HWND.
            if (session->disposed) {
              SafeError(result, "cancelled");
              return S_OK;
            }
            if (FAILED(environment_result) || environment == nullptr) {
              DisposeSession(session->session_id);
              SafeError(result, "unsupported");
              return S_OK;
            }
            session->environment = environment;
            const HRESULT controller_started = environment->CreateCoreWebView2Controller(
                session->window,
                Microsoft::WRL::Callback<
                    ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                    [this, session, result](HRESULT controller_result,
                                            ICoreWebView2Controller* controller) -> HRESULT {
                      if (session->disposed) {
                        if (controller) controller->Close();
                        SafeError(result, "cancelled");
                        return S_OK;
                      }
                      if (FAILED(controller_result) || controller == nullptr) {
                        DisposeSession(session->session_id);
                        SafeError(result, "unsupported");
                        return S_OK;
                      }
                      session->controller = controller;
                      if (FAILED(controller->get_CoreWebView2(&session->webview)) ||
                          session->webview == nullptr) {
                        DisposeSession(session->session_id);
                        SafeError(result, "unsupported");
                        return S_OK;
                      }
                      Microsoft::WRL::ComPtr<ICoreWebView2Settings> settings;
                      if (SUCCEEDED(session->webview->get_Settings(&settings)) &&
                          settings != nullptr) {
                        settings->put_IsScriptEnabled(TRUE);
                        settings->put_IsWebMessageEnabled(FALSE);
                        settings->put_AreDefaultScriptDialogsEnabled(FALSE);
                        settings->put_IsStatusBarEnabled(FALSE);
                        settings->put_AreDevToolsEnabled(TRUE);
                        settings->put_IsZoomControlEnabled(FALSE);
                        Microsoft::WRL::ComPtr<ICoreWebView2Settings3> settings3;
                        if (SUCCEEDED(settings.As(&settings3)) && settings3 != nullptr) {
                          settings3->put_AreBrowserAcceleratorKeysEnabled(TRUE);
                        }
                      }
                      EventRegistrationToken token{};
                      session->webview->add_SourceChanged(
                          Microsoft::WRL::Callback<ICoreWebView2SourceChangedEventHandler>(
                              [session](ICoreWebView2*, ICoreWebView2SourceChangedEventArgs*) -> HRESULT {
                                LPWSTR source = nullptr;
                                if (session->webview != nullptr &&
                                    SUCCEEDED(session->webview->get_Source(&source)) && source != nullptr) {
                                  if (session->url_text != nullptr) SetWindowText(session->url_text, source);
                                  CoTaskMemFree(source);
                                }
                                return S_OK;
                              }).Get(),
                          &token);
                      session->webview->add_NavigationStarting(
                          Microsoft::WRL::Callback<ICoreWebView2NavigationStartingEventHandler>(
                              [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
                                LPWSTR uri = nullptr;
                                if (args != nullptr && SUCCEEDED(args->get_Uri(&uri)) && uri != nullptr) {
                                  const bool allowed = wcsncmp(uri, L"https://", 8) == 0 ||
                                                       wcsncmp(uri, L"http://", 7) == 0 ||
                                                       wcscmp(uri, L"about:blank") == 0;
                                  if (!allowed) args->put_Cancel(TRUE);
                                  CoTaskMemFree(uri);
                                }
                                return S_OK;
                              }).Get(),
                          &token);
                      session->webview->add_NewWindowRequested(
                          Microsoft::WRL::Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                              [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
                                if (args != nullptr) args->put_Handled(TRUE);
                                return S_OK;
                              }).Get(),
                          &token);
                      session->webview->add_PermissionRequested(
                          Microsoft::WRL::Callback<ICoreWebView2PermissionRequestedEventHandler>(
                              [](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args) -> HRESULT {
                                if (args != nullptr) args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                                return S_OK;
                              }).Get(),
                          &token);
                      session->webview->add_ContainsFullScreenElementChanged(
                          Microsoft::WRL::Callback<ICoreWebView2ContainsFullScreenElementChangedEventHandler>(
                              [session](ICoreWebView2*, IUnknown*) -> HRESULT {
                                if (session->webview != nullptr) {
                                  session->webview->ExecuteScript(
                                      L"document.fullscreenElement&&document.exitFullscreen()", nullptr);
                                }
                                return S_OK;
                              }).Get(),
                          &token);
                      session->webview->AddScriptToExecuteOnDocumentCreated(
                          LR"JS((()=>{document.addEventListener('click',e=>{const t=e.target;if(t instanceof HTMLInputElement&&t.type==='file'){e.preventDefault();e.stopImmediatePropagation();}},true);const p=HTMLInputElement.prototype.showPicker;if(p)HTMLInputElement.prototype.showPicker=function(){if(this.type==='file')return;p.call(this);};})())JS",
                          Microsoft::WRL::Callback<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>(
                              [](HRESULT, LPCWSTR) -> HRESULT { return S_OK; }).Get());
                      const auto webview4 = Query<ICoreWebView2_4>(session->webview);
                      if (webview4 != nullptr) {
                        webview4->add_DownloadStarting(
                            Microsoft::WRL::Callback<ICoreWebView2DownloadStartingEventHandler>(
                                [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT {
                                  if (args != nullptr) args->put_Cancel(TRUE);
                                  return S_OK;
                                }).Get(),
                            &token);
                      }
                      const auto webview8 = Query<ICoreWebView2_8>(session->webview);
                      if (webview8 != nullptr) webview8->put_IsMuted(TRUE);
                      session->controller->put_IsVisible(TRUE);
                      session->input_window = FindWebViewWindow(session->window);
                      session->Resize();
                      result->Success(flutter::EncodableValue(session->session_id));
                      return S_OK;
                    })
                    .Get());
            if (FAILED(controller_started)) {
              DisposeSession(session->session_id);
              SafeError(result, "unsupported");
            }
            return S_OK;
          })
          .Get());
  if (FAILED(started)) {
    DisposeSession(session->session_id);
    SafeError(result, "unsupported");
  }
}

void WindowsBrowserHost::DispatchHiddenInput(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  if (session->disposed || !session->webview || !IsWindow(session->window)) {
    SafeError(result, "cancelled");
    return;
  }
  // The controller is enabled inside a hidden top-level HWND. Only the HWND
  // reflects whether the user may be interacting with this page.
  if (IsWindowVisible(session->window)) {
    SafeError(result, "interaction_required");
    return;
  }
  const auto* method = FindString(arguments, "method");
  const auto* params = FindString(arguments, "paramsJson");
  const auto* release = FindString(arguments, "releaseParamsJson");
  // These compact objects are generated by Dart, never supplied by a plugin.
  // Check the expected phases before submitting either half of an action.
  const auto starts = [](const std::string* json, const char* prefix) {
    return json && json->size() <= 512 * 1024 && json->rfind(prefix, 0) == 0 &&
           json->back() == '}' && json->find('\0') == std::string::npos;
  };
  const bool valid = method && (
      (*method == "Input.insertText" && starts(params, R"({"text":")") &&
       !Find(arguments, "releaseParamsJson")) ||
      (*method == "Input.dispatchMouseEvent" &&
       starts(params, R"({"type":"mousePressed",)") &&
       starts(release, R"({"type":"mouseReleased",)")) ||
      (*method == "Input.dispatchKeyEvent" &&
       (starts(params, R"({"type":"rawKeyDown",)") ||
        starts(params, R"({"type":"keyDown",)")) &&
       starts(release, R"({"type":"keyUp",)")));
  if (!valid) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const auto name = Utf8ToWide(*method);
  const auto down = Utf8ToWide(*params);
  const auto up = release ? Utf8ToWide(*release) : std::wstring();
  if (down.empty() || (release && up.empty())) {
    SafeError(result, "plugin_execution_failed");
    return;
  }

  const auto deadline = FindInt64(arguments, "deadlineUnixMs");
  const auto now = UnixMillis();
  if (deadline <= now) {
    SafeError(result, "timeout");
    return;
  }
  if (session->hidden_input) {
    SafeError(result, "overloaded");
    return;
  }
  if (!SetTimer(session->window, kHiddenInputTimer,
                static_cast<UINT>(std::min<int64_t>(deadline - now, USER_TIMER_MAXIMUM)),
                nullptr)) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  auto action = std::make_shared<Session::HiddenInput>();
  action->result = result;
  action->deadline = deadline;
  action->method = name;
  action->release = up;
  session->hidden_input = action;
  Session::SendHiddenStep(session, down);
}

void WindowsBrowserHost::DispatchMouseInput(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const double x = FindDouble(arguments, "x");
  const double y = FindDouble(arguments, "y");
  double device_pixel_ratio = FindDouble(arguments, "devicePixelRatio");
  // A zero ratio requests native CSS-to-client conversion. Legacy requests
  // pass the measured positive ratio and keep their previous behavior.
  if (device_pixel_ratio == 0) {
    double zoom = 0;
    if (!session->controller ||
        FAILED(session->controller->get_ZoomFactor(&zoom))) {
      SafeError(result, "unsupported");
      return;
    }
    device_pixel_ratio = zoom * GetDpiForWindow(session->window) / 96.0;
  }
  if (!std::isfinite(x) || !std::isfinite(y) ||
      !std::isfinite(device_pixel_ratio) || x < 0 || y < 0 ||
      device_pixel_ratio <= 0 || device_pixel_ratio > 8) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  if (session->input_window == nullptr || !IsChild(session->window, session->input_window)) {
    session->input_window = FindWebViewWindow(session->window);
  }
  if (session->input_window == nullptr) {
    SafeError(result, "unsupported");
    return;
  }
  RECT bounds{};
  if (!GetClientRect(session->input_window, &bounds) ||
      x * device_pixel_ratio >= bounds.right ||
      y * device_pixel_ratio >= bounds.bottom) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const auto physical_x = static_cast<LONG>(std::lround(x * device_pixel_ratio));
  const auto physical_y = static_cast<LONG>(std::lround(y * device_pixel_ratio));
  if (physical_x < 0 || physical_y < 0 || physical_x >= bounds.right ||
      physical_y >= bounds.bottom) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const LPARAM point = MAKELPARAM(physical_x, physical_y);
  if (!SendInputMessage(session->input_window, WM_MOUSEMOVE, 0, point)) {
    SafeError(result, "timeout");
    return;
  }
  const bool pressed = SendInputMessage(session->input_window, WM_LBUTTONDOWN,
                                        MK_LBUTTON, point);
  if (!SendInputMessage(session->input_window, WM_LBUTTONUP, 0, point) ||
      !pressed) {
    SafeError(result, "timeout");
    return;
  }
  result->Success();
}

void WindowsBrowserHost::InsertText(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const auto* text = FindString(arguments, "text");
  if (text == nullptr || text->size() > 64 * 1024) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  if (session->input_window == nullptr || !IsChild(session->window, session->input_window)) {
    session->input_window = FindWebViewWindow(session->window);
  }
  if (session->input_window == nullptr) {
    SafeError(result, "unsupported");
    return;
  }
  const auto wide = Utf8ToWide(*text);
  if (text->empty() != wide.empty()) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const HWND target = FocusedWebViewTarget(session->input_window);
  if (target == nullptr) {
    SafeError(result, "interaction_required");
    return;
  }
  const auto start = GetTickCount64();
  for (const wchar_t character : wide) {
    if (GetTickCount64() - start > 2000 ||
        !SendInputMessage(target, WM_CHAR, static_cast<WPARAM>(character), 1)) {
      SafeError(result, "timeout");
      return;
    }
  }
  result->Success();
}

void WindowsBrowserHost::DispatchKey(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const auto* key = FindString(arguments, "key");
  const auto* modifiers = FindList(arguments, "modifiers");
  if (key == nullptr || modifiers == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  if (session->input_window == nullptr || !IsChild(session->window, session->input_window)) {
    session->input_window = FindWebViewWindow(session->window);
  }
  if (session->input_window == nullptr) {
    SafeError(result, "unsupported");
    return;
  }
  const std::map<std::string, WPARAM> keys{
      {"Enter", VK_RETURN}, {"Tab", VK_TAB}, {"Escape", VK_ESCAPE},
      {"ArrowUp", VK_UP}, {"ArrowDown", VK_DOWN}, {"ArrowLeft", VK_LEFT},
      {"ArrowRight", VK_RIGHT}, {"PageUp", VK_PRIOR}, {"PageDown", VK_NEXT},
      {"Home", VK_HOME}, {"End", VK_END}, {"Backspace", VK_BACK},
      {"Delete", VK_DELETE},
  };
  const auto found = keys.find(*key);
  if (found == keys.end()) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  std::vector<WPARAM> modifier_keys;
  for (const auto& value : *modifiers) {
    const auto* modifier = std::get_if<std::string>(&value);
    if (modifier == nullptr) continue;
    if (*modifier == "alt") modifier_keys.push_back(VK_MENU);
    if (*modifier == "control") modifier_keys.push_back(VK_CONTROL);
    if (*modifier == "shift") modifier_keys.push_back(VK_SHIFT);
  }
  const HWND target = FocusedWebViewTarget(session->input_window);
  if (target == nullptr) {
    SafeError(result, "interaction_required");
    return;
  }
  bool ok = true;
  constexpr LPARAM released = 1 | (1LL << 30) | (1LL << 31);
  size_t pressed = 0;
  for (const auto modifier : modifier_keys) {
    ++pressed;
    ok = SendInputMessage(target, WM_KEYDOWN, modifier, 1);
    if (!ok) break;
  }
  if (ok) {
    ok = SendInputMessage(target, WM_KEYDOWN, found->second, 1);
    if (!SendInputMessage(target, WM_KEYUP, found->second, released)) ok = false;
  }
  while (pressed > 0) {
    if (!SendInputMessage(target, WM_KEYUP, modifier_keys[--pressed], released)) ok = false;
  }
  if (!ok) {
    SafeError(result, "timeout");
    return;
  }
  result->Success();
}

void WindowsBrowserHost::UpdateStatus(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const auto* status = FindString(arguments, "status");
  if (status == nullptr || status->size() > 512 || session->window == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const auto wide = Utf8ToWide(*status);
  if (wide.empty()) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  SetWindowText(session->window, wide.c_str());
  result->Success();
}

void WindowsBrowserHost::ExecuteScript(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const auto* script = FindString(arguments, "script");
  const auto wide = script == nullptr ? std::wstring() : Utf8ToWide(*script);
  if (wide.empty() || session->webview == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const HRESULT started = session->webview->ExecuteScript(
      wide.c_str(),
      Microsoft::WRL::Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
          [result](HRESULT error, LPCWSTR value) -> HRESULT {
            if (FAILED(error) || value == nullptr) {
              SafeError(result, "plugin_execution_failed");
            } else {
              result->Success(flutter::EncodableValue(WideToUtf8(value)));
            }
            return S_OK;
          })
          .Get());
  if (FAILED(started)) SafeError(result, "plugin_execution_failed");
}

void WindowsBrowserHost::CallDevToolsProtocolMethod(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const auto* method = FindString(arguments, "method");
  const auto* params_json = FindString(arguments, "paramsJson");
  const auto method_wide = method == nullptr ? std::wstring() : Utf8ToWide(*method);
  const auto params_wide = params_json == nullptr ? std::wstring() : Utf8ToWide(*params_json);
  if (method_wide.empty() || params_wide.empty() || session->webview == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const HRESULT started = session->webview->CallDevToolsProtocolMethod(
      method_wide.c_str(), params_wide.c_str(),
      Microsoft::WRL::Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
          [result](HRESULT error, LPCWSTR value) -> HRESULT {
            if (FAILED(error) || value == nullptr) {
              SafeError(result, "plugin_execution_failed");
            } else {
              result->Success(flutter::EncodableValue(WideToUtf8(value)));
            }
            return S_OK;
          })
          .Get());
  if (FAILED(started)) SafeError(result, "plugin_execution_failed");
}

void WindowsBrowserHost::GetCookies(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const auto* url = FindString(arguments, "url");
  const auto wide = url == nullptr ? std::wstring() : Utf8ToWide(*url);
  const auto webview2 = Query<ICoreWebView2_2>(session->webview);
  Microsoft::WRL::ComPtr<ICoreWebView2CookieManager> manager;
  if (wide.rfind(L"https://", 0) != 0 || webview2 == nullptr ||
      FAILED(webview2->get_CookieManager(&manager)) || manager == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  const HRESULT started = manager->GetCookies(
      wide.c_str(),
      Microsoft::WRL::Callback<ICoreWebView2GetCookiesCompletedHandler>(
          [result](HRESULT error, ICoreWebView2CookieList* list) -> HRESULT {
            if (FAILED(error) || list == nullptr) {
              SafeError(result, "plugin_execution_failed");
              return S_OK;
            }
            UINT count = 0;
            if (FAILED(list->get_Count(&count)) || count > 512) {
              SafeError(result, "overloaded");
              return S_OK;
            }
            flutter::EncodableList values;
            for (UINT index = 0; index < count; ++index) {
              Microsoft::WRL::ComPtr<ICoreWebView2Cookie> cookie;
              if (FAILED(list->GetValueAtIndex(index, &cookie)) || cookie == nullptr) continue;
              LPWSTR name = nullptr;
              LPWSTR value = nullptr;
              LPWSTR domain = nullptr;
              LPWSTR path = nullptr;
              BOOL http_only = FALSE;
              BOOL secure = FALSE;
              cookie->get_Name(&name);
              cookie->get_Value(&value);
              cookie->get_Domain(&domain);
              cookie->get_Path(&path);
              cookie->get_IsHttpOnly(&http_only);
              cookie->get_IsSecure(&secure);
              flutter::EncodableMap item;
              item[flutter::EncodableValue("name")] = flutter::EncodableValue(WideToUtf8(name));
              item[flutter::EncodableValue("value")] = flutter::EncodableValue(WideToUtf8(value));
              item[flutter::EncodableValue("domain")] = flutter::EncodableValue(WideToUtf8(domain));
              item[flutter::EncodableValue("path")] = flutter::EncodableValue(WideToUtf8(path));
              item[flutter::EncodableValue("httpOnly")] = flutter::EncodableValue(http_only != FALSE);
              item[flutter::EncodableValue("secure")] = flutter::EncodableValue(secure != FALSE);
              // The local account editor may need to put back an earlier
              // session after a rejected import. Preserve its original limits.
              BOOL session_only = TRUE;
              double expires = 0;
              if (SUCCEEDED(cookie->get_IsSession(&session_only)) && !session_only &&
                  SUCCEEDED(cookie->get_Expires(&expires)) && expires > 0) {
                item[flutter::EncodableValue("expires")] =
                    flutter::EncodableValue(static_cast<int64_t>(expires * 1000));
              }
              COREWEBVIEW2_COOKIE_SAME_SITE_KIND same_site;
              if (SUCCEEDED(cookie->get_SameSite(&same_site))) {
                item[flutter::EncodableValue("sameSite")] =
                    flutter::EncodableValue(static_cast<int32_t>(same_site));
              }
              values.emplace_back(item);
              CoTaskMemFree(name);
              CoTaskMemFree(value);
              CoTaskMemFree(domain);
              CoTaskMemFree(path);
            }
            result->Success(flutter::EncodableValue(values));
            return S_OK;
          })
          .Get());
  if (FAILED(started)) SafeError(result, "plugin_execution_failed");
}

void WindowsBrowserHost::SetCookie(
    const SessionPtr& session, const flutter::EncodableMap& arguments,
    std::shared_ptr<MethodResult> result) {
  const auto* value = FindMap(arguments, "cookie");
  const auto* name = value == nullptr ? nullptr : FindString(*value, "name");
  const auto* content = value == nullptr ? nullptr : FindString(*value, "value");
  const auto* domain = value == nullptr ? nullptr : FindString(*value, "domain");
  const auto* path = value == nullptr ? nullptr : FindString(*value, "path");
  const auto webview2 = Query<ICoreWebView2_2>(session->webview);
  Microsoft::WRL::ComPtr<ICoreWebView2CookieManager> manager;
  if (name == nullptr || content == nullptr || domain == nullptr || path == nullptr ||
      webview2 == nullptr || FAILED(webview2->get_CookieManager(&manager)) || manager == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  if (FindBool(*value, "remove")) {
    if (FAILED(manager->DeleteCookiesWithDomainAndPath(Utf8ToWide(*name).c_str(),
            Utf8ToWide(*domain).c_str(), Utf8ToWide(*path).c_str()))) {
      SafeError(result, "plugin_execution_failed");
    } else {
      result->Success();
    }
    return;
  }
  Microsoft::WRL::ComPtr<ICoreWebView2Cookie> cookie;
  if (FAILED(manager->CreateCookie(Utf8ToWide(*name).c_str(),
                                   Utf8ToWide(*content).c_str(),
                                   Utf8ToWide(*domain).c_str(),
                                   Utf8ToWide(*path).c_str(), &cookie)) ||
      cookie == nullptr) {
    SafeError(result, "plugin_execution_failed");
    return;
  }
  cookie->put_IsHttpOnly(FindBool(*value, "httpOnly") ? TRUE : FALSE);
  cookie->put_IsSecure(FindBool(*value, "secure") ? TRUE : FALSE);
  const auto same_site = FindInt64(*value, "sameSite");
  if (same_site >= 0 && same_site <= 2) {
    cookie->put_SameSite(static_cast<COREWEBVIEW2_COOKIE_SAME_SITE_KIND>(same_site));
  }
  const int64_t expires = FindInt64(*value, "expires");
  if (expires > 0) cookie->put_Expires(static_cast<double>(expires) / 1000.0);
  if (FAILED(manager->AddOrUpdateCookie(cookie.Get()))) {
    SafeError(result, "plugin_execution_failed");
  } else {
    result->Success();
  }
}

WindowsBrowserHost::SessionPtr WindowsBrowserHost::FindSession(
    const flutter::EncodableMap& arguments) const {
  const auto* id = FindString(arguments, "sessionId");
  if (id == nullptr) return nullptr;
  const auto found = sessions_.find(*id);
  return found == sessions_.end() ? nullptr : found->second;
}

void WindowsBrowserHost::DisposeSession(const std::string& session_id) {
  const auto found = sessions_.find(session_id);
  if (found == sessions_.end()) return;
  const auto session = found->second;
  session->disposed = true;
  session->FinishHiddenInput("cancelled");
  if (foreground_window_ == session->window) foreground_window_ = nullptr;
  plugin_sessions_.erase(session->plugin_id);
  sessions_.erase(found);
  if (session->controller != nullptr) session->controller->Close();
  session->webview.Reset();
  session->controller.Reset();
  session->environment.Reset();
  if (session->window != nullptr) DestroyWindow(session->window);
  session->window = nullptr;
}

void WindowsBrowserHost::ShowSession(const SessionPtr& session) {
  session->FinishHiddenInput("cancelled");
  if (foreground_window_ != nullptr && foreground_window_ != session->window) {
    ShowWindow(foreground_window_, SW_HIDE);
  }
  foreground_window_ = session->window;
  ShowWindow(session->window, SW_SHOWNORMAL);
  SetForegroundWindow(session->window);
}

}  // namespace mgread_plugin_runtime
