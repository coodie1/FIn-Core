import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'package:http/http.dart' as http;

/// Categorized authentication failure types used for sanitized diagnostics,
/// retry decisions, and clear user-facing error messages.
enum AuthFailureCategory {
  offlineOrUnreachable,
  dnsFailure,
  tlsHandshake,
  connectionReset,
  timeout,
  httpClientError,
  malformedResponse,
  backendAuthRejected,
  backendServerError,
  rateLimited,
  firebaseTokenFailure,
  unexpected,
}

/// Strictly sanitized diagnostic snapshot for an authentication request.
///
/// Guarantees:
/// - Never records passwords, ID tokens, JWTs, refresh tokens, authorization
///   headers, email addresses, response bodies, or financial data.
/// - Safe to log via `developer.log` and display a short reference code in UI.
class AuthDiagnosticEvent {
  final AuthFailureCategory category;
  final String exceptionType;
  final String endpointPath;
  final int? httpStatus;
  final int elapsedMs;
  final String? requestId;
  final int attempt;
  final int? osErrorCode;
  final DateTime timestampUtc;
  final String referenceCode;
  final bool retryable;

  const AuthDiagnosticEvent({
    required this.category,
    required this.exceptionType,
    required this.endpointPath,
    this.httpStatus,
    required this.elapsedMs,
    this.requestId,
    required this.attempt,
    this.osErrorCode,
    required this.timestampUtc,
    required this.referenceCode,
    required this.retryable,
  });

  /// Formats a single sanitized structured line for developer logs.
  String toLogLine() {
    final parts = <String>[
      'ref=$referenceCode',
      'cat=${category.name}',
      'type=$exceptionType',
      'path=$endpointPath',
      'attempt=$attempt',
      'elapsed_ms=$elapsedMs',
      if (httpStatus != null) 'status=$httpStatus',
      if (osErrorCode != null) 'os_code=$osErrorCode',
      if (requestId != null) 'req_id=$requestId',
      'retryable=$retryable',
    ];
    return parts.join(' ');
  }

  /// Safe one-line summary safe to show in the app UI.
  String toUserMessage({bool retried = false}) {
    final retryNote = retried ? ' (after automatic retry)' : '';
    switch (category) {
      case AuthFailureCategory.dnsFailure:
        return 'Could not resolve the UdharBook server address. Check your internet connection or DNS settings. [Ref: $referenceCode]';
      case AuthFailureCategory.tlsHandshake:
        return 'Secure connection (TLS) to UdharBook server failed. Check your device date/time and network security. [Ref: $referenceCode]';
      case AuthFailureCategory.connectionReset:
        return 'Connection to UdharBook server was reset$retryNote. The server may be restarting — please try again. [Ref: $referenceCode]';
      case AuthFailureCategory.timeout:
        return 'Server request timed out$retryNote. If the server was waking up, please wait a moment and try again. [Ref: $referenceCode]';
      case AuthFailureCategory.offlineOrUnreachable:
        return 'Unable to reach UdharBook server$retryNote. Check your internet connection and try again. [Ref: $referenceCode]';
      case AuthFailureCategory.httpClientError:
        return 'Network request failed before reaching the server$retryNote. Please check your connection and try again. [Ref: $referenceCode]';
      case AuthFailureCategory.malformedResponse:
        return 'Received an unexpected response from the UdharBook server. Please try again shortly. [Ref: $referenceCode]';
      case AuthFailureCategory.backendAuthRejected:
        return 'Authentication credentials were rejected by the server. Please sign in again. [Ref: $referenceCode]';
      case AuthFailureCategory.rateLimited:
        return 'Too many sign-in attempts. Please wait a minute and try again. [Ref: $referenceCode]';
      case AuthFailureCategory.backendServerError:
        final statusText = httpStatus != null ? ' (HTTP $httpStatus)' : '';
        return 'UdharBook server is temporarily unavailable$statusText$retryNote. Please try again. [Ref: $referenceCode]';
      case AuthFailureCategory.firebaseTokenFailure:
        return 'Could not obtain a valid Firebase sign-in token. Please sign in again. [Ref: $referenceCode]';
      case AuthFailureCategory.unexpected:
        return 'An unexpected error occurred during sign-in. Please try again. [Ref: $referenceCode]';
    }
  }
}

