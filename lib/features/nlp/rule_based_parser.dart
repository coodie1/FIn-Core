import '../../core/domain/money.dart';
import 'draft_transaction.dart';
import 'multi_payer_split.dart';

class RuleBasedParser {
  static final _amountPattern = RegExp(
      r'(?:(?:rs\.?|pkr)\s*)?(-?\d[\d,]*(?:\.\d+)?\s*(?:k|thousand|hazar|hazaar|lakh|lac|crore|cr)?)',
      caseSensitive: false);
  DraftTransaction parse(String input) {
    final text = input.trim();
    final lower = text.toLowerCase();

    final multiSplit = _tryParseMultiPayerSplit(text, lower);
    if (multiSplit != null) {
      final missing = <String>[];
      if (multiSplit.participantCount == null) {
        missing.add('How many people shared the ${multiSplit.title.toLowerCase()}?');
      }
      if (multiSplit.remainingUnaccounted.paisa > 0) {
        missing.add(
            'Rs ${multiSplit.remainingUnaccounted.rupees} is remaining on the Rs ${multiSplit.totalAmount.rupees} bill. Who covered it?');
      }
      final date = _extractDate(lower, DateTime.now());
      return DraftTransaction(
        rawText: text,
        intent: NlpIntent.sharedExpense,
        amount: multiSplit.totalAmount,
        description: multiSplit.title,
        workspaceHint: 'Flatmates',
        date: date,
        missingFields: missing,
        confidence: 0.95,
        multiPayerSplit: multiSplit,
      );
    }

    var intent = NlpIntent.ambiguous;
    if (RegExp(r'\b(split|shared|divide|bill split)\b').hasMatch(lower) ||
        lower.contains('bijli ka bill') ||
        lower.contains('split karo')) {
      intent = NlpIntent.sharedExpense;
    } else if (lower.contains('kamre ka kiraya') &&
        lower.contains('received')) {
      intent = NlpIntent.gotMoney;
    } else if (RegExp(r'\b(rent|tenant|monthly rent|kiraya)\b')
            .hasMatch(lower) ||
        lower.contains('kamre ka kiraya')) {
      intent = NlpIntent.rentCollection;
    } else if (RegExp(
                r'\b(received|got back|paid me|returned|repaid|wapas mila)\b')
            .hasMatch(lower) ||
        RegExp(r'\bse\s+\d').hasMatch(lower)) {
      intent = NlpIntent.gotMoney;
    } else if (RegExp(r'\b(gave|lent|loaned|udhar diya|paid to)\b')
            .hasMatch(lower) ||
        RegExp(r'\bpaid\b.*\bto\b').hasMatch(lower) ||
        RegExp(r'\bko\s+\d').hasMatch(lower)) {
      intent = NlpIntent.gaveMoney;
    } else if (RegExp(r'\b(owes me|borrowed from me)\b').hasMatch(lower)) {
      intent = NlpIntent.debtOwed;
    } else if (RegExp(r'\b(paid|spent|bought|expense)\b').hasMatch(lower)) {
      intent = NlpIntent.expense;
    }

    Money? amount;
    final match = _amountPattern.firstMatch(text);
    if (match != null) {
      try {
        amount = _parseAmount(match.group(1)!);
      } on FormatException {
        amount = null;
      } on RangeError {
        amount = null;
      }
    }
    var cleaned = text;
    if (match != null) {
      cleaned =
          '${text.substring(0, match.start)} ${text.substring(match.end)}';
    }
    final person = intent == NlpIntent.gotMoney &&
            lower.contains('kamre ka kiraya') &&
            !RegExp(r'\bfrom\s+[A-Z]').hasMatch(cleaned)
        ? null
        : _extractPerson(cleaned, intent) ?? _extractLoosePerson(text, intent);
    final date = _extractDate(lower, DateTime.now());
    final missing = <String>[];
    if (intent == NlpIntent.ambiguous) {
      missing.add('What would you like to record?');
    }
    if (amount == null) missing.add('What was the amount?');
    if (intent == NlpIntent.gotMoney &&
        lower.contains('kamre ka kiraya') &&
        person == null) {
      missing.add('Who paid you?');
    }
    if (intent != NlpIntent.sharedExpense &&
        intent != NlpIntent.expense &&
        person == null) {
      missing.add(intent == NlpIntent.gaveMoney || intent == NlpIntent.debtOwed
          ? 'Who did you pay?'
          : 'Who paid you?');
    }
    if (missing.length > 1) {
      final uniqueMissing = missing.toSet().toList();
      missing
        ..clear()
        ..addAll(uniqueMissing);
    }
    if (intent == NlpIntent.expense && person == null) {
      /* Personal expense can be recorded without a contact. */
    }
    if (intent == NlpIntent.expense &&
        RegExp(r'\bpaid\b').hasMatch(lower) &&
        !RegExp(r'\b(for|on)\b').hasMatch(lower)) {
      missing.add('Who did you pay?');
    }
    if (intent == NlpIntent.expense &&
        RegExp(r'\b(for|on)\b').hasMatch(lower)) {
      missing.remove('Who did you pay?');
      missing.remove('Who paid you?');
    }
    return DraftTransaction(
        rawText: text,
        intent: intent,
        amount: amount,
        personName: person,
        description: _description(text, match),
        workspaceHint: intent == NlpIntent.rentCollection
            ? 'Rental'
            : intent == NlpIntent.sharedExpense
                ? 'Flatmates'
                : null,
        date: date,
        missingFields: missing,
        confidence: intent == NlpIntent.ambiguous ? 0.2 : 0.9);
  }

