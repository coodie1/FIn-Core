import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:uuid/uuid.dart';

class ValidationErrorDetail {
  final String field;
  final String constraint;
  final dynamic value;

  ValidationErrorDetail({
    required this.field,
    required this.constraint,
    this.value,
  });

  Map<String, dynamic> toJson() => {
    'field': field,
    'constraint': constraint,
    if (value != null) 'value': value,
  };
}

class ApiError {
  final String code;
  final String message;
  final List<ValidationErrorDetail>? details;
  final String requestId;

  ApiError({
    required this.code,
    required this.message,
    this.details,
    String? requestId,
  }) : requestId = requestId ?? const Uuid().v4();

  Map<String, dynamic> toJson() => {
    'error': {
      'code': code,
      'message': message,
      if (details != null && details!.isNotEmpty)
        'details': details!.map((d) => d.toJson()).toList(),
      'request_id': requestId,
    },
  };

  Response toResponse(int statusCode) {
    return Response(
      statusCode,
      body: jsonEncode(toJson()),
      headers: {'content-type': 'application/json'},
    );
  }

  static Response badRequest(String message, {String? requestId}) => ApiError(
    code: 'BAD_REQUEST',
    message: message,
    requestId: requestId,
  ).toResponse(400);

  static Response unauthorized(String message, {String? requestId}) => ApiError(
    code: 'UNAUTHORIZED',
    message: message,
    requestId: requestId,
  ).toResponse(401);

  static Response forbidden(String message, {String? requestId}) => ApiError(
    code: 'FORBIDDEN',
    message: message,
    requestId: requestId,
  ).toResponse(403);

  /// Returned strictly when authoritative membership verification confirms
  /// the authenticated user has no active membership in the target workspace.
  /// HTTP status remains 403 for full client compatibility.
  static Response workspaceMembershipRevoked(
    String message, {
    String? requestId,
  }) => ApiError(
    code: 'WORKSPACE_MEMBERSHIP_REVOKED',
    message: message,
    requestId: requestId,
  ).toResponse(403);

  static Response notFound(String message, {String? requestId}) => ApiError(
    code: 'NOT_FOUND',
    message: message,
    requestId: requestId,
  ).toResponse(404);

  static Response conflict(String message, {String? requestId}) => ApiError(
    code: 'CONFLICT',
    message: message,
    requestId: requestId,
  ).toResponse(409);

  static Response validationError(
    String message,
    List<ValidationErrorDetail> details, {
    String? requestId,
  }) => ApiError(
    code: 'VALIDATION_ERROR',
    message: message,
    details: details,
    requestId: requestId,
  ).toResponse(422);

  static Response rateLimited(String message, {String? requestId}) => ApiError(
    code: 'RATE_LIMITED',
    message: message,
    requestId: requestId,
  ).toResponse(429);

  static Response internal(String message, {String? requestId}) => ApiError(
    code: 'INTERNAL_ERROR',
    message: message,
    requestId: requestId,
  ).toResponse(500);

  static Response serviceUnavailable(String message, {String? requestId}) =>
      ApiError(
        code: 'SERVICE_UNAVAILABLE',
        message: message,
        requestId: requestId,
      ).toResponse(503);
}
