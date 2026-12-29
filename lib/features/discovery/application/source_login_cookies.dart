/// The host chooses a supported origin. A source cannot request an export or
/// redirect a pasted credential to a URL of its choice.
library;

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

final class HgemeLoginCookies {
  HgemeLoginCookies(this._runtime);
  final PluginRuntime _runtime;
  static const sourceId = 'org.mgread.hgeme';
  static final _site = Uri.https('www.hgeme.com', '/');

  // Only legacy packages lack an identity check. A public home page must
  // never override an inconclusive or failed account result.
  Future<bool> _verify() async {
    final installed = await _runtime.invoke(const InstalledPluginsInvocation());
    final source = installed.where((source) => source.id == sourceId).firstOrNull;
    if (source == null || !SourceCookieTransfer.allowsSite(source, _site)) return false;
    if (source.account != null) {
      final identity = await _runtime.invoke(const SourceAccountInvocation(pluginId: sourceId, action: PluginAccountAction.state));
      return identity.status == PluginAccountStatus.signedIn;
    }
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
