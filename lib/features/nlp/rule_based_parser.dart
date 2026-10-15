import '../../core/domain/money.dart';
import 'draft_transaction.dart';

class RuleBasedParser {
  static final _amountPattern = RegExp(r'(?:(?:rs\.?|pkr)\s*)?(-?\d[\d,]*(?:\.\d+)?\s*(?:k|thousand|lakh|lac|crore|cr)?)', caseSensitive: false);
  DraftTransaction parse(String input) {
    final text = input.trim();
    final lower = text.toLowerCase();
    var intent = NlpIntent.ambiguous;
    if (RegExp(r'\b(split|shared|divide|bill split)\b').hasMatch(lower)) {
      intent = NlpIntent.sharedExpense;
    } else if (RegExp(r'\b(rent|tenant|monthly rent)\b').hasMatch(lower)) {
      intent = NlpIntent.rentCollection;
    } else if (RegExp(r'\b(received|got back|paid me|returned|repaid)\b').hasMatch(lower)) {
      intent = NlpIntent.gotMoney;
    } else if (RegExp(r'\b(gave|lent|loaned|udhar diya|paid to)\b').hasMatch(lower)) {
      intent = NlpIntent.gaveMoney;
    } else if (RegExp(r'\b(owes me|borrowed from me)\b').hasMatch(lower)) {
      intent = NlpIntent.debtOwed;
    } else if (RegExp(r'\b(paid|spent|bought|expense)\b').hasMatch(lower)) {
      intent = NlpIntent.expense;
    }

    Money? amount;
    final match = _amountPattern.firstMatch(text);
    if (match != null) {
      try { amount = _parseAmount(match.group(1)!); } on FormatException { amount = null; } on RangeError { amount = null; }
    }
    var cleaned = text;
    if (match != null) cleaned = '${text.substring(0, match.start)} ${text.substring(match.end)}';
    final person = _extractPerson(cleaned, intent) ?? _extractLoosePerson(text, intent);
    final missing = <String>[];
    if (intent == NlpIntent.ambiguous) missing.add('What would you like to record?');
    if (amount == null) missing.add('What was the amount?');
    if (intent != NlpIntent.sharedExpense && intent != NlpIntent.expense && person == null) missing.add(intent == NlpIntent.gaveMoney || intent == NlpIntent.debtOwed ? 'Who did you pay?' : 'Who paid you?');
    if (intent == NlpIntent.expense && person == null) { /* Personal expense can be recorded without a contact. */ }
    return DraftTransaction(rawText: text, intent: intent, amount: amount, personName: person, description: _description(text, match), workspaceHint: intent == NlpIntent.rentCollection ? 'Rental' : intent == NlpIntent.sharedExpense ? 'Flatmates' : null, missingFields: missing, confidence: intent == NlpIntent.ambiguous ? 0.2 : 0.9);
  }

  Money _parseAmount(String value) {
    var normalized = value.toLowerCase().replaceAll(',', '').replaceAll(RegExp(r'\s+'), '');
    var multiplier = 1;
    for (final item in {'thousand': 1000, 'crore': 10000000, 'lakh': 100000, 'lac': 100000, 'cr': 10000000, 'k': 1000}.entries) {
      if (normalized.endsWith(item.key)) { normalized = normalized.substring(0, normalized.length - item.key.length); multiplier = item.value; break; }
    }
    final amountMatch = RegExp(r'^-?(\d+)(?:\.(\d+))?$').firstMatch(normalized);
    if (amountMatch == null) throw const FormatException('Invalid amount.');
    final negative = normalized.startsWith('-');
    final fraction = amountMatch.group(2) ?? '';
    final whole = int.parse(amountMatch.group(1)!);
    final paisaWhole = whole * multiplier * 100;
    final paisaFraction = fraction.isEmpty ? 0 : (int.parse(fraction) * multiplier * 100 + _pow10(fraction.length) ~/ 2) ~/ _pow10(fraction.length);
    final paisa = (paisaWhole + paisaFraction) * (negative ? -1 : 1);
    return Money.fromPaisa(paisa);
  }

  int _pow10(int n) { var value = 1; for (var i = 0; i < n; i++) { value *= 10; } return value; }

  String? _extractPerson(String source, NlpIntent intent) {
    final patterns = switch(intent) {
      NlpIntent.gaveMoney || NlpIntent.debtOwed => [RegExp(r'\bto\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'), RegExp(r'\bfor\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)')],
      NlpIntent.gotMoney || NlpIntent.rentCollection => [RegExp(r'\bfrom\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'), RegExp(r'\bpaid\s+by\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'), RegExp(r'\b([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\s+paid')],
      _ => [RegExp(r'\b(?:with|from|by)\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)')],
    };
    for (final pattern in patterns) { final match = pattern.firstMatch(source); if (match != null) { final name = match.group(1)!.trim(); if (!{'I','We','My','Me','Rs','PKR'}.contains(name)) return name; } }
    return null;
  }

  String? _extractLoosePerson(String source, NlpIntent intent) {
    if (![NlpIntent.gaveMoney, NlpIntent.gotMoney, NlpIntent.debtOwed, NlpIntent.rentCollection].contains(intent)) return null;
    final stripped = source.replaceAll(_amountPattern, ' ').replaceAll(RegExp(r'\b(gave|give|lent|loaned|received|got|back|paid|pay|me|from|to|for|rent|tenant|udhar|diya|owed|owes|is|was|the|my|Rs\.?|PKR)\b', caseSensitive: false), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final match = RegExp(r'\b([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\b').firstMatch(stripped);
    return match?.group(1);
  }

  String _description(String input, RegExpMatch? amountMatch) {
    var value = input;
    if (amountMatch != null) value = '${value.substring(0, amountMatch.start)} ${value.substring(amountMatch.end)}';
    return value.replaceAll(RegExp(r'\s+'), ' ').trim().replaceAll(RegExp(r'^(i\s+)?(gave|got|received|paid|spent)\s+', caseSensitive: false), '');
  }
}
