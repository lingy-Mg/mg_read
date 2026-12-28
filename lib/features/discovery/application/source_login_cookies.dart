/// The host chooses a supported origin. A source cannot request an export or
/// redirect a pasted credential to a URL of its choice.
library;

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

final class HgemeLoginCookies {
  HgemeLoginCookies(this._runtime);
  final PluginRuntime _runtime;
  static const sourceId = 'org.mgread.hgeme';
  static final _site = Uri.https('www.hgeme.com', '/');

  // This source always reloads the home page. Its signed-out, challenge and
  // failure screens contain a login action instead of the category list.
  Future<bool> _verify() async {
    final home = await _runtime.invoke(const SourceDiscoverInvocation(pluginId: sourceId));
    return home is PluginDiscoveryDocumentResult &&
        home.pluginId == sourceId &&
        home.document.components.whereType<PluginDiscoveryCategoryCollectionComponent>().any(
          (c) => c.id == 'channels' && c.categories.isNotEmpty,
        );
  }

  Future<void> copy(bool Function() active) => _runtime.copySiteCookies(pluginId: sourceId, site: _site, stillActive: active);

  Future<void> restore(String header) => _runtime.importSiteCookies(pluginId: sourceId, site: _site, header: header, verify: _verify);
}
