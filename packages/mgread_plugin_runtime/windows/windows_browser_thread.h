#ifndef MGREAD_WINDOWS_BROWSER_THREAD_H_
#define MGREAD_WINDOWS_BROWSER_THREAD_H_

#include "windows_browser_host.h"

#include <flutter/method_result_functions.h>

#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <utility>

namespace mgread_plugin_runtime {

// Media playback can change the Flutter thread's COM apartment. WebView2
// needs a stable STA and a message loop from environment creation to Close.
// The platform thread never waits for a call, and the STA never synchronously
// invokes Flutter, including when the registrar is being destroyed.
class BrowserThread {
  using Value = flutter::EncodableValue;
  using Call = flutter::MethodCall<Value>;
  using Reply = std::function<void()>;
  static constexpr UINT kReply = WM_APP + 1;

 public:
  BrowserThread() {
    WNDCLASSW cls{};
    cls.lpfnWndProc = WindowProc;
    cls.hInstance = GetModuleHandle(nullptr);
    cls.lpszClassName = L"MgReadBrowserReplies";
    if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return;
    window_ = CreateWindowExW(0, cls.lpszClassName, L"", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, nullptr, cls.hInstance, nullptr);
    if (!window_) return;
    SetWindowLongPtr(window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    wake_ = CreateEvent(nullptr, FALSE, FALSE, nullptr);
    if (wake_) worker_ = std::thread([this]() { Run(); });
  }

  ~BrowserThread() {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      stopping_ = true;
    }
    if (wake_) {
      SetEvent(wake_);
      worker_.join();
      CloseHandle(wake_);
    }
    if (window_) {
      SetWindowLongPtr(window_, GWLP_USERDATA, 0);
      DestroyWindow(window_);
    }
  }

  void Submit(const Call& call, std::unique_ptr<MethodResult> result) {
    auto args = call.arguments()
        ? std::make_unique<Value>(*call.arguments()) : nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (wake_ && !stopping_ && requests_.size() < 64) {
        requests_.push_back({call.method_name(), std::move(args), std::move(result)});
        SetEvent(wake_);
        return;
      }
    }
    result->Error(wake_ ? "overloaded" : "unsupported");
  }

 private:
  struct Request {
    std::string method;
    std::unique_ptr<Value> arguments;
    std::shared_ptr<MethodResult> result;
  };

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM w, LPARAM l) {
    auto* self = reinterpret_cast<BrowserThread*>(
        GetWindowLongPtr(window, GWLP_USERDATA));
    if (message == kReply && self) {
      std::deque<Reply> batch;
      {
        std::lock_guard<std::mutex> lock(self->mutex_);
        batch.swap(self->replies_);
      }
      for (auto& reply : batch) reply();
      return 0;
    }
    return DefWindowProcW(window, message, w, l);
  }

  void Post(Reply reply) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (stopping_) return;
    replies_.push_back(std::move(reply));
    PostMessage(window_, kReply, 0, 0);
  }

  void Dispatch(WindowsBrowserHost& host, Request request) {
    auto result = std::move(request.result);
    auto proxy = std::make_unique<flutter::MethodResultFunctions<Value>>(
        [this, result](const Value* value) {
          Post([result, copy = value ? *value : Value()] { result->Success(copy); });
        },
        [this, result](const std::string& code, const std::string& message, const Value*) {
          Post([result, code, message] { result->Error(code, message); });
        },
        [this, result]() { Post([result] { result->NotImplemented(); }); });
    host.Handle(Call(request.method, std::move(request.arguments)), std::move(proxy));
  }

  void Run() {
    const auto initialized = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    {
      // A cross-thread owner HWND can synchronously call the platform thread
      // while destroying a child. Keep all browser HWNDs on this STA alone.
      WindowsBrowserHost host(nullptr);
      for (;;) {
        const auto status = MsgWaitForMultipleObjectsEx(
            1, &wake_, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        if (status == WAIT_FAILED) break;
        std::deque<Request> batch;
        {
          std::lock_guard<std::mutex> lock(mutex_);
          if (stopping_) break;
          batch.swap(requests_);
        }
        for (auto& request : batch) {
          if (SUCCEEDED(initialized)) {
            Dispatch(host, std::move(request));
          } else {
            Post([result = request.result] { result->Error("unsupported"); });
          }
        }
        // Bound one pass so a busy page cannot starve close or cancellation.
        MSG message{};
        for (int i = 0; i < 64 && PeekMessage(&message, nullptr, 0, 0, PM_REMOVE); ++i) {
          TranslateMessage(&message);
          DispatchMessage(&message);
        }
      }
    }
    if (SUCCEEDED(initialized)) CoUninitialize();
  }

  HWND window_ = nullptr;
  HANDLE wake_ = nullptr;
  std::mutex mutex_;
  bool stopping_ = false;
  std::deque<Request> requests_;
  std::deque<Reply> replies_;
  std::thread worker_;
};

}  // namespace mgread_plugin_runtime

#endif  // MGREAD_WINDOWS_BROWSER_THREAD_H_
