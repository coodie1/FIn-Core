import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'money.dart';

const _uuid = Uuid();
DateTime _readDate(Object? v) => DateTime.parse(v as String);
String _date(DateTime d) => d.toUtc().toIso8601String();

class Person {
  Person({String? id, required this.name, this.phone, this.email, this.notes, DateTime? createdAt, DateTime? updatedAt, this.isDemo = false})
      : id = id ?? _uuid.v4(), createdAt = createdAt ?? DateTime.now().toUtc(), updatedAt = updatedAt ?? DateTime.now().toUtc() {
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name', 'Name is required.');
  }
  final String id, name;
  final String? phone, email, notes;
  final DateTime createdAt, updatedAt;
  final bool isDemo;
  Map<String, Object?> toJson() => {'schemaVersion': 1, 'id': id, 'name': name, 'phone': phone, 'email': email, 'notes': notes, 'createdAt': _date(createdAt), 'updatedAt': _date(updatedAt), 'isDemo': isDemo};
  factory Person.fromJson(Map<String, dynamic> j) { _version(j); return Person(id: j['id'], name: j['name'], phone: j['phone'], email: j['email'], notes: j['notes'], createdAt: _readDate(j['createdAt']), updatedAt: _readDate(j['updatedAt']), isDemo: j['isDemo'] == true); }
}

enum TransactionType { income, expense, debtGiven, debtReceived, repaymentGiven, repaymentReceived, transfer, sharedExpense, rentPayment, invoicePayment, deposit, refund, adjustment }
enum TransactionStatus { draft, confirmed, partiallySettled, settled, cancelled }
enum PaymentMethod { cash, bankTransfer, card, mobileWallet, cheque, other, unknown }
enum PartyRole { payer, recipient, participant }
class TransactionParty {
  const TransactionParty({required this.personId, required this.role, this.amount});
  final String personId; final PartyRole role; final Money? amount;
  Map<String, Object?> toJson() => {'personId': personId, 'role': role.name, 'amount': amount?.toJson()};
  factory TransactionParty.fromJson(Map<String, dynamic> j) => TransactionParty(personId: j['personId'], role: PartyRole.values.byName(j['role']), amount: j['amount'] == null ? null : Money.fromJson(Map<String, dynamic>.from(j['amount'])));
}
class LedgerTransaction {
  LedgerTransaction({String? id, this.workspaceId, required this.type, required this.description, required this.amount, DateTime? date, this.paymentMethod, this.status = TransactionStatus.confirmed, this.category, this.createdBy = 'local-user', DateTime? createdAt, DateTime? updatedAt, this.parties = const [], this.relatedTransactionId, this.notes, this.isDemo = false})
      : id = id ?? _uuid.v4(), date = date ?? DateTime.now().toUtc(), createdAt = createdAt ?? DateTime.now().toUtc(), updatedAt = updatedAt ?? DateTime.now().toUtc() {
    if (description.trim().isEmpty || amount.isZero) throw ArgumentError('Transactions require a description and non-zero amount.');
  }
  final String id; final String? workspaceId; final TransactionType type; final String description; final Money amount; final DateTime date;
  final PaymentMethod? paymentMethod; final TransactionStatus status; final String? category; final String createdBy;
  final DateTime createdAt, updatedAt; final List<TransactionParty> parties; final String? relatedTransactionId, notes; final bool isDemo;
  Map<String, Object?> toJson() => {'schemaVersion': 1, 'id': id, 'workspaceId': workspaceId, 'type': type.name, 'description': description, 'amount': amount.toJson(), 'date': _date(date), 'paymentMethod': paymentMethod?.name, 'status': status.name, 'category': category, 'createdBy': createdBy, 'createdAt': _date(createdAt), 'updatedAt': _date(updatedAt), 'parties': parties.map((p) => p.toJson()).toList(), 'relatedTransactionId': relatedTransactionId, 'notes': notes, 'isDemo': isDemo};
  factory LedgerTransaction.fromJson(Map<String, dynamic> j) { _version(j); return LedgerTransaction(id: j['id'], workspaceId: j['workspaceId'], type: TransactionType.values.byName(j['type']), description: j['description'], amount: Money.fromJson(Map<String, dynamic>.from(j['amount'])), date: _readDate(j['date']), paymentMethod: j['paymentMethod'] == null ? null : PaymentMethod.values.byName(j['paymentMethod']), status: TransactionStatus.values.byName(j['status']), category: j['category'], createdBy: j['createdBy'], createdAt: _readDate(j['createdAt']), updatedAt: _readDate(j['updatedAt']), parties: (j['parties'] as List).map((p) => TransactionParty.fromJson(Map<String, dynamic>.from(p))).toList(), relatedTransactionId: j['relatedTransactionId'], notes: j['notes'], isDemo: j['isDemo'] == true); }
}

