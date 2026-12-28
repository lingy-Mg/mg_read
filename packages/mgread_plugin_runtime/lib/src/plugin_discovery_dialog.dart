/// Standalone discovery actions. No inputs appear in a document, route or cursor.
part of mgread_plugin_runtime;

enum PluginDialogFieldKind { phone, code, text, password }

enum PluginDialogAction { request, submit, cancel }

enum PluginDialogState { stay, done, error }

final class PluginDialogField {
  const PluginDialogField({
    required this.id,
    required this.label,
    required this.kind,
    required this.maxLength,
  });
  final String id;
  final String label;
  final PluginDialogFieldKind kind;
  final int maxLength;
}

final class PluginDiscoveryFormDialogComponent
    extends PluginDiscoveryComponent {
  PluginDiscoveryFormDialogComponent({
    required super.id,
    required this.title,
    required this.label,
    required this.description,
    required List<PluginDialogField> fields,
    required this.submitLabel,
    required this.requestLabel,
    this.toggleValue,
    this.direct = false,
  }) : fields = List.unmodifiable(fields);

  final String title;
  final String label;
  final String? description;
  final List<PluginDialogField> fields;
  final String submitLabel;
  final String? requestLabel;
  final bool? toggleValue;
  final bool direct;
}

PluginDiscoveryFormDialogComponent _decodeDiscoveryFormDialog(
  Map<String, Object?> item,
  String id,
  String context,
) {
  final fields = _contentList(item, 'fields', context);
  final requestLabel = _contentNullableString(item, 'requestLabel', context);
  final toggle = item['toggleValue'];
  final direct = item['direct'];
  if ((toggle != null && (toggle is! bool || fields.isNotEmpty)) ||
      (direct != null && (direct != true || fields.isNotEmpty))) {
    _contentInvalid('Invalid zero-field action.');
  }
  if (fields.length > 8 || (requestLabel != null && fields.isEmpty))
    _contentInvalid('Invalid dialog fields.');
  final ids = <String>{};
  return PluginDiscoveryFormDialogComponent(
    id: id,
    requestLabel: requestLabel,
    toggleValue: toggle as bool?,
    direct: direct == true,
    title: _contentString(item, 'title', context),
    label: _contentString(item, 'label', context),
    description: _contentNullableString(item, 'description', context),
    submitLabel: _contentString(item, 'submitLabel', context),
    fields: fields.map((entry) {
      final field = _contentObject(entry, context);
      final key = _contentString(field, 'id', context);
      final maxLength = _contentInt(field, 'maxLength', context);
      final kind = _contentString(field, 'kind', context);
      if (!ids.add(key) ||
          !RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$').hasMatch(key) ||
          maxLength < 1 ||
          maxLength > 16384 ||
          (maxLength > 1024 &&
              (kind != 'password' ||
                  fields.length != 1 ||
                  item['requestLabel'] != null))) {
        _contentInvalid('Invalid dialog field.');
      }
      return PluginDialogField(
        id: key,
        label: _contentString(field, 'label', context),
        maxLength: maxLength,
        kind: PluginDialogFieldKind.values.firstWhere(
          (value) => value.name == kind,
          orElse: () => _contentInvalid('Unknown dialog field.'),
        ),
      );
    }).toList(),
  );
}

final class PluginDialogReply {
  const PluginDialogReply(
    this.state,
    this.message,
    this.retryAfterSeconds, {
    this.accountChanged = false,
  });
  final bool accountChanged;
  final PluginDialogState state;
  final String message;
  final int retryAfterSeconds;
}

final class SourceDialogInvocation extends PluginInvocation<PluginDialogReply> {
  SourceDialogInvocation({
    required this.pluginId,
    required this.id,
    required this.action,
    Map<String, String> values = const {},
  }) : values = Map.unmodifiable(values);
  final String pluginId;
  final String id;
  final PluginDialogAction action;
  final Map<String, String> values;

  SourceDiscoverInvocation get _document =>
      SourceDiscoverInvocation(pluginId: pluginId);
  @override
  Duration get _timeout => _contentTimeout;
  @override
  String get _wireMethod => _document._wireMethod;
  @override
  Map<String, Object?> get _wireParams => {
    ..._document._wireParams,
    'dialog': {'id': id, 'action': action.name, 'values': values},
  };

  @override
  PluginDialogReply _decodeResult(Object? value) {
    const context = 'Source dialog result';
    final document = _document._decodeResult(value);
    if (document is! PluginDiscoveryDocumentResult ||
        document.document.components.isNotEmpty) {
      _contentInvalid('Expected an empty document for a dialog action.');
    }
    final result = _contentObject(value, context);
    final reply = _contentObject(
      _contentField(result, 'dialogReply', context),
      context,
    );
    final state = _contentString(reply, 'state', context);
    final seconds = _contentInt(reply, 'retryAfterSeconds', context);
    final message = _contentString(reply, 'message', context);
    if (seconds < 0 ||
        seconds > 3600 ||
        message.length > 512 ||
        (reply.containsKey('accountChanged') &&
            (reply['accountChanged'] != true || state != 'done')))
      _contentInvalid('Invalid dialog reply.');
    return PluginDialogReply(
      PluginDialogState.values.firstWhere(
        (value) => value.name == state,
        orElse: () => _contentInvalid('Unknown dialog state.'),
      ),
      message,
      seconds,
      accountChanged: reply['accountChanged'] == true,
    );
  }
}
