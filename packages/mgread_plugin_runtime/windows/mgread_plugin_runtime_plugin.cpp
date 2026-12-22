#include "mgread_plugin_runtime_plugin.h"
#include "windows_browser_thread.h"

#include <flutter/standard_method_codec.h>

#include <memory>

namespace mgread_plugin_runtime {

void MgreadPluginRuntimePlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      registrar->messenger(), "mgread_plugin_runtime/browser_session",
      &flutter::StandardMethodCodec::GetInstance());
  auto plugin = std::make_unique<MgreadPluginRuntimePlugin>();
  channel->SetMethodCallHandler(
      [pointer = plugin.get()](const auto& call, auto result) {
        pointer->HandleMethodCall(call, std::move(result));
      });
  registrar->AddPlugin(std::move(plugin));
}

MgreadPluginRuntimePlugin::MgreadPluginRuntimePlugin() = default;

MgreadPluginRuntimePlugin::~MgreadPluginRuntimePlugin() = default;

void MgreadPluginRuntimePlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!browser_thread_) browser_thread_ = std::make_unique<BrowserThread>();
  browser_thread_->Submit(call, std::move(result));
}

}  // namespace mgread_plugin_runtime