enum WorkspaceType { personal, household, rental, freelance, business }
class Workspace {
  Workspace({String? id, required this.name, this.type = WorkspaceType.personal, this.color = '#0F766E', this.description, DateTime? createdAt, this.isDemo = false}) : id = id ?? _uuid.v4(), createdAt = createdAt ?? DateTime.now().toUtc() { if (name.trim().isEmpty) throw ArgumentError('Workspace name is required.'); }
  final String id, name, color; final WorkspaceType type; final String? description; final DateTime createdAt; final bool isDemo;
  /// Single classification point for workspaces that use the interactive
  /// shared-expense bubble dashboard (never inferred from display name).
  bool get isSharedWorkspace => type == WorkspaceType.household;
  Map<String, Object?> toJson() => {'schemaVersion': 1, 'id': id, 'name': name, 'type': type.name, 'color': color, 'description': description, 'createdAt': _date(createdAt), 'isDemo': isDemo};
  factory Workspace.fromJson(Map<String, dynamic> j) { _version(j); return Workspace(id: j['id'], name: j['name'], type: WorkspaceType.values.byName(j['type']), color: j['color'], description: j['description'], createdAt: _readDate(j['createdAt']), isDemo: j['isDemo'] == true); }
}

enum SplitMethod { equal, unequal, percentage, custom }
class ExpenseParticipant {
  const ExpenseParticipant({required this.personId, required this.assignedShare, required this.actualContribution});
  final String personId; final Money assignedShare, actualContribution;
  Money get outstandingAmount => assignedShare - actualContribution;
  Map<String, Object?> toJson() => {'personId': personId, 'assignedShare': assignedShare.toJson(), 'actualContribution': actualContribution.toJson()};
  factory ExpenseParticipant.fromJson(Map<String, dynamic> j) => ExpenseParticipant(personId: j['personId'], assignedShare: Money.fromJson(Map<String, dynamic>.from(j['assignedShare'])), actualContribution: Money.fromJson(Map<String, dynamic>.from(j['actualContribution'])));
}
class SharedExpense {
  SharedExpense({String? id, this.workspaceId, this.transactionId, required this.description, required this.totalAmount, required this.splitMethod, required this.participants, DateTime? date, DateTime? createdAt, this.isDemo = false}) : id = id ?? _uuid.v4(), date = date ?? DateTime.now().toUtc(), createdAt = createdAt ?? DateTime.now().toUtc() { if (participants.isEmpty) throw ArgumentError('A shared expense requires participants.'); }
  final String id; final String? workspaceId, transactionId; final String description; final Money totalAmount; final SplitMethod splitMethod; final List<ExpenseParticipant> participants; final DateTime date, createdAt; final bool isDemo;
  Map<String, Object?> toJson() => {'schemaVersion': 1, 'id': id, 'workspaceId': workspaceId, 'transactionId': transactionId, 'description': description, 'totalAmount': totalAmount.toJson(), 'splitMethod': splitMethod.name, 'participants': participants.map((p) => p.toJson()).toList(), 'date': _date(date), 'createdAt': _date(createdAt), 'isDemo': isDemo};
  factory SharedExpense.fromJson(Map<String, dynamic> j) { _version(j); return SharedExpense(id: j['id'], workspaceId: j['workspaceId'], transactionId: j['transactionId'], description: j['description'], totalAmount: Money.fromJson(Map<String, dynamic>.from(j['totalAmount'])), splitMethod: SplitMethod.values.byName(j['splitMethod']), participants: (j['participants'] as List).map((p) => ExpenseParticipant.fromJson(Map<String, dynamic>.from(p))).toList(), date: _readDate(j['date']), createdAt: _readDate(j['createdAt']), isDemo: j['isDemo'] == true); }
}

class Settlement {
  Settlement({String? id, this.workspaceId, required this.fromPersonId, required this.toPersonId, required this.amount, DateTime? createdAt, this.isDemo = false}) : id = id ?? _uuid.v4(), createdAt = createdAt ?? DateTime.now().toUtc() { if (fromPersonId == toPersonId || amount.isNegative || amount.isZero) throw ArgumentError('Settlement needs two people and a positive amount.'); }
  final String id, fromPersonId, toPersonId; final String? workspaceId; final Money amount; final DateTime createdAt; final bool isDemo;
  Map<String, Object?> toJson() => {'schemaVersion': 1, 'id': id, if (workspaceId != null) 'workspaceId': workspaceId, 'fromPersonId': fromPersonId, 'toPersonId': toPersonId, 'amount': amount.toJson(), 'createdAt': _date(createdAt), 'isDemo': isDemo};
  factory Settlement.fromJson(Map<String, dynamic> j) { _version(j); return Settlement(id: j['id'], workspaceId: j['workspaceId'] as String?, fromPersonId: j['fromPersonId'], toPersonId: j['toPersonId'], amount: Money.fromJson(Map<String, dynamic>.from(j['amount'])), createdAt: _readDate(j['createdAt']), isDemo: j['isDemo'] == true); }
}

void _version(Map<String, dynamic> j) { if (j['schemaVersion'] != 1) throw FormatException('Unsupported schema version ${j['schemaVersion']}.'); }
String encodeEntity(Map<String, Object?> json) => jsonEncode(json);
