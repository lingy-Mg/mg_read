part of mgread_plugin_runtime;

/// Session-only consent metadata. The opaque scope is never a credential or a URL.
@immutable
final class PluginAudioUsageOffer {
  const PluginAudioUsageOffer({
    required this.scope,
    required this.notice,
    required this.remainingMs,
  });
  final String scope;
  final String notice;
  final int? remainingMs;
}

int? _usageBalance(Map<String, Object?> data) {
  final value = _contentField(data, 'remainingMs', 'Audio usage');
  if (value == null) return null;
  if (value is! int || value < 0 || value > 9007199254740991)
    _contentInvalid('Invalid audio balance.');
  return value;
}

PluginAudioUsageOffer _decodeUsageOffer(Object? raw) {
  const context = 'Audio usage offer';
  final data = _contentObject(raw, context);
  final scope = _contentString(data, 'scope', context);
  final notice = _contentString(data, 'notice', context);
  if (!RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(scope) ||
      notice.length > 512)
    _contentInvalid('Invalid audio usage offer.');
  return PluginAudioUsageOffer(
    scope: scope,
    notice: notice,
    remainingMs: _usageBalance(data),
  );
}

enum PluginAudioUsageAction { open, sample, settle, close }

@immutable
final class PluginAudioUsageReply {
  const PluginAudioUsageReply({
    required this.stop,
    required this.remainingMs,
    this.message,
  });
  final bool stop;
  final int? remainingMs;
  final String? message;
}

/// Carries cumulative, rate-adjusted milliseconds on the private control path.
/// No discovery navigation, account action or web dialog is dispatched.
final class SourceAudioUsageInvocation
    extends PluginInvocation<PluginAudioUsageReply> {
  const SourceAudioUsageInvocation({
    required this.pluginId,
    required this.session,
    required this.scope,
    required this.action,
    required this.playedMs,
  });
  final String pluginId;
  final String session;
  final String scope;
  final PluginAudioUsageAction action;
  final int playedMs;

  SourceDiscoverInvocation get _document =>
      SourceDiscoverInvocation(pluginId: pluginId);
  @override
  Duration get _timeout => const Duration(seconds: 65);
  @override
  String get _wireMethod => _document._wireMethod;
  @override
  Map<String, Object?> get _wireParams => {
    ..._document._wireParams,
    'audioUsage': {
      'session': session,
      'scope': scope,
      'action': action.name,
      'playedMs': playedMs,
    },
  };

  @override
  PluginAudioUsageReply _decodeResult(Object? value) {
    const context = 'Audio usage reply';
    final document = _document._decodeResult(value);
    if (document is! PluginDiscoveryDocumentResult ||
        document.document.components.isNotEmpty)
      _contentInvalid('Unexpected audio document.');
    final reply = _contentObject(
      _contentField(_contentObject(value, context), 'audioUsageReply', context),
      context,
    );
    final status = _contentString(reply, 'status', context);
    final message = _contentNullableString(reply, 'message', context);
    if ((status != 'ok' && status != 'stop') ||
        (status == 'stop' && message == null) ||
        (message?.length ?? 0) > 512) {
      _contentInvalid('Invalid audio usage reply.');
    }
    return PluginAudioUsageReply(
      stop: status == 'stop',
      remainingMs: _usageBalance(reply),
      message: message,
    );
  }
}
