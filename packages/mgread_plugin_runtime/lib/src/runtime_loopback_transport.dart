part of mgread_plugin_runtime;

final _runtimeLoopbackTransport = _RuntimeLoopbackTransport();

/// Creates a dedicated client for a private Runtime endpoint. Each caller
/// closes its client when the request, stream, or WebSocket upgrade ends.
final class _RuntimeLoopbackTransport extends HttpOverrides {
  HttpClient createClient({Duration? connectionTimeout}) {
    // Use Dart's base factory so application overrides cannot attach a proxy
    // route or a custom socket factory to Runtime connections.
    return super.createHttpClient(null)
      ..connectionTimeout = connectionTimeout
      ..findProxy = (uri) {
        if (uri.scheme != 'http' ||
            InternetAddress.tryParse(uri.host)?.isLoopback != true) {
          throw const PluginRuntimeException(
            'invalid_request',
            'Runtime transport requires a loopback HTTP endpoint.',
          );
        }
        return 'DIRECT';
      };
  }
}
