import 'package:uuid/uuid.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import 'note_import_models.dart';

class NoteParserEngine {
  static const _uuid = Uuid();

  static final _amountPattern = RegExp(
    r'(?:(?:rs\.?|pkr)\s*)?(-?\d[\d,]*(?:\.\d+)?\s*(?:k|thousand|hazar|lakh|lac)?\??)',
    caseSensitive: false,
  );

  /// Parses multi-line text from Google Keep or Apple Notes into structured imported items.
  List<ImportedNoteItem> parseNotesText(
    String text, {
    List<Person> existingPeople = const [],
  }) {
    final lines = text.split('\n');
    final items = <ImportedNoteItem>[];

    for (var rawLine in lines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;

      // Skip lines that look like generic note titles or headers
      if (_isHeaderLine(trimmed)) continue;

      final parsed = parseSingleLine(trimmed, existingPeople: existingPeople);
      if (parsed != null) {
        items.add(parsed);
      }
    }

    return items;
  }

  bool _isHeaderLine(String line) {
    final lower = line.toLowerCase();
    const headers = [
      'google keep',
      'apple notes',
      'notes',
      'udhar list',
      'khata',
      'debts',
      'hisab',
      'hisab kitab',
      'todo',
      'to do',
      'check list',
      'finance',
    ];
    if (headers.contains(lower)) return true;
    if (RegExp(r'^#+\s+').hasMatch(line)) return true; // Markdown headers
    return false;
  }

  ImportedNoteItem? parseSingleLine(
    String line, {
    List<Person> existingPeople = const [],
  }) {
    // 1. Clean line from bullet points, checklist markers, and numbers
    final cleanLine = line
        .replaceAll(RegExp(r'^\s*\[[\sxX]?\]\s*'), '') // [ ] or [x]
        .replaceAll(RegExp(r'^\s*[•\-\*\+]\s*'), '') // bullets •, -, *
        .replaceAll(RegExp(r'^\s*\d+[\.\)]\s*'), '') // numbering 1. or 1)
        .trim();

    if (cleanLine.isEmpty) return null;

    final lower = cleanLine.toLowerCase();

    // 2. Extract Amount
    Money? amount;
    List<Money> alternativeAmounts = [];
    AmbiguityType ambiguityType = AmbiguityType.none;
    String? ambiguityQuestion;

    final amountMatch = _amountPattern.firstMatch(cleanLine);
    String lineWithoutAmount = cleanLine;

    if (amountMatch != null) {
      final rawAmountStr = amountMatch.group(1)!.trim();
      final isUncertain = rawAmountStr.contains('?');
      final cleanAmountStr = rawAmountStr.replaceAll('?', '').trim();

      lineWithoutAmount =
          cleanLine.replaceRange(amountMatch.start, amountMatch.end, ' ').trim();

      amount = _parseAmountString(cleanAmountStr);

      if (amount != null) {
        final rupees = amount.rupees;

        // Typo check (e.g. 10001, 50001, 20002)
        if (rupees >= 1000 && (rupees % 1000 == 1 || rupees % 1000 == 2)) {
          final roundedDown = (rupees ~/ 1000) * 1000;
          final dividedByTen = roundedDown ~/ 10;
          ambiguityType = AmbiguityType.amountTypo;
          alternativeAmounts = [
            Money.fromRupees(roundedDown),
            Money.fromRupees(dividedByTen),
            Money.fromRupees(rupees),
          ];
          ambiguityQuestion =
              'Is the amount Rs $roundedDown, Rs $dividedByTen, or exact Rs $rupees?';
        } else if (isUncertain) {
          ambiguityType = AmbiguityType.amountUncertain;
          ambiguityQuestion =
              'Amount appears uncertain (${amount.formatted}). Please verify.';
        }
      }
    }

    // 3. Extract Direction (Intent)
    ImportedItemDirection direction = ImportedItemDirection.ambiguous;

    if (RegExp(r'\b(gave|lent|loaned|udhar diya|diya|ko diya|paid to|owes me|borrowed from me)\b')
        .hasMatch(lower)) {
      direction = ImportedItemDirection.gave;
    } else if (RegExp(r'\b(received|got|got back|paid me|returned|repaid|wapas|se mila|from)\b')
        .hasMatch(lower)) {
      direction = ImportedItemDirection.received;
    } else if (RegExp(r'\b(bill|groceries|petrol|fuel|electricity|shopping|dinner|lunch|kharcha)\b')
            .hasMatch(lower) &&
        !RegExp(r'\b(with|to|from)\b').hasMatch(lower)) {
      direction = ImportedItemDirection.expense;
    }

    // 4. Extract Person
    String? extractedPerson;
    String? matchedPersonId;

    // First try to match with existing contacts
    for (final person in existingPeople) {
      final pNameLower = person.name.toLowerCase();
      if (lower.contains(pNameLower)) {
        extractedPerson = person.name;
        matchedPersonId = person.id;
        break;
      }
    }

    // If no existing person found, extract potential name tokens
    extractedPerson ??= _extractCandidateName(lineWithoutAmount);

    // 5. Extract Context / Description
    final String description = _extractDescription(cleanLine, extractedPerson);

    // 6. Evaluate Ambiguities
    if (direction == ImportedItemDirection.ambiguous && amount != null) {
      if (extractedPerson != null && extractedPerson.isNotEmpty) {
        ambiguityType = AmbiguityType.directionAmbiguous;
        ambiguityQuestion =
            'Did you give this to $extractedPerson (they owe you), or receive it (repayment)?';
      } else {
        ambiguityType = AmbiguityType.missingPerson;
        ambiguityQuestion = 'Who was this transaction with?';
      }
    } else if (extractedPerson == null &&
        direction != ImportedItemDirection.expense) {
      ambiguityType = AmbiguityType.missingPerson;
      ambiguityQuestion = 'Who is associated with this record?';
    }

    final confidence = (amount != null &&
            direction != ImportedItemDirection.ambiguous &&
            extractedPerson != null)
        ? 0.95
        : (amount != null ? 0.70 : 0.40);

    return ImportedNoteItem(
      id: _uuid.v4(),
      rawLine: line,
      personName: extractedPerson,
      matchedPersonId: matchedPersonId,
      amount: amount,
      alternativeAmounts: alternativeAmounts,
      direction: direction,
      description: description.isNotEmpty ? description : 'Imported Record',
      category: _inferCategory(lower),
      date: DateTime.now(),
      confidence: confidence,
      ambiguityType: ambiguityType,
      ambiguityQuestion: ambiguityQuestion,
      isSelected: amount != null, // preselect items that have an amount
    );
  }

