// Run against the actual WebView2 runtime. An MTA caller reproduces the
// platform-thread state seen after video teardown, without network or media.
#include "windows_browser_thread.h"
#include "windows_browser_book_bridge.h"

#include <chrono>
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

Value Call(BrowserThread& browser, const char* method, Map args,
           const char* expected_error = nullptr) {
  const auto caller = GetCurrentThreadId();
  bool done = false;
  Value output;
  browser.Submit(
      flutter::MethodCall<Value>(method, std::make_unique<Value>(std::move(args))),
      std::make_unique<flutter::MethodResultFunctions<Value>>(
          [&](const Value* value) {
            Check(caller == GetCurrentThreadId(), "Reply on the wrong thread");
            Check(!done, "Duplicate reply");
            Check(!expected_error, "Expected a method error");
            if (value) output = *value;
            done = true;
          },
          [&](const std::string& code, const std::string&, const Value*) {
            Check(caller == GetCurrentThreadId(), "Error on the wrong thread");
            Check(!done, "Duplicate error");
            Check(expected_error && code == expected_error, code.c_str());
            done = true;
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

Value Script(BrowserThread& browser, const std::string& session,
             const char* script) {
  return Call(browser, "executeScript", {{Value("sessionId"), Value(session)},
                                         {Value("script"), Value(script)}});
}

void CheckHiddenInput(BrowserThread& browser,
                      const std::vector<std::string>& sessions) {
  // about:blank in isolated profiles. No focus(), event synthesis or external
  // resources. Only real WebView2 input may change the value and event log.
  for (const auto& id : sessions) {
    Check(Script(browser, id, R"JS(
      document.body.innerHTML =
        '<input id="field" style="position:fixed;left:0;top:0;width:280px;height:60px">';
      window.observed = [];
      for (const name of ['mousedown','mouseup','click','input','keydown','keyup']) {
        document.addEventListener(name, e => observed.push(
          [name, e.key || '', e.isTrusted, e.target.id]));
      }
      document.getElementById('field').getBoundingClientRect().width > 100
    )JS") == Value("true"), "Input fixture failed");
  }
  const auto& id = sessions.front();
  const auto deadline = std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::system_clock::now().time_since_epoch()).count() + 60000;
  const Map session{{Value("sessionId"), Value(id)},
                    {Value("inputToken"), Value(id + ":primary")},
                    {Value("deadlineUnixMs"), Value(static_cast<int64_t>(deadline))}};
  const auto input = [&](const char* method, const char* params,
                         const char* up = nullptr, const char* error = nullptr) {
    Check(Call(browser, "isVisible", session) == Value(false), "Visible input");
    Map args = session;
    args.emplace(Value("method"), Value(method));
    args.emplace(Value("paramsJson"), Value(params));
    if (up) args.emplace(Value("releaseParamsJson"), Value(up));
    const auto reply = Call(browser, "dispatchHiddenInput", std::move(args), error);
    Check(reply == Value(), "Unexpected input reply");
    Check(Call(browser, "isVisible", session) == Value(false), "Window revealed");
    DWORD foreground = 0;
    GetWindowThreadProcessId(GetForegroundWindow(), &foreground);
    Check(foreground != GetCurrentProcessId(), "Browser stole foreground focus");
  };
  const char* down = R"({"type":"mousePressed","x":40,"y":25,"button":"left","buttons":1,"clickCount":1})";
  const char* up = R"({"type":"mouseReleased","x":40,"y":25,"button":"left","buttons":0,"clickCount":1})";
  const auto target = [&](int id, const char* action, bool expected) {
    Map args = session;
    args.emplace(Value("action"), Value(action));
    args.emplace(Value("targetId"), Value(id));
    if (std::string(action) == "capture") {
      args.emplace(Value("x"), Value(40.0));
      args.emplace(Value("y"), Value(25.0));
    }
    const auto result = Call(browser, "checkHiddenTarget", std::move(args));
    Check(result == Value(expected ? "true" : "false"), action);
  };
  input("Runtime.evaluate", R"({"expression":"1"})", nullptr, "plugin_execution_failed");
  input("Input.dispatchMouseEvent", down, nullptr, "plugin_execution_failed");
  input("Input.dispatchMouseEvent", down, down, "plugin_execution_failed");
  Call(browser, "dispatchMouseInput", session, "interaction_required");
  target(1, "capture", true);
  input("Input.dispatchMouseEvent", down, up);
  Check(Script(browser, id, "document.activeElement.id") == Value("\"field\""),
        "Hidden click did not focus the field");
  target(1, "text", true);
  input("Input.insertText", R"({"text":"中文"})");
  Check(Script(browser, id, "field.value === '中文'") == Value("true"),
        "Chinese text insertion failed");
  input("Input.dispatchKeyEvent",
        R"({"type":"keyDown","key":"Enter","code":"Enter","windowsVirtualKeyCode":13,"text":"\r"})",
        R"({"type":"keyUp","key":"Enter","code":"Enter","windowsVirtualKeyCode":13})");
  input("Input.dispatchKeyEvent",
        R"({"type":"rawKeyDown","key":"Backspace","code":"Backspace","windowsVirtualKeyCode":8})",
        R"({"type":"keyUp","key":"Backspace","code":"Backspace","windowsVirtualKeyCode":8})");
  const auto log = Script(browser, id, "observed");
  if (auto raw = std::get_if<std::string>(&log)) std::cout << *raw << std::endl;
  Check(Script(browser, id, R"JS(
    field.value === '中' &&
    observed.every(e => e[2] && e[3] === 'field') &&
    observed.map(e => e[0]+e[1]).join(',') ===
      'mousedown,mouseup,click,input,keydownEnter,keyupEnter,keydownBackspace,input,keyupBackspace'
  )JS") == Value("true"), "Wrong event order, trust, target or key behavior");

  // Stop may win the race with WebView2's reply. The submitted key must still
  // be released exactly once, and the next command must not wait for a lock.
  auto replied = std::make_shared<bool>(false);
  Map arrow = session;
  arrow.emplace(Value("method"), Value("Input.dispatchKeyEvent"));
  arrow.emplace(Value("paramsJson"), Value(
      R"({"type":"rawKeyDown","key":"ArrowLeft","code":"ArrowLeft","windowsVirtualKeyCode":37,"modifiers":0})"));
  arrow.emplace(Value("releaseParamsJson"), Value(
      R"({"type":"keyUp","key":"ArrowLeft","code":"ArrowLeft","windowsVirtualKeyCode":37,"modifiers":0})"));
  browser.Submit(
      flutter::MethodCall<Value>("dispatchHiddenInput",
                                 std::make_unique<Value>(std::move(arrow))),
      std::make_unique<flutter::MethodResultFunctions<Value>>(
          [replied](const Value*) {
            Check(!*replied, "Duplicate key reply");
            *replied = true;
          },
          [replied](const std::string& code, const std::string&, const Value*) {
            Check(!*replied && code == "cancelled", "Wrong key cancellation");
            *replied = true;
          },
          [] { Check(false, "Unknown input method"); }));
  Call(browser, "stop", session);
  input("Input.insertText", R"({"text":"文"})");
  Check(*replied, "Stop left a pending key reply");
  Check(Script(browser, id, R"JS(
    field.value === '文中' && observed.slice(9).every(e => e[2]) &&
    observed.slice(9).map(e => e[0]+e[1]).join(',') ===
      'keydownArrowLeft,keyupArrowLeft,input'
  )JS") == Value("true"), "Stop dropped a key event or blocked later input");
  Check(Script(browser, id, "field.style.top='100px';document.activeElement===field") == Value("true"),
        "Reflow lost focus");
  target(1, "text", true);
  Script(browser, id, "field.readOnly=true");
  target(1, "text", false);
  target(1, "key", true);
  Check(Script(browser, id, R"JS(
    document.body.innerHTML =
      '<label id="pick" for="one" style="position:fixed;left:0;top:0;width:200px;height:60px">Select</label>' +
      '<input id="one" style="position:fixed;top:80px"><input id="two" style="position:fixed;top:150px">';
    pick.addEventListener('click', () => {pick.htmlFor='two'}, {once:true});
    document.elementFromPoint(40,25) === pick && pick.control === one
  )JS") == Value("true"), "Missing label target");
  target(2, "capture", true);
  target(1, "clear", true);
  input("Input.dispatchMouseEvent", down, up);
  Check(Script(browser, id, "pick.control === two && document.activeElement === two")
            == Value("true"), "Label did not change focus");
  target(2, "text", false);
  target(2, "key", false);
  target(3, "capture", true);
  target(2, "clear", true);
  target(3, "text", true);
  target(3, "clear", true);
  target(3, "text", false);
  Map expired = session;
  expired[Value("deadlineUnixMs")] = Value(int64_t{1});
  expired.emplace(Value("method"), Value("Input.insertText"));
  expired.emplace(Value("paramsJson"), Value(R"({"text":"wrong"})"));
  Call(browser, "dispatchHiddenInput", std::move(expired), "timeout");
  Check(Script(browser, id, "one.value === '' && two.value === ''") == Value("true"),
        "Expired input reached a field");
  // Exercise both possible orderings of caller cancellation vs. STA claim.
  // The winner must agree with the actual field value and terminal reply.
  int cancelled = 0;
  for (int i = 0; i < 20; ++i) {
    auto token = Value(id + ":race:" + std::to_string(i));
    Map args = session;
    args[Value("inputToken")] = token;
    args.emplace(Value("method"), Value("Input.insertText"));
    args.emplace(Value("paramsJson"), Value(R"({"text":"x"})"));
    auto status = std::make_shared<int>(0);
    browser.Submit(
        flutter::MethodCall<Value>("dispatchHiddenInput",
                                   std::make_unique<Value>(std::move(args))),
        std::make_unique<flutter::MethodResultFunctions<Value>>(
            [status](const Value*) {
              Check(*status == 0, "Double completion");
              *status = 1;
            },
            [status](const std::string& code, const std::string&, const Value*) {
              Check(*status == 0 && code == "cancelled", "Unexpected queued action error");
              *status = -1;
            },
            [] { Check(false, "Missing input dispatch"); }));
    // For every other attempt let the STA claim the input first. The next
    // session command is ordered behind it but never waits on its callback.
    if (i % 2) Call(browser, "isVisible", session);
    const auto won = Call(browser, "cancelHiddenInput",
                          {{Value("inputToken"), token}}) == Value(true);
    const auto start = GetTickCount64();
    while (*status == 0) {
      Check(GetTickCount64() - start < 5000, "Input cancellation stalled");
      Call(browser, "isVisible", session);
    }
    Check(*status == (won ? -1 : 1), "Wrong input cancellation result");
    if (won) ++cancelled;
  }
  Check(Script(browser, id, "two.value.length") == Value(std::to_string(20 - cancelled)),
        "Cancelled text reached the editor");
  std::cout << "STA races: cancelled=" << cancelled << ", accepted=" << 20 - cancelled
            << ", field verified." << std::endl;
  for (size_t i = 1; i < sessions.size(); ++i) {
    Check(Script(browser, sessions[i], "field.value === '' && !observed.length")
              == Value("true"), "Cross-source input");
  }

  // Queue all three sources before pumping replies. Each WebView must own
  // its in-flight action, release and editor, even with identical coordinates.
  for (const auto& source : sessions) {
    Check(Script(browser, source, R"JS(
      document.body.innerHTML =
        '<input id="parallel" style="position:fixed;left:0;top:0;width:280px;height:60px">';
      document.elementFromPoint(40,25)===parallel
    )JS") == Value("true"), "Parallel input fixture failed");
  }
  for (int phase = 0; phase < 2; ++phase) {
    auto completed = std::make_shared<std::vector<bool>>(sessions.size(), false);
    for (size_t i = 0; i < sessions.size(); ++i) {
      const auto& source = sessions[i];
      Map args{{Value("sessionId"), Value(source)},
               {Value("inputToken"), Value(source + ":parallel:" + std::to_string(phase))},
               {Value("deadlineUnixMs"), Value(static_cast<int64_t>(deadline))}};
      if (phase == 0) {
        args.emplace(Value("method"), Value("Input.dispatchMouseEvent"));
        args.emplace(Value("paramsJson"), Value(down));
        args.emplace(Value("releaseParamsJson"), Value(up));
      } else {
        args.emplace(Value("method"), Value("Input.insertText"));
        args.emplace(Value("paramsJson"),
                     Value("{\"text\":\"owner" + std::to_string(i) + "\"}"));
      }
      browser.Submit(
          flutter::MethodCall<Value>("dispatchHiddenInput",
                                     std::make_unique<Value>(std::move(args))),
          std::make_unique<flutter::MethodResultFunctions<Value>>(
              [i, completed](const Value*) {
                Check(!completed->at(i), "Duplicate parallel input reply");
                completed->at(i) = true;
              },
              [](const std::string& code, const std::string&, const Value*) {
                Check(false, code.c_str());
              },
              [] { Check(false, "Missing parallel input"); }));
    }
    const auto start = GetTickCount64();
    for (size_t i = 0; i < sessions.size(); ++i) {
      while (!completed->at(i)) {
        Check(GetTickCount64() - start < 5000, "Parallel inputs stalled");
        Check(Call(browser, "isVisible", session) == Value(false), "Unexpected foreground");
      }
      if (phase == 0) {
        Check(Script(browser, sessions[i], "document.activeElement===parallel") ==
                  Value("true"), "Wrong parallel focus");
      } else {
        Check(Script(browser, sessions[i], "parallel.value") ==
                  Value("\"owner" + std::to_string(i) + "\""), "Wrong editor");
      }
    }
  }
  std::cout << "Three concurrent native input sequences verified." << std::endl;
}
}  // namespace

int main(int argc, char** argv) {
  Check(argc == 2, "Pass a writable absolute test profile directory");
  Check(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)), "MTA init");
  if (std::string(argv[1]) == "--book-pipe") {
    const int code = mgread_plugin_runtime::book_test::Run();
    CoUninitialize();
    return code;
  }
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
    CheckHiddenInput(browser, sessions);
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
