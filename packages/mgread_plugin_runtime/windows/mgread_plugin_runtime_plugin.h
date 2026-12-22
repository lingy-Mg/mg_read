#ifndef FLUTTER_PLUGIN_MGREAD_PLUGIN_RUNTIME_PLUGIN_H_
#define FLUTTER_PLUGIN_MGREAD_PLUGIN_RUNTIME_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <memory>

namespace mgread_plugin_runtime {

class BrowserThread;

class MgreadPluginRuntimePlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);
  MgreadPluginRuntimePlugin();
  ~MgreadPluginRuntimePlugin() override;
  MgreadPluginRuntimePlugin(const MgreadPluginRuntimePlugin&) = delete;
  MgreadPluginRuntimePlugin& operator=(const MgreadPluginRuntimePlugin&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::unique_ptr<BrowserThread> browser_thread_;
};

}  // namespace mgread_plugin_runtime

#endif
