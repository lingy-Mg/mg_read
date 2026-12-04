part of mgread_plugin_runtime;

extension _NativeRuntimeCatalogAdmission on _NativeRuntimeSupervisor {
  /// Only prove emptiness here. The Rust worker still owns catalog validation,
  /// pending removals, quarantine and recovery for any nonempty catalog.
  Future<bool> _catalogNeedsWorker() async {
    if (_testControlUri != null) return true;
    if (_isAndroid) {
      try {
        return await _NativeRuntimeSupervisor._channel
                .invokeMethod<bool>('catalogNeedsWorker')
                .timeout(_NativeRuntimeSupervisor._startupTimeout) ??
            true;
      } on PlatformException catch (error) {
        throw PluginRuntimeException(error.code, '无法检查原生数据源安装目录。');
      }
    }
    final catalog = File.fromUri(_dataRoot!.uri.resolve('catalog.json'));
    try {
      final file = await catalog.open();
      try {
        final bytes = await file.read(65);
        return bytes.length > 64 ||
            !_emptyNativeCatalog.hasMatch(
              utf8.decode(bytes, allowMalformed: true),
            );
      } finally {
        await file.close();
      }
    } on FileSystemException catch (error) {
      // Windows also uses ERROR_PATH_NOT_FOUND when the root is absent.
      final code = error.osError?.errorCode;
      return code != 2 && !(Platform.isWindows && code == 3);
    }
  }

  Future<bool> _hasCatalogOrWorker() async =>
      _startup != null || _stopUnconfirmed || await _catalogNeedsWorker();

  Future<void> _stopIfCatalogEmpty() async {
    if (_ready != null && !await _catalogNeedsWorker()) await _stopWorker();
  }
}

final _emptyNativeCatalog = RegExp(r'^[ \t\r\n]*\{[ \t\r\n]*\}[ \t\r\n]*$');

Object? _emptyNativeCatalogResult(String method, Map<String, Object?> params) =>
    switch (method) {
      'runtime.ping' => {'ok': true, 'nodeVersion': '', 'runtimeVersion': ''},
      'runtime.status.v1' => {
        'ok': true,
        'nodeVersion': '',
        'runtimeVersion': '',
        'runtimeKind': 'native-rust',
        'platform': Platform.operatingSystem,
        'arch': Abi.current().toString().split('_').last,
        'plugins': const <Object?>[],
        'uptimeMs': 0,
        'memory': {
          'arrayBuffers': 0,
          'external': 0,
          'heapTotal': 0,
          'heapUsed': 0,
          'rss': 0,
        },
      },
      'plugins.list.v1' || 'plugins.cache.usage.v1'
          when params['pluginId'] == null =>
        const <Object?>[],
      'plugins.transfer.list.v2' ||
      'plugins.transfer.offers.v1' => const <Object?>[],
      'plugins.recovery.consume.v1' => {'quarantinedCount': 0},
      'plugins.uninstallAll.v1' => {'removedCount': 0},
      'plugins.cache.clearAll.v1' => {'items': const <Object?>[]},
      'plugins.transfer.plan.v2' ||
      'plugins.transfer.offers.plan.v1' => _planWithoutNativeInstallations(
        (params['artifacts'] ?? params['offers']) as List,
      ),
      _
          when params['pluginId'] != null ||
              method.startsWith('runtime.sourceResource.') =>
        throw const PluginRuntimeException(
          'plugin_not_found',
          'Native plugin is not installed',
        ),
      _ => throw const PluginRuntimeException(
        'unsupported',
        'Capability is not supported by the native runtime',
      ),
    };

final _nativeTransferId = RegExp(r'^[a-zA-Z0-9._-]{1,160}$');
final _nativeTransferVersion = RegExp(
  r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
  r'(?:-((?:[0-9A-Za-z-]+\.)*[0-9A-Za-z-]+))?'
  r'(?:\+(?:[0-9A-Za-z-]+\.)*[0-9A-Za-z-]+)?$',
);
final _leadingZero = RegExp(r'^0[0-9]+$');
const _maxNativeVersionComponent = '18446744073709551615';

List<Object?> _planWithoutNativeInstallations(List<dynamic> items) {
  if (items.length > 1024) {
    throw const PluginRuntimeException(
      'invalid_format',
      'Transfer batch is too large',
    );
  }
  final seen = <String>{};
  final result = <Object?>[];
  for (final item in items.cast<Map<String, Object?>>()) {
    final id = item['id'] as String;
    final version = item['version'] as String;
    if (!_nativeTransferId.hasMatch(id) ||
        id == '.' ||
        id == '..' ||
        !seen.add(id)) {
      throw const PluginRuntimeException(
        'invalid_format',
        'Invalid transfer source ID',
      );
    }
    final supported =
        item['format'] == 'archive' && item['provenance'] == 'installed';
    if (supported && !_isNativeTransferVersion(version)) {
      throw const PluginRuntimeException(
        'invalid_format',
        'Invalid source version',
      );
    }
    result.add({
      'id': id,
      'version': version,
      'receiverVersion': null,
      'action': supported ? 'missing' : 'unavailable',
    });
  }
  return result;
}

bool _isNativeTransferVersion(String version) {
  final match = _nativeTransferVersion.firstMatch(version);
  if (match == null) return false;
  return [match[1]!, match[2]!, match[3]!].every((component) {
        final max = _maxNativeVersionComponent;
        return component.length < max.length ||
            (component.length == max.length && component.compareTo(max) <= 0);
      }) &&
      !(match[4]?.split('.').any(_leadingZero.hasMatch) ?? false);
}
