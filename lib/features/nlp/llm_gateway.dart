import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/domain/money.dart';
import 'draft_transaction.dart';

/// Client boundary for a trusted server-side LLM proxy. Implementations only
/// return uncommitted drafts; repository access intentionally lives elsewhere.
abstract interface class ILlmGateway {
  Future<DraftTransaction?> parseComplexPrompt(String prompt,
      {String? activeWorkspaceId});
}

/// Production no-op gateway used when no trusted server-side LLM proxy is
/// configured. Always returns `null` (never emits mock/fabricated drafts).
class DisabledLlmGateway implements ILlmGateway {
  const DisabledLlmGateway();

  @override
  Future<DraftTransaction?> parseComplexPrompt(String prompt,
      {String? activeWorkspaceId}) async {
    return null;
  }
}

/// No-network implementation used by the prototype until a proxy is configured.
/// A response can be injected in tests or demos; the default is no suggestion.
class MockLlmGateway implements ILlmGateway {
  MockLlmGateway({this.response});

  final Map<String, Object?>? response;

  @override
  Future<DraftTransaction?> parseComplexPrompt(String prompt,
      {String? activeWorkspaceId}) async {
    if (response == null) return null;
    return _decodeDraft(response!, prompt);
  }
}

/// HTTP adapter for a remote server-side proxy. It has no API-key parameter,
/// secret header, or direct third-party model integration.
class HttpLlmGateway implements ILlmGateway {
  HttpLlmGateway({required this.endpoint, http.Client? client})
      : _ownsClient = client == null,
        _client = client ?? http.Client();

  final Uri endpoint;
  final http.Client _client;
  final bool _ownsClient;

  /// Closes the underlying HTTP client only if owned by this gateway.
  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  @override
  Future<DraftTransaction?> parseComplexPrompt(String prompt,
      {String? activeWorkspaceId}) async {
    final response = await _client.post(endpoint,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({
          'schemaVersion': 1,
          'prompt': prompt,
          'activeWorkspaceId': activeWorkspaceId,
          'responseSchema': draftResponseSchema,
        }));
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      return _decodeDraft(decoded, prompt);
    } on FormatException {
      return null;
    } on RangeError {
      return null;
    }
  }
}

const Map<String, Object?> draftResponseSchema = {
  'schemaVersion': 1,
  'required': [
    'schemaVersion',
    'intent',
    'amountInPaisa',
    'personName',
    'description',
    'workspaceHint',
    'date',
    'missingFields',
    'confidence'
  ],
  'additionalProperties': false,
};

DraftTransaction _decodeDraft(Map<String, dynamic> json, String prompt) {
  const keys = {
    'schemaVersion',
    'intent',
    'amountInPaisa',
    'personName',
    'description',
    'workspaceHint',
    'date',
    'missingFields',
    'confidence'
  };
  if (json.keys.toSet().difference(keys).isNotEmpty ||
      json.length != keys.length ||
      !json.keys.toSet().containsAll(keys) ||
      json['schemaVersion'] != 1) {
    throw const FormatException('Invalid draft response schema.');
  }
  final intentValue = json['intent'];
  if (intentValue is! String ||
      !NlpIntent.values.any((intent) => intent.name == intentValue) ||
      intentValue == NlpIntent.ambiguous.name) {
    throw const FormatException('Invalid draft intent.');
  }
  final rawAmount = json['amountInPaisa'];
  Money? amount;
  if (rawAmount != null) {
    if (rawAmount is! int || rawAmount == 0) {
      throw const FormatException('Amount must be non-zero integer paisa.');
    }
    amount = Money.fromPaisa(rawAmount);
  }
  String? readNullableString(String key) {
    final value = json[key];
    if (value != null && value is! String) {
      throw FormatException('$key must be a string or null.');
    }
    if (value is String && value.length > 500) {
      throw FormatException('$key is too long.');
    }
    return value as String?;
  }

  final dateValue = json['date'];
  DateTime? date;
  if (dateValue != null) {
    if (dateValue is! String) throw const FormatException('Invalid date.');
    date = DateTime.tryParse(dateValue);
    if (date == null) throw const FormatException('Invalid date.');
  }
  final rawMissing = json['missingFields'];
  if (rawMissing is! List ||
      rawMissing.any((field) => field is! String || field.length > 120)) {
    throw const FormatException('Invalid missingFields.');
  }
  final confidenceValue = json['confidence'];
  if (confidenceValue is! num ||
      !confidenceValue.isFinite ||
      confidenceValue < 0 ||
      confidenceValue > 1) {
    throw const FormatException('Invalid confidence.');
  }

  final intent = NlpIntent.values.byName(intentValue);
  final personName = readNullableString('personName');
  final description = readNullableString('description');
  if (description != null && description.trim().isEmpty) {
    throw const FormatException('Description cannot be empty.');
  }
  final missing = rawMissing.cast<String>().toSet().toList();
  if (amount == null) missing.add('What was the amount?');
  if (![NlpIntent.sharedExpense, NlpIntent.expense].contains(intent) &&
      (personName == null || personName.trim().isEmpty)) {
    missing.add(intent == NlpIntent.gaveMoney || intent == NlpIntent.debtOwed
        ? 'Who did you pay?'
        : 'Who paid you?');
  }
  return DraftTransaction(
      rawText: prompt,
      intent: intent,
      amount: amount,
      personName: personName?.trim(),
      description: description,
      workspaceHint: readNullableString('workspaceHint'),
      date: date,
      missingFields: missing,
      confidence: confidenceValue.toDouble());
}
