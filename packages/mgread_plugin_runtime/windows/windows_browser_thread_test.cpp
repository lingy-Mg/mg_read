// Run against the actual WebView2 runtime. An MTA caller reproduces the
// platform-thread state seen after video teardown, without network or media.
#include "windows_browser_thread.h"

#include <iostream>

namespace {
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using mgread_plugin_runtime::BrowserThread;

void Check(bool success, const char* detail) {
  if (!success) {
    std::cerr << detail << std::endl;
    ExitProcess(1);
  }
}

Value Call(BrowserThread& browser, const char* method, Map args) {
  const auto caller = GetCurrentThreadId();
  bool done = false;
  Value output;
  browser.Submit(
      flutter::MethodCall<Value>(method, std::make_unique<Value>(std::move(args))),
      std::make_unique<flutter::MethodResultFunctions<Value>>(
          [&](const Value* value) {
            Check(caller == GetCurrentThreadId(), "Reply on the wrong thread");
            Check(!done, "Duplicate reply");
            if (value) output = *value;
            done = true;
          },
          [](const std::string& code, const std::string&, const Value*) {
            Check(false, code.c_str());
          },
          [] { Check(false, "Unknown method"); }));
  Check(!done, "Synchronous browser call");
  const auto start = GetTickCount64();
  while (!done) {
    Check(GetTickCount64() - start < 15000, method);
    MSG message{};
    if (PeekMessage(&message, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&message);
      DispatchMessage(&message);
    } else {
      MsgWaitForMultipleObjectsEx(0, nullptr, 100, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    }
  }
  return output;
}
}  // namespace

int main(int argc, char** argv) {
  Check(argc == 2, "Pass a writable absolute test profile directory");
  Check(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)), "MTA init");
  {
    BrowserThread browser;
    std::vector<std::string> sessions;
    for (int i = 0; i < 3; ++i) {
      const auto id = "org.fixture.page" + std::to_string(i);
      const auto response = Call(browser, "create", {
          {Value("pluginId"), Value(id)}, {Value("pluginName"), Value(id)},
          {Value("profilePath"), Value(std::string(argv[1]) + "\\" + id)}});
      auto session = std::get_if<std::string>(&response);
      Check(session && !session->empty(), "Missing session");
      sessions.push_back(*session);
      const auto raw = Call(browser, "executeScript", {
          {Value("sessionId"), Value(*session)},
          {Value("script"), Value("window.fixture = " + std::to_string(i))}});
      Check(raw == Value(std::to_string(i)), "Script failed");
    }
    for (int i = 0; i < 3; ++i) {
      const auto raw = Call(browser, "executeScript", {
          {Value("sessionId"), Value(sessions[i])},
          {Value("script"), Value("window.fixture")}});
      Check(raw == Value(std::to_string(i)), "Wrong source");
      Call(browser, "dispose", {{Value("sessionId"), Value(sessions[i])}});
    }
  }
  CoUninitialize();
  std::cout << "MTA caller, three isolated pages, STA teardown passed." << std::endl;
  return 0;
}
