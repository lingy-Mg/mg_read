part of mgread_plugin_runtime;

/// Host-only user action. Never serialize the header into a PluginInvocation,
/// diagnostic, plugin setting, page script or Runtime generation.
extension SourceCookieTransfer on PluginRuntime {
  static final _pendingEdits = <String>{};
  static const lifetime = WebViewCookieTransfer.lifetime;

  /// Metadata eligibility only. The action checks the installation again
  /// before the platform checks ownership and visibility of the local profile.
  static bool allowsSite(InstalledPlugin source, Uri site) {
    // Hgeme's form opens the same ordinary site WebView as discovery.
    // A dedicated website account never grants access to its profile here.
    final account = source.account;
    if (account != null &&
        !(account.usesForm &&
            source.id == 'org.mgread.hgeme' &&
            source.sourceUrl == 'https://www.hgeme.com/')) {
      return false;
    }
    return source.engine == PluginEngine.node &&
        source.enabled &&
        source.activeVersion != null &&
        !source.id.startsWith('mgaccount_') &&
        site.scheme == 'https' &&
        site.path == '/' &&
        !site.hasPort &&
        !site.hasQuery &&
        !site.hasFragment &&
        site.userInfo.isEmpty &&
        source.sourceUrl == site.toString();
  }

  Future<void> _withSiteCookies(
    String id,
    Uri site,
    Future<void> Function(WebViewCookieTransfer) action,
  ) async {
    if (!_pendingEdits.add(id)) throw CookieTransferFailure.busy;
    try {
      final list = await invoke(const InstalledPluginsInvocation());
      final source = list.where((item) => item.id == id).firstOrNull;
      if (source == null || !allowsSite(source, site)) {
        throw CookieTransferFailure.unsupported;
      }
      final supervisor = _supervisor;
      final node = supervisor is _HybridRuntimeSupervisor
          ? supervisor._node
          : supervisor;
      if (Platform.isWindows && node is _DesktopRuntimeSupervisor) {
        final browser = (await node._ensureStarted())._browserSessionHost;
        if (browser is! WindowsBrowserSessionHost)
          throw CookieTransferFailure.unsupported;
        await action(browser.siteCookies(id, source.displayName, site));
      } else if (Platform.isAndroid &&
          (node is _AndroidRuntimeSupervisor ||
              node is _AndroidNodeProcessSupervisor)) {
        await action(
          androidCookieTransfer(
            id,
            site,
            privateNode: node is _AndroidNodeProcessSupervisor,
          ),
        );
      } else {
        throw CookieTransferFailure.unsupported;
      }
    } on CookieTransferFailure {
      rethrow;
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'busy' => CookieTransferFailure.busy,
        'unsupported' => CookieTransferFailure.unsupported,
        _ => CookieTransferFailure.unavailable,
      };
    } on Object {
      throw CookieTransferFailure.unavailable;
    } finally {
      _pendingEdits.remove(id);
    }
  }

  /// Copy only the local profile after the clipboard warning. Navigating
  /// here could expire a session or prevent a backup during a site outage.
  Future<void> copySiteCookies({
    required String pluginId,
    required Uri site,
    required bool Function() stillActive,
  }) => _withSiteCookies(pluginId, site, (cookies) async {
    final text = await cookies.exportHeader();
    if (!stillActive()) throw CookieTransferFailure.busy;
    await Clipboard.setData(ClipboardData(text: text));
  });

  Future<void> importSiteCookies({
    required String pluginId,
    required Uri site,
    required String header,
    required Future<bool> Function() verify,
  }) => _withSiteCookies(
    pluginId,
    site,
    (cookies) => cookies.importHeader(header, verify),
  );
}
