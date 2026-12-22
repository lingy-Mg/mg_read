// Test executable only. Forward Flutter's binary method calls unchanged to
// BrowserThread. A frame starts with two little-endian uint32s (id, length).
// Pipe I/O stays on the caller thread, never on the WebView2 STA.
#ifndef MGREAD_WINDOWS_BROWSER_BOOK_BRIDGE_H_
#define MGREAD_WINDOWS_BROWSER_BOOK_BRIDGE_H_

#include "windows_browser_thread.h"
#include <flutter/standard_method_codec.h>

#include <array>
#include <cstdint>
#include <cstring>
#include <vector>

namespace mgread_plugin_runtime {
namespace book_test {
using Value = flutter::EncodableValue;
using Codec = flutter::StandardMethodCodec;
using Frame = std::array<uint32_t, 2>;

inline void Reply(uint32_t id, std::unique_ptr<std::vector<uint8_t>> data) {
  const Frame frame{id, static_cast<uint32_t>(data->size())};
  const auto pipe = GetStdHandle(STD_OUTPUT_HANDLE);
  DWORD sent = 0;
  if (!WriteFile(pipe, frame.data(), sizeof(frame), &sent, nullptr) ||
      sent != sizeof(frame) ||
      !WriteFile(pipe, data->data(), frame[1], &sent, nullptr) || sent != frame[1]) {
    ExitProcess(3);
  }
}

inline int Run() {
  const auto pipe = GetStdHandle(STD_INPUT_HANDLE);
  if (GetFileType(pipe) != FILE_TYPE_PIPE) return 2;
  BrowserThread browser;
  std::vector<uint8_t> pending;
  std::array<uint8_t, 16384> buffer{};
  for (;;) {
    MSG msg{};
    while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&msg);
      DispatchMessage(&msg);
    }
    DWORD available = 0;
    if (!PeekNamedPipe(pipe, nullptr, 0, nullptr, &available, nullptr)) {
      return GetLastError() == ERROR_BROKEN_PIPE && pending.empty() ? 0 : 3;
    }
    if (!available) {
      MsgWaitForMultipleObjectsEx(0, nullptr, 5, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
      continue;
    }
    DWORD received = 0;
    if (!ReadFile(pipe, buffer.data(), (std::min)(available, static_cast<DWORD>(buffer.size())),
                  &received, nullptr) || !received) return 3;
    pending.insert(pending.end(), buffer.begin(), buffer.begin() + received);
    while (pending.size() >= sizeof(Frame)) {
      Frame frame{};
      std::memcpy(frame.data(), pending.data(), sizeof(frame));
      const auto id = frame[0];
      if (!frame[1] || frame[1] > 2 * 1024 * 1024) return 4;
      const auto length = sizeof(frame) + frame[1];
      if (pending.size() < length) break;
      const auto call = Codec::GetInstance().DecodeMethodCall(
          pending.data() + sizeof(frame), frame[1]);
      pending.erase(pending.begin(), pending.begin() + length);
      if (!call || call->method_name() == "show") return 5;
      DWORD foreground = 0;
      GetWindowThreadProcessId(GetForegroundWindow(), &foreground);
      if (foreground == GetCurrentProcessId()) return 6;
      browser.Submit(*call, std::make_unique<flutter::MethodResultFunctions<Value>>(
          [id](const Value* value) {
            Reply(id, Codec::GetInstance().EncodeSuccessEnvelope(value));
          },
          [id](const std::string& code, const std::string& message, const Value* details) {
            Reply(id, Codec::GetInstance().EncodeErrorEnvelope(code, message, details));
          },
          [id]() { Reply(id, Codec::GetInstance().EncodeErrorEnvelope("unsupported")); }));
    }
  }
}
}  // namespace book_test
}  // namespace mgread_plugin_runtime
#endif
