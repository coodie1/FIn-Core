import 'package:intl/intl.dart';

/// Immutable PKR amount in paisa. Raw integer arithmetic stays inside this type.
class Money implements Comparable<Money> {
  const Money._(this.paisa);

  static const int maxPaisa = 99999999999;
  static const int minPaisa = -maxPaisa;
  final int paisa;
  int get rupees => paisa ~/ 100;

  factory Money.fromPaisa(int paisa) {
    if (paisa < minPaisa || paisa > maxPaisa) {
      throw RangeError.range(paisa, minPaisa, maxPaisa, 'paisa');
    }
    return Money._(paisa);
  }

  factory Money.fromRupees(int rupees) => Money.fromPaisa(_checked(rupees * 100));

  /// Parses a PKR decimal string (up to 2 decimal places) using exact integer
  /// arithmetic. Returns `null` for malformed input, unsupported precision,
  /// non-positive amounts (unless [allowZero]/[allowNegative] are set), or
  /// values outside `[minPaisa, maxPaisa]`.
  static Money? tryParsePkr(
    String raw, {
    bool allowZero = false,
    bool allowNegative = false,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    // Validate grouping and decimal precision BEFORE stripping separators.
    final match = RegExp(
      r'^(-)?(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?$',
    ).firstMatch(trimmed);
    if (match == null) return null;

    final isNeg = match.group(1) != null;
    if (isNeg && !allowNegative) return null;

    final wholeDigits = match.group(2)!.replaceAll(',', '');
    final wholePart = int.tryParse(wholeDigits);
    if (wholePart == null) return null;

    final fracRaw = match.group(3) ?? '';
    final fracPadded = fracRaw.padRight(2, '0');
    final fracPart = int.tryParse(fracPadded);
    if (fracPart == null) return null;

    if (wholePart > maxPaisa ~/ 100) return null;
    final magnitude = wholePart * 100 + fracPart;
    if (magnitude > maxPaisa) return null;

    final signed = isNeg ? -magnitude : magnitude;
    if (signed == 0 && !allowZero) return null;
    return Money.fromPaisa(signed);
  }

  /// Renders the exact PKR amount for editable text fields without truncating
  /// fractional paisa (e.g. `12345` -> `'123.45'`, `50000` -> `'500'`).
  String toDecimalString() {
    final sign = isNegative ? '-' : '';
    final absVal = paisa.abs();
    final whole = absVal ~/ 100;
    final cents = absVal % 100;
    if (cents == 0) return '$sign$whole';
    return '$sign$whole.${cents.toString().padLeft(2, '0')}';
  }

  static int _checked(int value) {
    if (value < minPaisa || value > maxPaisa) {
      throw RangeError('Money operation exceeds the supported PKR range.');
    }
    return value;
  }

  Money operator +(Money other) => Money.fromPaisa(_checked(paisa + other.paisa));
  Money operator -(Money other) => Money.fromPaisa(_checked(paisa - other.paisa));
  Money operator -() => Money.fromPaisa(_checked(-paisa));
  Money times(int multiplier) => Money.fromPaisa(_checked(paisa * multiplier));
  bool get isNegative => paisa < 0;
  bool get isZero => paisa == 0;
  Money get abs => paisa < 0 ? -this : this;

  /// Split a signed total by non-negative integer weights using Hamilton's method.
  /// Ties are resolved by input order, ensuring deterministic, exact allocations.
  List<Money> allocate(List<int> ratios) {
    if (ratios.isEmpty || ratios.any((r) => r < 0) || ratios.every((r) => r == 0)) {
      throw ArgumentError('Ratios must be non-empty, non-negative, and sum to more than zero.');
    }
    final totalWeight = ratios.fold<int>(0, (sum, r) => sum + r);
    if (totalWeight <= 0 || totalWeight > maxPaisa) throw ArgumentError('Ratio sum is too large.');
    final magnitude = paisa.abs();
    final shares = <int>[];
    final remainders = <int>[];
    var assigned = 0;
    for (final weight in ratios) {
      if (weight != 0 && magnitude > maxPaisa ~/ weight) {
        // Reduce before multiplication while preserving exact quotient/remainder.
        final quotient = magnitude ~/ totalWeight;
        final residue = magnitude % totalWeight;
        final base = quotient * weight + (residue * weight) ~/ totalWeight;
        final remainder = (residue * weight) % totalWeight;
        shares.add(base);
        remainders.add(remainder);
        assigned += base;
        continue;
      }
      final product = magnitude * weight;
      final base = product ~/ totalWeight;
      shares.add(base);
      remainders.add(product % totalWeight);
      assigned += base;
    }
    final order = List<int>.generate(ratios.length, (i) => i)
      ..sort((a, b) => remainders[b].compareTo(remainders[a]));
    final remaining = magnitude - assigned;
    for (var i = 0; i < remaining; i++) {
      shares[order[i]]++;
    }
    return shares.map((s) => Money.fromPaisa(isNegative ? -s : s)).toList(growable: false);
  }

  String get formatted {
    final sign = isNegative ? '-' : '';
    final whole = paisa.abs() ~/ 100;
    final cents = paisa.abs() % 100;
    final number = NumberFormat('#,##0', 'en_US').format(whole);
    return cents == 0 ? 'Rs $sign$number' : 'Rs $sign$number.${cents.toString().padLeft(2, '0')}';
  }

  String get formattedCompact {
    final value = paisa.abs();
    final prefix = isNegative ? '-Rs ' : 'Rs ';
    if (value >= 10000000) return '$prefix${(value / 10000000).toStringAsFixed(1)}cr';
    if (value >= 100000) return '$prefix${(value / 100000).toStringAsFixed(1)}k';
    return formatted;
  }

  Map<String, Object> toJson() => {'amountInPaisa': paisa, 'currencyCode': 'PKR', 'schemaVersion': 1};
  factory Money.fromJson(Map<String, dynamic> json) {
    if (json['schemaVersion'] != 1 || json['currencyCode'] != 'PKR' || json['amountInPaisa'] is! int) {
      throw FormatException('Invalid or unsupported Money JSON.');
    }
    return Money.fromPaisa(json['amountInPaisa'] as int);
  }

  @override
  int compareTo(Money other) => paisa.compareTo(other.paisa);
  bool operator <(Money other) => paisa < other.paisa;
  bool operator >(Money other) => paisa > other.paisa;
  @override
  bool operator ==(Object other) => other is Money && other.paisa == paisa;
  @override
  int get hashCode => paisa.hashCode;
  @override
  String toString() => formatted;
}