  DateTime? _extractDate(String lower, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    if (RegExp(r'\btoday\b').hasMatch(lower)) return today;
    if (RegExp(r'\byesterday\b').hasMatch(lower)) {
      return today.subtract(const Duration(days: 1));
    }
    final daysAgoMatch = RegExp(r'\b(\d+)\s+days?\s+ago\b').firstMatch(lower);
    if (daysAgoMatch != null) {
      final days = int.parse(daysAgoMatch.group(1)!);
      if (days <= 36500) return today.subtract(Duration(days: days));
      return null;
    }
    final weekdayMatch = RegExp(
            r'\blast\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b')
        .firstMatch(lower);
    if (weekdayMatch != null) {
      const weekdays = {
        'monday': DateTime.monday,
        'tuesday': DateTime.tuesday,
        'wednesday': DateTime.wednesday,
        'thursday': DateTime.thursday,
        'friday': DateTime.friday,
        'saturday': DateTime.saturday,
        'sunday': DateTime.sunday
      };
      final target = weekdays[weekdayMatch.group(1)]!;
      var daysBack = (today.weekday - target + 7) % 7;
      if (daysBack == 0) daysBack = 7;
      return today.subtract(Duration(days: daysBack));
    }
    if (RegExp(r'\bparson\b').hasMatch(lower)) {
      return today.subtract(const Duration(days: 2));
    }
    if (RegExp(r'\blast week\b').hasMatch(lower)) {
      return today.subtract(const Duration(days: 7));
    }
    final match = RegExp(
            r'\b(\d{1,2})\s+(jan|january|feb|february|mar|march|apr|april|may|jun|june|jul|july|aug|august|sep|sept|september|oct|october|nov|november|dec|december)\b')
        .firstMatch(lower);
    if (match == null) return null;
    const months = {
      'jan': 1,
      'january': 1,
      'feb': 2,
      'february': 2,
      'mar': 3,
      'march': 3,
      'apr': 4,
      'april': 4,
      'may': 5,
      'jun': 6,
      'june': 6,
      'jul': 7,
      'july': 7,
      'aug': 8,
      'august': 8,
      'sep': 9,
      'sept': 9,
      'september': 9,
      'oct': 10,
      'october': 10,
      'nov': 11,
      'november': 11,
      'dec': 12,
      'december': 12
    };
    final day = int.parse(match.group(1)!);
    final month = months[match.group(2)]!;
    var year = now.year;
    final candidate = DateTime(year, month, day);
    if (candidate.isAfter(today)) year--;
    if (day < 1 || day > DateTime(year, month + 1, 0).day) return null;
    return DateTime(year, month, day);
  }

