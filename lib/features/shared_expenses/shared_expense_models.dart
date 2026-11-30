import 'package:uuid/uuid.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';

const _uuid = Uuid();
DateTime _readDate(Object? v) => DateTime.parse(v as String);
DateTime _readCalendarDate(Object? v) {
  final s = (v as String).trim();
  final isoPrefix = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[T ]00:00:00(?:\.0+)?(?:Z|[+-]\d{2}:?\d{2})?)?$',
  ).firstMatch(s);
  if (isoPrefix != null) {
    return DateTime.utc(
      int.parse(isoPrefix.group(1)!),
      int.parse(isoPrefix.group(2)!),
      int.parse(isoPrefix.group(3)!),
    );
  }
  final parsed = DateTime.parse(s);
  // Recover legacy pre-fix local-midnight dates serialized in UTC
  // (e.g. PKT 2026-12-05T00:00+05:00 stored as 2026-12-04T19:00:00.000Z)
  // without altering normal non-midnight timestamps.
  if (parsed.isUtc &&
      (parsed.hour != 0 || parsed.minute != 0 || parsed.second != 0)) {
    final local = parsed.toLocal();
    if (local.hour == 0 &&
        local.minute == 0 &&
        local.second == 0 &&
        local.millisecond == 0 &&
        local.microsecond == 0) {
      return DateTime.utc(local.year, local.month, local.day);
    }
  }
  final utc = parsed.toUtc();
  return DateTime.utc(utc.year, utc.month, utc.day);
}

DateTime _toCalendarDateUtc(DateTime d) => DateTime.utc(d.year, d.month, d.day);
String _date(DateTime d) => d.toUtc().toIso8601String();

void _checkVersion(Map<String, dynamic> j) {
  if (j['schemaVersion'] != 1) {
    throw FormatException('Unsupported schema version ${j['schemaVersion']}.');
  }
}

enum AdvancedSplitType {
  equal,
  unequal,
  percentage,
  shares,
}

enum RecurringCategory {
  rent,
  electricity,
  internet,
  gas,
  groceries,
  cleaning,
  water,
  other,
}

enum RecurringFrequency {
  monthly,
  biweekly,
  weekly,
}

class RecurringBillMember {
  RecurringBillMember({
    required this.personId,
    required this.shareAmount,
    this.isPaid = false,
    this.paidDate,
    this.paymentMethod,
    this.referenceNote,
  });

  final String personId;
  final Money shareAmount;
  final bool isPaid;
  final DateTime? paidDate;
  final PaymentMethod? paymentMethod;
  final String? referenceNote;

  RecurringBillMember copyWith({
    bool? isPaid,
    DateTime? paidDate,
    PaymentMethod? paymentMethod,
    String? referenceNote,
  }) {
    return RecurringBillMember(
      personId: personId,
      shareAmount: shareAmount,
      isPaid: isPaid ?? this.isPaid,
      paidDate: paidDate ?? this.paidDate,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      referenceNote: referenceNote ?? this.referenceNote,
    );
  }

  Map<String, Object?> toJson() => {
        'personId': personId,
        'shareAmount': shareAmount.toJson(),
        'isPaid': isPaid,
        'paidDate': paidDate != null ? _date(paidDate!) : null,
        'paymentMethod': paymentMethod?.name,
        'referenceNote': referenceNote,
      };

  factory RecurringBillMember.fromJson(Map<String, dynamic> j) {
    return RecurringBillMember(
      personId: j['personId'] as String,
      shareAmount: Money.fromJson(Map<String, dynamic>.from(j['shareAmount'] as Map)),
      isPaid: j['isPaid'] == true,
      paidDate: j['paidDate'] != null ? _readDate(j['paidDate']) : null,
      paymentMethod: j['paymentMethod'] != null
          ? PaymentMethod.values.byName(j['paymentMethod'] as String)
          : null,
      referenceNote: j['referenceNote'] as String?,
    );
  }
}

class RecurringBill {
  RecurringBill({
    String? id,
    this.workspaceId,
    required this.title,
    required this.category,
    required this.totalAmount,
    this.frequency = RecurringFrequency.monthly,
    required this.dueDay,
    DateTime? nextDueDate,
    this.notes,
    required this.members,
    DateTime? createdAt,
    this.isDemo = false,
    this.version = 1,
    this.syncedVersion,
  })  : id = id ?? _uuid.v4(),
        nextDueDate = nextDueDate != null
            ? _toCalendarDateUtc(nextDueDate)
            : _computeInitialDueDate(dueDay),
        createdAt = createdAt ?? DateTime.now().toUtc() {
    if (title.trim().isEmpty) {
      throw ArgumentError.value(title, 'title', 'Bill title is required.');
    }
    if (totalAmount.isZero || totalAmount.isNegative) {
      throw ArgumentError.value(totalAmount, 'totalAmount', 'Amount must be positive.');
    }
    if (dueDay < 1 || dueDay > 31) {
      throw ArgumentError.value(dueDay, 'dueDay', 'Due day must be between 1 and 31.');
    }
    if (version < 1) {
      throw ArgumentError.value(version, 'version', 'Version must be >= 1.');
    }
  }

  final String id;
  final String? workspaceId;
  final String title;
  final RecurringCategory category;
  final Money totalAmount;
  final RecurringFrequency frequency;
  final int dueDay;
  final DateTime nextDueDate;
  final String? notes;
  final List<RecurringBillMember> members;
  final DateTime createdAt;
  final bool isDemo;
  final int version;
  final int? syncedVersion;

