import '../models/api_error.dart';

class Validator {
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );

  static final RegExp _emailRegex = RegExp(
    r'^[a-zA-Z0-9.!#$%&’*+/=?^_`{|}~-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*$',
  );

  static final RegExp _phoneRegex = RegExp(
    r'^\+?[0-9]{10,15}$',
  );

  static bool isValidUuid(String? value) {
    if (value == null) return false;
    return _uuidRegex.hasMatch(value);
  }

  static bool isValidEmail(String? value) {
    if (value == null || value.trim().isEmpty) return true; // Optional check
    return _emailRegex.hasMatch(value.trim());
  }

  static bool isValidPhone(String? value) {
    if (value == null || value.trim().isEmpty) return true; // Optional check
    final cleaned = value.replaceAll(RegExp(r'[\s\-\(\)]'), '');
    return _phoneRegex.hasMatch(cleaned);
  }

  static DateTime? parseIsoDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is String) {
      return DateTime.tryParse(value);
    }
    return null;
  }
}

class ValidationResult {
  final List<ValidationErrorDetail> errors;

  ValidationResult([List<ValidationErrorDetail>? errors])
      : errors = errors ?? [];

  bool get isValid => errors.isEmpty;

  void addError(String field, String constraint, [dynamic value]) {
    errors.add(ValidationErrorDetail(
      field: field,
      constraint: constraint,
      value: value,
    ));
  }
}