  Money _parseAmount(String value) {
    var normalized =
        value.toLowerCase().replaceAll(',', '').replaceAll(RegExp(r'\s+'), '');
    var multiplier = 1;
    for (final item in {
      'thousand': 1000,
      'hazaar': 1000,
      'hazar': 1000,
      'crore': 10000000,
      'lakh': 100000,
      'lac': 100000,
      'cr': 10000000,
      'k': 1000
    }.entries) {
      if (normalized.endsWith(item.key)) {
        normalized =
            normalized.substring(0, normalized.length - item.key.length);
        multiplier = item.value;
        break;
      }
    }
    final amountMatch = RegExp(r'^-?(\d+)(?:\.(\d+))?$').firstMatch(normalized);
    if (amountMatch == null) throw const FormatException('Invalid amount.');
    final negative = normalized.startsWith('-');
    final fraction = amountMatch.group(2) ?? '';
    final whole = int.parse(amountMatch.group(1)!);
    final paisaWhole = whole * multiplier * 100;
    final paisaFraction = fraction.isEmpty
        ? 0
        : (int.parse(fraction) * multiplier * 100 +
                _pow10(fraction.length) ~/ 2) ~/
            _pow10(fraction.length);
    final paisa = (paisaWhole + paisaFraction) * (negative ? -1 : 1);
    return Money.fromPaisa(paisa);
  }

  int _pow10(int n) {
    var value = 1;
    for (var i = 0; i < n; i++) {
      value *= 10;
    }
    return value;
  }

  String? _extractPerson(String source, NlpIntent intent) {
    final patterns = switch (intent) {
      NlpIntent.gaveMoney || NlpIntent.debtOwed => [
          RegExp(r'\bto\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'),
          RegExp(r'\bfor\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)')
        ],
      NlpIntent.gotMoney => [
          RegExp(r'\bfrom\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'),
          RegExp(r'\bpaid\s+by\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'),
          RegExp(r'\b([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\s+paid')
        ],
      NlpIntent.rentCollection => [
          RegExp(r'\bfrom\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'),
          RegExp(r'\bpaid\s+by\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)'),
          RegExp(r'\b([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\s+paid')
        ],
      _ => [RegExp(r'\b(?:with|from|by)\s+([A-Z][\w-]*(?:\s+[A-Z][\w-]*)?)')],
    };
    for (final pattern in patterns) {
      final match = pattern.firstMatch(source);
      if (match != null) {
        final name = match.group(1)!.trim();
        if (!{'I', 'We', 'My', 'Me', 'Rs', 'PKR'}.contains(name)) return name;
      }
    }
    return null;
  }