  static DateTime _computeInitialDueDate(int day) {
    final now = DateTime.now();
    final clampedDay = day.clamp(1, 28);
    var candidate = DateTime.utc(now.year, now.month, clampedDay);
    if (candidate.isBefore(DateTime.utc(now.year, now.month, now.day))) {
      candidate = DateTime.utc(now.year, now.month + 1, clampedDay);
    }
    return candidate;
  }

  int get paidCount => members.where((m) => m.isPaid).length;
  int get totalMembers => members.length;
  bool get isFullyPaid => totalMembers > 0 && paidCount == totalMembers;

  Money get collectedAmount {
    int paisa = 0;
    for (final m in members) {
      if (m.isPaid) paisa += m.shareAmount.paisa;
    }
    return Money.fromPaisa(paisa);
  }

  Money get outstandingAmount => totalAmount - collectedAmount;

  int get daysUntilDue {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(nextDueDate.year, nextDueDate.month, nextDueDate.day);
    return due.difference(today).inDays;
  }

  bool get isOverdue => daysUntilDue < 0 && !isFullyPaid;
  bool get isDueSoon => daysUntilDue >= 0 && daysUntilDue <= 3 && !isFullyPaid;

  RecurringBill copyWith({
    String? title,
    RecurringCategory? category,
    Money? totalAmount,
    RecurringFrequency? frequency,
    int? dueDay,
    DateTime? nextDueDate,
    String? notes,
    List<RecurringBillMember>? members,
    int? version,
    int? syncedVersion,
  }) {
    return RecurringBill(
      id: id,
      workspaceId: workspaceId,
      title: title ?? this.title,
      category: category ?? this.category,
      totalAmount: totalAmount ?? this.totalAmount,
      frequency: frequency ?? this.frequency,
      dueDay: dueDay ?? this.dueDay,
      nextDueDate: nextDueDate ?? this.nextDueDate,
      notes: notes ?? this.notes,
      members: members ?? this.members,
      createdAt: createdAt,
      isDemo: isDemo,
      version: version ?? this.version,
      syncedVersion: syncedVersion ?? this.syncedVersion,
    );
  }

  Map<String, Object?> toJson() => {
        'schemaVersion': 1,
        'id': id,
        'workspaceId': workspaceId,
        'title': title,
        'category': category.name,
        'totalAmount': totalAmount.toJson(),
        'frequency': frequency.name,
        'dueDay': dueDay,
        'nextDueDate': _date(nextDueDate),
        'notes': notes,
        'members': members.map((m) => m.toJson()).toList(),
        'createdAt': _date(createdAt),
        'isDemo': isDemo,
        'version': version,
        if (syncedVersion != null) 'syncedVersion': syncedVersion,
      };

  factory RecurringBill.fromJson(Map<String, dynamic> j) {
    _checkVersion(j);
    return RecurringBill(
      id: j['id'] as String,
      workspaceId: j['workspaceId'] as String?,
      title: j['title'] as String,
      category: RecurringCategory.values.byName(j['category'] as String),
      totalAmount: Money.fromJson(Map<String, dynamic>.from(j['totalAmount'] as Map)),
      frequency: RecurringFrequency.values.byName(j['frequency'] as String),
      dueDay: (j['dueDay'] as num).toInt(),
      nextDueDate: _readCalendarDate(j['nextDueDate']),
      notes: j['notes'] as String?,
      members: (j['members'] as List)
          .map((m) => RecurringBillMember.fromJson(Map<String, dynamic>.from(m as Map)))
          .toList(),
      createdAt: _readDate(j['createdAt']),
      isDemo: j['isDemo'] == true,
      version: (j['version'] as num?)?.toInt() ?? 1,
      syncedVersion: (j['syncedVersion'] as num?)?.toInt(),
    );
  }
}

class GroupMemberBalance {
  GroupMemberBalance({
    required this.personId,
    required this.personName,
    Money? totalPaid,
    Money? totalConsumed,
    Money? expensePaid,
    Money? expenseConsumed,
    Money? settlementsPaid,
    Money? settlementsReceived,
  })  : expensePaid = expensePaid ?? totalPaid ?? Money.fromPaisa(0),
        expenseConsumed =
            expenseConsumed ?? totalConsumed ?? Money.fromPaisa(0),
        settlementsPaid = settlementsPaid ?? Money.fromPaisa(0),
        settlementsReceived = settlementsReceived ?? Money.fromPaisa(0),
        totalPaid = expensePaid ?? totalPaid ?? Money.fromPaisa(0),
        totalConsumed = expenseConsumed ?? totalConsumed ?? Money.fromPaisa(0);

  final String personId;
  final String personName;

  /// Upfront contributions towards group expenses (excludes debt settlements).
  final Money totalPaid;

  /// Assigned consumption share of group expenses (excludes debt settlements).
  final Money totalConsumed;

  /// Upfront contributions towards group expenses.
  final Money expensePaid;

  /// Assigned consumption share of group expenses.
  final Money expenseConsumed;

  /// Total repayments paid to settle debts.
  final Money settlementsPaid;

  /// Total repayments received from settled debts.
  final Money settlementsReceived;

  /// Cumulative net standing in the group:
  /// (Expense contributions + Settlements paid) - (Expense consumption + Settlements received).
  Money get netBalance =>
      (expensePaid + settlementsPaid) - (expenseConsumed + settlementsReceived);

  bool get isCreditor => netBalance.paisa > 0;
  bool get isDebtor => netBalance.paisa < 0;
  bool get isSettled => netBalance.isZero;
}
