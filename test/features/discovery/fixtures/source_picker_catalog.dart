/// 使用仓库中的真实来源清单与图标，便于在不启动插件的情况下复现数据源选择器。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/features/plugins/application/source_content_gateway.dart';

class PickerVisualCatalog {
  final sources = <PluginSourceDescriptor>[];
  final icons = <String, Uint8List>{};

  PickerVisualCatalog.fromProjects(Iterable<String> directories) {
    for (final name in directories) {
      final root = Directory('plugins/sources/$name');
      final json = jsonDecode(File('${root.path}/package.json').readAsStringSync()) as Map<String, dynamic>;
      final descriptor = json['mgread'] as Map<String, dynamic>;
      add(descriptor, json['version'] as String, descriptor['icon'] == null ? null : File('${root.path}/${descriptor['icon']}'));
    }
  }

  void add(Map<String, dynamic> descriptor, String version, File? icon) {
    final id = descriptor['id'] as String;
    if (icon != null) icons[id] = icon.readAsBytesSync();
    sources.add(
      PluginSourceDescriptor(
        id: id,
        displayName: descriptor['displayName'] as String,
        description: descriptor['description'] as String?,
        pluginVersion: version,
        r18: descriptor['r18'] == true,
        contentKinds: (descriptor['contentKinds'] as List).cast<String>().map(PluginContentKind.values.byName),
        // URL 只用于 SourceIcon 缓存寻址，实际字节由下方 provider 从插件原文件注入。
        iconUrl: icon == null ? null : Uri.http(InternetAddress.loopbackIPv4.address, '/v1/plugin-icon/$id').toString(),
      ),
    );
  }
}
