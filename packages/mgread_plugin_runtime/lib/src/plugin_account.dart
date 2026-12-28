part of mgread_plugin_runtime;

/// An account extension never exports the underlying browser identity or cookies.
final class PluginWebsiteAccount {
  const PluginWebsiteAccount({required this.loginUrl, this.bottom = const []});
  final Uri? loginUrl;
  bool get usesForm => loginUrl == null;
  final List<PluginAccountDestination> bottom;

  static PluginWebsiteAccount? _decode(Map<String, Object?> item) {
    if (item['account'] == null) return null;
    final data = _contentObject(item['account'], 'Account metadata');
    final form = data['mode'] == 'form';
    if (form && data.containsKey('loginUrl'))
      _contentInvalid('Unexpected account URL.');
    final url = form
        ? null
        : Uri.tryParse(_contentString(data, 'loginUrl', 'Account metadata'));
    final site = Uri.tryParse(item['sourceUrl'] as String? ?? '');
    if (!form &&
        (url == null ||
            url.scheme != 'https' ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty ||
            url.hasQuery ||
            url.hasFragment ||
            site == null ||
            site.scheme != 'https' ||
            site.host.isEmpty ||
            site.origin != url.origin)) {
      _contentInvalid('Invalid account website.');
    }
    final navigation = item['navigation'];
    final ids = <String>{};
    final bottom = <PluginAccountDestination>[];
    if (navigation != null) {
      for (final value in _contentList(
        _contentObject(navigation, 'Navigation'),
        'bottom',
        'Bottom navigation',
      )) {
        final row = _contentObject(value, 'Navigation item');
        final page = _contentObject(row['page'], 'Account page');
        final id = _contentString(row, 'id', 'Navigation item');
        final label = _contentString(row, 'label', 'Navigation item');
        final icon = _contentString(row, 'icon', 'Navigation item');
        final target = _contentString(page, 'target', 'Account page');
        if (!RegExp(r'^[a-z0-9_-]{1,48}$').hasMatch(id) ||
            !ids.add(id) ||
            label.trim().isEmpty ||
            label.length > 8 ||
            bottom.length >= 2 ||
            !const {'books', 'star', 'history'}.contains(icon) ||
            !const {'profile', 'discover'}.contains(row['insertBefore']) ||
            !const {'active', 'signedIn'}.contains(row['visibleWhen']) ||
            page['kind'] != 'account' ||
            target.isEmpty ||
            target.length > 128) {
          _contentInvalid('Invalid account destination.');
        }
        bottom.add(
          PluginAccountDestination(
            id: id,
            label: label,
            icon: icon,
            target: target,
            beforeDiscover: row['insertBefore'] == 'discover',
            requiresSignIn: row['visibleWhen'] == 'signedIn',
          ),
        );
      }
    }
    return PluginWebsiteAccount(
      loginUrl: url,
      bottom: List.unmodifiable(bottom),
    );
  }
}

final class PluginAccountDestination {
  const PluginAccountDestination({
    required this.id,
    required this.label,
    required this.icon,
    required this.target,
    this.beforeDiscover = false,
    this.requiresSignIn = false,
  });
  final String id;
  final String label;
  final String icon;
  final String target;
  final bool beforeDiscover;
  final bool requiresSignIn;
}

enum PluginAccountAction { state, login, close, logout, page, foreground }

enum PluginAccountStatus { signedIn, signedOut, unknown }

/// Account requests reuse the validated discovery document transport. Only
/// the dedicated invocation can select a private operation.
final class SourceAccountInvocation
    extends PluginInvocation<PluginAccountResult> {
  const SourceAccountInvocation({
    required this.pluginId,
    required this.action,
    this.target,
    this.collectionId,
    this.cursor,
  });

  final String pluginId;
  final PluginAccountAction action;
  final String? target;
  final String? collectionId;
  final String? cursor;

  SourceDiscoverInvocation get _document => SourceDiscoverInvocation(
    pluginId: pluginId,
    target: target,
    collectionId: collectionId,
    cursor: cursor,
  );

  @override
  Duration get _timeout => _contentTimeout;
  @override
  String get _wireMethod => _document._wireMethod;
  @override
  Map<String, Object?> get _wireParams => {
    ..._document._wireParams,
    'accountAction': action.name,
  };

  @override
  PluginAccountResult _decodeResult(Object? value) {
    final document = _document._decodeResult(value);
    if (action == PluginAccountAction.page) {
      if ((collectionId == null &&
              document is! PluginDiscoveryDocumentResult) ||
          (collectionId != null &&
              (document is! PluginDiscoveryAppendResult ||
                  document.collectionId != collectionId))) {
        _contentInvalid('Account page does not match request.');
      }
      return PluginAccountResult(PluginAccountStatus.signedIn, document);
    }
    final result = _contentObject(value, 'Account result');
    if (document is! PluginDiscoveryDocumentResult)
      _contentInvalid('Expected an account document.');
    final status = switch (result['accountStatus']) {
      'signedIn' => PluginAccountStatus.signedIn,
      'signedOut' => PluginAccountStatus.signedOut,
      'unknown' => PluginAccountStatus.unknown,
      _ => _contentInvalid('Invalid account status.'),
    };
    final interval = result['foregroundIntervalSeconds'];
    if (interval != null &&
        (interval is! int ||
            interval < 300 ||
            interval > 86400 ||
            status != PluginAccountStatus.signedIn ||
            action != PluginAccountAction.state)) {
      _contentInvalid('Invalid foreground interval.');
    }
    return PluginAccountResult(
      status,
      status == PluginAccountStatus.signedIn ||
              document.document.components
                  .whereType<PluginDiscoveryFormDialogComponent>()
                  .isNotEmpty
          ? document
          : null,
      interval is int ? Duration(seconds: interval) : null,
    );
  }
}

final class PluginAccountResult {
  const PluginAccountResult(
    this.status, [
    this.content,
    this.foregroundInterval,
  ]);
  final PluginAccountStatus status;
  final PluginDiscoverResult? content;
  final Duration? foregroundInterval;
}
