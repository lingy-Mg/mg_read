/// MgRead 插件 Runtime 的 Flutter 入口库。
///
/// 职责：
/// - 暴露版本化、强类型的 Runtime Facade 与插件内容调用模型。
/// - 统一管理 Windows/macOS/Android Runtime 的生命周期和内部 wire 协议。
///
/// 注意：
/// - Flutter 只能调用 [PluginRuntime.invoke]，不得获得 PID、端口或 WebSocket。
/// - 每个进程只能有一个 Node Runtime/VM，插件协议错误必须经 typed Facade 返回。
///
library mgread_plugin_runtime;

import 'src/content_limits.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';

import 'src/windows_job_object.dart';
import 'src/windows_browser_session_host.dart';
import 'src/webview_cookie_transfer.dart';
import 'src/android_node_browser_session_host.dart';

export 'src/webview_cookie_transfer.dart' show CookieTransferFailure;

part 'src/android_node_runtime_settings.dart';
part 'src/desktop_runtime_settings.dart';
part 'src/windows_system_proxy.dart';
part 'src/system_proxy.dart';
part 'src/runtime_loopback_transport.dart';
part 'src/desktop_supervisor.dart';
part 'src/desktop_lifecycle_gate.dart';
part 'src/desktop_plugin_artifact_io.dart';
part 'src/desktop_development_synchronization.dart';
part 'src/desktop_supervisor_bundle.dart';
part 'src/desktop_supervisor_support.dart';
part 'src/desktop_supervisor_http.dart';
part 'src/development_plugin_change.dart';
part 'src/android_supervisor.dart';
part 'src/android_node_process_supervisor.dart';
part 'src/plugin_content_summary.dart';
part 'src/plugin_content_invocation.dart';
part 'src/plugin_account.dart';
part 'src/plugin_content_decoder.dart';
part 'src/plugin_discovery_input.dart';
part 'src/plugin_discovery_dialog.dart';
part 'src/plugin_discovery_filters.dart';
part 'src/runtime_initialization.dart';
part 'src/plugin_invocation.dart';
part 'src/plugin_invocation_cancellation.dart';
part 'src/plugin_transfer_invocation.dart';
part 'src/plugin_artifact_importer.dart';
part 'src/plugin_runtime.dart';
part 'src/source_cookie_transfer.dart';
part 'src/source_resource_url.dart';
part 'src/source_resource_resolve_invocation.dart';
part 'src/plugin_audio_usage.dart';
part 'src/native_supervisor.dart';
part 'src/native_supervisor_catalog.dart';
part 'src/native_supervisor_transport.dart';
part 'src/runtime_error.dart';
part 'src/wire_connection.dart';
part 'src/native_supervisor_artifacts.dart';
part 'src/hybrid_supervisor.dart';