/// Classifies, sanitizes, and logs authentication request failures.
class AuthDiagnosticsClassifier {
  static final RegExp _safeRequestIdPattern = RegExp(r'^[A-Za-z0-9._\-]{1,64}$');
  static const int maxHistoryLength = 10;

  final List<AuthDiagnosticEvent> _history = [];
  final void Function(String line)? _logSink;

  AuthDiagnosticsClassifier({void Function(String line)? logSink})
      : _logSink = logSink;

  List<AuthDiagnosticEvent> get recentEvents => List.unmodifiable(_history);
  AuthDiagnosticEvent? get lastEvent => _history.isEmpty ? null : _history.last;

  /// Sanitizes an optional `x-request-id` / `rndr-id` response header value.
  static String? sanitizeRequestId(Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) return null;
    for (final key in const ['x-request-id', 'rndr-id', 'cf-ray']) {
      for (final entry in headers.entries) {
        if (entry.key.toLowerCase() == key) {
          final value = entry.value.trim();
          if (_safeRequestIdPattern.hasMatch(value)) {
            return value;
          }
        }
      }
    }
    return null;
  }

  /// Ensures only a path (starting with `/`, stripped of query/fragment) is kept.
  static String sanitizeEndpointPath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return '/';
    final uri = Uri.tryParse(trimmed);
    final path = (uri != null && uri.path.isNotEmpty) ? uri.path : trimmed;
    final clean = path.split('?').first.split('#').first;
    return clean.startsWith('/') ? clean : '/$clean';
  }

  static String _buildReferenceCode(
    AuthFailureCategory category,
    int? httpStatus,
    int? osErrorCode,
  ) {
    final prefix = switch (category) {
      AuthFailureCategory.dnsFailure => 'DNS',
      AuthFailureCategory.tlsHandshake => 'TLS',
      AuthFailureCategory.connectionReset => 'RST',
      AuthFailureCategory.timeout => 'TMO',
      AuthFailureCategory.offlineOrUnreachable => 'NET',
      AuthFailureCategory.httpClientError => 'CLI',
      AuthFailureCategory.malformedResponse => 'FMT',
      AuthFailureCategory.backendAuthRejected => 'AUTH',
      AuthFailureCategory.backendServerError => 'SRV',
      AuthFailureCategory.rateLimited => 'LIM',
      AuthFailureCategory.firebaseTokenFailure => 'FB',
      AuthFailureCategory.unexpected => 'UNK',
    };
    if (httpStatus != null) return '$prefix-$httpStatus';
    if (osErrorCode != null) return '$prefix-$osErrorCode';
    return prefix;
  }

  /// Classifies a thrown exception without inspecting or logging sensitive text.
  AuthDiagnosticEvent recordException(
    Object error, {
    required String endpointPath,
    required int elapsedMs,
    required int attempt,
    Map<String, String>? responseHeaders,
  }) {
    final safePath = sanitizeEndpointPath(endpointPath);
    final requestId = sanitizeRequestId(responseHeaders);
    final exceptionType = error.runtimeType.toString();

    AuthFailureCategory category;
    int? osErrorCode;
    bool retryable = false;

    if (error is TimeoutException) {
      category = AuthFailureCategory.timeout;
      retryable = true;
    } else if (error is HandshakeException || error is TlsException) {
      // TLS / certificate validation failures MUST fail closed — never retry.
      category = AuthFailureCategory.tlsHandshake;
      retryable = false;
    } else if (error is SocketException) {
      osErrorCode = error.osError?.errorCode;
      final lowerMsg = error.message.toLowerCase();
      final lowerOsMsg = (error.osError?.message ?? '').toLowerCase();
      final combined = '$lowerMsg $lowerOsMsg';

      if (combined.contains('failed host lookup') ||
          combined.contains('no address associated') ||
          combined.contains('name or service not known') ||
          osErrorCode == 7 || // EAI_NONAME / Android host lookup
          osErrorCode == 11001) {
        // Windows WSAHOST_NOT_FOUND
        category = AuthFailureCategory.dnsFailure;
        retryable = false;
      } else if (combined.contains('reset') ||
          combined.contains('broken pipe') ||
          combined.contains('closed') ||
          osErrorCode == 104 || // Linux ECONNRESET
          osErrorCode == 54 || // Darwin ECONNRESET
          osErrorCode == 10054) {
        // Windows WSAECONNRESET
        category = AuthFailureCategory.connectionReset;
        retryable = true;
      } else {
        category = AuthFailureCategory.offlineOrUnreachable;
        // Connection refused / transient unreachable can occur while a container wakes.
        retryable = combined.contains('connection refused') ||
            osErrorCode == 111 ||
            osErrorCode == 61;
      }
    } else if (error is http.ClientException) {
      final lower = error.message.toLowerCase();
      if (lower.contains('failed host lookup') ||
          lower.contains('no address associated')) {
        category = AuthFailureCategory.dnsFailure;
        retryable = false;
      } else if (lower.contains('connection closed') ||
          lower.contains('connection reset') ||
          lower.contains('before full header')) {
        category = AuthFailureCategory.connectionReset;
        retryable = true;
      } else {
        category = AuthFailureCategory.httpClientError;
        retryable = false;
      }
    } else if (error is FormatException) {
      category = AuthFailureCategory.malformedResponse;
      retryable = false;
    } else {
      category = AuthFailureCategory.unexpected;
      retryable = false;
    }

    final event = AuthDiagnosticEvent(
      category: category,
      exceptionType: exceptionType,
      endpointPath: safePath,
      elapsedMs: elapsedMs < 0 ? 0 : elapsedMs,
      requestId: requestId,
      attempt: attempt,
      osErrorCode: osErrorCode,
      timestampUtc: DateTime.now().toUtc(),
      referenceCode: _buildReferenceCode(category, null, osErrorCode),
      retryable: retryable,
    );
    _appendAndLog(event);
    return event;
  }

  /// Classifies a non-200 HTTP response or malformed 200 payload.
  AuthDiagnosticEvent recordHttpFailure({
    required AuthFailureCategory category,
    required String endpointPath,
    required int httpStatus,
    required int elapsedMs,
    required int attempt,
    Map<String, String>? responseHeaders,
    bool retryable = false,
  }) {
    final event = AuthDiagnosticEvent(
      category: category,
      exceptionType: 'HttpResponse',
      endpointPath: sanitizeEndpointPath(endpointPath),
      httpStatus: httpStatus,
      elapsedMs: elapsedMs < 0 ? 0 : elapsedMs,
      requestId: sanitizeRequestId(responseHeaders),
      attempt: attempt,
      timestampUtc: DateTime.now().toUtc(),
      referenceCode: _buildReferenceCode(category, httpStatus, null),
      retryable: retryable,
    );
    _appendAndLog(event);
    return event;
  }

  /// Records a Firebase token acquisition / verification failure safely.
  AuthDiagnosticEvent recordFirebaseTokenFailure(
    Object error, {
    required int elapsedMs,
  }) {
    final event = AuthDiagnosticEvent(
      category: AuthFailureCategory.firebaseTokenFailure,
      exceptionType: error.runtimeType.toString(),
      endpointPath: '/firebase/id-token',
      elapsedMs: elapsedMs < 0 ? 0 : elapsedMs,
      attempt: 1,
      timestampUtc: DateTime.now().toUtc(),
      referenceCode: 'FB-TOK',
      retryable: false,
    );
    _appendAndLog(event);
    return event;
  }

  void _appendAndLog(AuthDiagnosticEvent event) {
    _history.add(event);
    if (_history.length > maxHistoryLength) {
      _history.removeAt(0);
    }
    final line = event.toLogLine();
    if (_logSink != null) {
      _logSink(line);
    } else {
      developer.log(line, name: 'UdharBook.AuthDiag');
    }
  }
}
