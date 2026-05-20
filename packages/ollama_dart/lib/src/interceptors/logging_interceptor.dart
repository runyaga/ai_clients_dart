import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import '../utils/request_id.dart';
import 'interceptor.dart';

/// Interceptor that logs HTTP requests and responses.
///
/// Adds `X-Request-ID` header if not already present.
/// Logs request/response details based on configured log level.
class LoggingInterceptor implements Interceptor {
  /// Logger instance.
  final Logger _logger;

  /// Log level.
  final Level logLevel;

  /// Fields to redact in logs.
  final List<String> redactionList;

  /// Creates a [LoggingInterceptor].
  LoggingInterceptor({required this.logLevel, required this.redactionList})
    : _logger = Logger('ollama_dart');

  @override
  Future<http.Response> intercept(
    RequestContext context,
    InterceptorNext next,
  ) async {
    final startTime = DateTime.now();

    // Add request ID if not present
    final requestId =
        context.request.headers['X-Request-ID'] ?? generateRequestId();

    final request = _ensureRequestId(context.request, requestId);

    // Store correlation ID in metadata
    final metadata = Map<String, dynamic>.from(context.metadata)
      ..['correlationId'] = requestId;

    // Log request
    if (_logger.level <= logLevel) {
      _logRequest(request, requestId);
    }

    try {
      final response = await next(
        context.copyWith(request: request, metadata: metadata),
      );

      // Log response
      if (_logger.level <= logLevel) {
        final duration = DateTime.now().difference(startTime);
        _logResponse(response, requestId, duration);
      }

      return response;
    } catch (e) {
      // Log error
      if (_logger.level <= logLevel) {
        final duration = DateTime.now().difference(startTime);
        _logError(e, requestId, duration);
      }
      rethrow;
    }
  }

  /// Returns the request unchanged. The X-Request-ID header is NOT
  /// added to the outgoing request.
  ///
  /// **Why:** Ollama's CORS allow-headers list does not include
  /// `X-Request-ID`. Adding it causes browser-origin requests (e.g.
  /// from WASM via `BrowserClient`) to fail the CORS preflight with:
  ///   "Request header field x-request-id is not allowed by
  ///    Access-Control-Allow-Headers in preflight response."
  ///
  /// The `requestId` is still used for client-side log correlation
  /// (see `_logRequest` / `_logResponse` / `_logError`) — it just
  /// isn't transmitted to the server.
  ///
  /// Upstream issue: github.com/davidmigloz/ai_clients_dart/issues/225
  http.BaseRequest _ensureRequestId(
    http.BaseRequest original,
    String requestId,
  ) {
    return original;
  }

  /// Logs request details.
  void _logRequest(http.BaseRequest request, String requestId) {
    final redactedHeaders = _redactHeaders(request.headers);
    _logger.info(
      '[$requestId] --> ${request.method} ${request.url}\n'
      '[$requestId] Headers: $redactedHeaders',
    );
  }

  /// Logs response details.
  void _logResponse(
    http.Response response,
    String requestId,
    Duration duration,
  ) {
    _logger.info(
      '[$requestId] <-- ${response.statusCode} (${duration.inMilliseconds}ms)',
    );
  }

  /// Logs error details.
  void _logError(Object error, String requestId, Duration duration) {
    _logger.warning(
      '[$requestId] <-- ERROR (${duration.inMilliseconds}ms): $error',
    );
  }

  /// Redacts sensitive headers.
  Map<String, String> _redactHeaders(Map<String, String> headers) {
    return headers.map((key, value) {
      final lowerKey = key.toLowerCase();
      if (redactionList.any((r) => lowerKey.contains(r.toLowerCase()))) {
        return MapEntry(key, '[REDACTED]');
      }
      return MapEntry(key, value);
    });
  }
}