  String? _extractLoosePerson(String source, NlpIntent intent) {
    if (![
      NlpIntent.gaveMoney,
      NlpIntent.gotMoney,
      NlpIntent.debtOwed,
      NlpIntent.rentCollection
    ].contains(intent)) {
      return null;
    }
    final stripped = source
        .replaceAll(_amountPattern, ' ')
        .replaceAll(
            RegExp(r'\b(k|thousand|hazar|hazaar|lakh|lac|crore|cr|karo)\b',
                caseSensitive: false),
            ' ')
        .replaceAll(
            RegExp(
                r'\b(gave|give|lent|loaned|received|got|back|paid|pay|me|from|to|for|rent|tenant|udhar|diya|dene|wapas|mila|ko|se|kamre|ka|kiraya|bijli|bill|split|owed|owes|is|was|the|my|Rs\.?|PKR)\b',
                caseSensitive: false),
            ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final match =
        RegExp(r'\b([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)\b').firstMatch(stripped);
    return match?.group(1);
  }

  String _description(String input, RegExpMatch? amountMatch) {
    var value = input;
    if (amountMatch != null) {
      value =
          '${value.substring(0, amountMatch.start)} ${value.substring(amountMatch.end)}';
    }
    return value.replaceAll(RegExp(r'\s+'), ' ').trim().replaceAll(
        RegExp(r'^(i\s+)?(gave|got|received|paid|spent)\s+',
            caseSensitive: false),
        '');
  }

  MultiPayerSplit? _tryParseMultiPayerSplit(String text, String lower) {
    // Check if sentence indicates a multi-party contribution or shared bill query
    final hasSelfPaid = RegExp(r'\b(?:i|main)\s+(?:gave|paid|diye|contributed)\b').hasMatch(lower);
    final hasOtherPaid = RegExp(r'\b[a-zA-Z]+\s+(?:gave|paid|diye|contributed)\b').hasMatch(lower);
    final hasSplitQuery = RegExp(r'\b(?:dinner|lunch|bill|food|dawat|kharcha)\b').hasMatch(lower) &&
        (hasSelfPaid || hasOtherPaid);

    if (!hasSplitQuery && !(hasSelfPaid && hasOtherPaid)) {
      return null;
    }

    // 1. Extract total amount
    Money? totalAmount;
    String title = 'Dinner';

    final totalMatch = RegExp(
      r'\b(dinner|lunch|food|meal|bill|dawat|kharcha|total)\s+(?:for|of|amounting to|was|ka|pe|is)?\s*(?:rs\.?|pkr)?\s*(-?\d[\d,]*(?:\.\d+)?\s*(?:k|thousand|hazar|hazaar|lakh|lac|crore|cr)?)\s*(?:rs\.?|pkr)?\b',
      caseSensitive: false,
    ).firstMatch(text);

    if (totalMatch != null) {
      final rawWord = totalMatch.group(1)!;
      title = rawWord[0].toUpperCase() + rawWord.substring(1).toLowerCase();
      try {
        totalAmount = _parseAmount(totalMatch.group(2)!);
      } catch (_) {}
    }

    // Fallback search for total
    if (totalAmount == null) {
      final reverseTotalMatch = RegExp(
        r'(?:rs\.?|pkr)?\s*(-?\d[\d,]*(?:\.\d+)?\s*(?:k|thousand|hazar|hazaar|lakh|lac|crore|cr)?)\s*(?:rs\.?|pkr)?\s+(?:for\s+)?(dinner|lunch|food|meal|bill|dawat|kharcha|total)\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (reverseTotalMatch != null) {
        final rawWord = reverseTotalMatch.group(2)!;
        title = rawWord[0].toUpperCase() + rawWord.substring(1).toLowerCase();
        try {
          totalAmount = _parseAmount(reverseTotalMatch.group(1)!);
        } catch (_) {}
      }
    }

    if (totalAmount == null) {
      return null;
    }

    // 2. Extract contributions
    final contributions = <String, Money>{};

    // Extract self contribution
    final selfMatch = RegExp(
      r'\b(?:i|main)\s+(?:gave|paid|contributed|ne\s+diye?|diye?)\s*(?:rs\.?|pkr)?\s*(-?\d[\d,]*(?:\.\d+)?\s*(?:k|thousand|hazar|hazaar|lakh|lac|crore|cr)?)\s*(?:rs\.?|pkr)?\b',
      caseSensitive: false,
    ).firstMatch(text);

    if (selfMatch != null) {
      try {
        final amt = _parseAmount(selfMatch.group(1)!);
        contributions['You'] = amt;
      } catch (_) {}
    }

    // Extract other people's contributions
    final payerMatches = RegExp(
      r'\b([A-Za-z]+)\s+(?:gave|paid|contributed|ne\s+diye?|diye?)\s*(?:rs\.?|pkr)?\s*(-?\d[\d,]*(?:\.\d+)?\s*(?:k|thousand|hazar|hazaar|lakh|lac|crore|cr)?)\s*(?:rs\.?|pkr)?\b',
      caseSensitive: false,
    ).allMatches(text);

    final stopNames = {'i', 'we', 'main', 'who', 'everyone', 'each', 'he', 'she', 'they', 'rs', 'pkr', 'for', 'and'};
    for (final pm in payerMatches) {
      final nameRaw = pm.group(1)!.trim();
      if (stopNames.contains(nameRaw.toLowerCase())) continue;
      final name = nameRaw[0].toUpperCase() + nameRaw.substring(1).toLowerCase();
      try {
        final amt = _parseAmount(pm.group(2)!);
        contributions[name] = amt;
      } catch (_) {}
    }

    // If no contributions were extracted, this is not a multi-payer split
    if (contributions.isEmpty) return null;

    // 3. Extract participant count if specified
    int? participantCount;
    final countMatch = RegExp(
      r'\b(?:among|between|in|divided by|for)\s+(\d+)\s*(?:people|persons|friends|log|dost)\b',
      caseSensitive: false,
    ).firstMatch(text) ?? RegExp(
      r'\b(\d+)\s+(?:people|persons|friends|log|dost)\b',
      caseSensitive: false,
    ).firstMatch(text);

    if (countMatch != null) {
      participantCount = int.tryParse(countMatch.group(1)!);
    }

    return MultiPayerSplit(
      totalAmount: totalAmount,
      contributions: contributions,
      participantCount: participantCount,
      participantNames: contributions.keys.toList(),
      title: title,
    );
  }
}