  Money? _parseAmountString(String text) {
    final lower = text.toLowerCase().replaceAll(',', '').trim();
    double multiplier = 1.0;

    String clean = lower;
    if (clean.endsWith('k')) {
      multiplier = 1000.0;
      clean = clean.substring(0, clean.length - 1).trim();
    } else if (clean.endsWith('thousand') || clean.endsWith('hazar')) {
      multiplier = 1000.0;
      clean = clean.replaceAll(RegExp(r'(thousand|hazar)'), '').trim();
    } else if (clean.endsWith('lakh') || clean.endsWith('lac')) {
      multiplier = 100000.0;
      clean = clean.replaceAll(RegExp(r'(lakh|lac)'), '').trim();
    }

    final value = double.tryParse(clean);
    if (value == null || value <= 0) return null;

    final rupees = (value * multiplier).round();
    return Money.fromRupees(rupees);
  }

  String? _extractCandidateName(String text) {
    // Remove punctuation
    final words = text
        .replaceAll(RegExp(r'[:\-–,\(\)\?]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.trim().isNotEmpty)
        .toList();

    const stopWords = {
      'gave',
      'lent',
      'loaned',
      'received',
      'got',
      'paid',
      'returned',
      'repaid',
      'owes',
      'me',
      'to',
      'from',
      'for',
      'lunch',
      'dinner',
      'petrol',
      'fuel',
      'rent',
      'bill',
      'food',
      'groceries',
      'rs',
      'pkr',
      'cash',
      'online',
      'transfer',
      'on',
      'at',
      'yesterday',
      'today',
      'monday',
      'tuesday',
      'wednesday',
      'thursday',
      'friday',
      'saturday',
      'sunday',
      'diya',
      'mila',
      'wapas',
      'se',
      'ko',
    };

    final candidates = <String>[];
    for (final w in words) {
      if (stopWords.contains(w.toLowerCase())) continue;
      // If word is capitalized or alphabetic
      if (RegExp(r'^[A-Z][a-zA-Z]+$').hasMatch(w)) {
        candidates.add(w);
      } else if (candidates.isEmpty && RegExp(r'^[a-zA-Z]{3,}$').hasMatch(w)) {
        candidates.add(w[0].toUpperCase() + w.substring(1));
      }
    }

    if (candidates.isNotEmpty) {
      return candidates.take(2).join(' ');
    }
    return null;
  }

  String _extractDescription(String rawLine, String? personName) {
    final desc = rawLine
        .replaceAll(RegExp(r'^\s*\[[\sxX]?\]\s*'), '')
        .replaceAll(RegExp(r'^\s*[•\-\*\+]\s*'), '')
        .replaceAll(RegExp(r'^\s*\d+[\.\)]\s*'), '')
        .trim();

    return desc;
  }

  String? _inferCategory(String lower) {
    if (lower.contains('lunch') ||
        lower.contains('dinner') ||
        lower.contains('food') ||
        lower.contains('coffee')) {
      return 'Food & Dining';
    }
    if (lower.contains('rent') || lower.contains('kiraya')) {
      return 'Rent';
    }
    if (lower.contains('fuel') ||
        lower.contains('petrol') ||
        lower.contains('uber') ||
        lower.contains('careem')) {
      return 'Transport';
    }
    if (lower.contains('bill') || lower.contains('electricity')) {
      return 'Utilities';
    }
    if (lower.contains('groceries') || lower.contains('rashan')) {
      return 'Groceries';
    }
    return null;
  }
}
