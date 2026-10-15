// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:convert';

import '../../core/domain/entities.dart';
import '../../domain/repositories/repositories.dart';
import 'backup_io.dart';

class MigrationImportResult {
  const MigrationImportResult(
      {required this.workspaces,
      required this.people,
      required this.transactions,
      required this.sharedExpenses,
      required this.settlements});
  final int workspaces, people, transactions, sharedExpenses, settlements;
  int get total =>
      workspaces + people + transactions + sharedExpenses + settlements;
}

class DataMigrationService {
  DataMigrationService(
      {required this.workspaces,
      required this.people,
      required this.transactions,
      required this.sharedExpenses,
      required this.settlements});
  final IWorkspaceRepository workspaces;
  final IPersonRepository people;
  final ITransactionRepository transactions;
  final ISharedExpenseRepository sharedExpenses;
  final ISettlementRepository settlements;

  Future<Map<String, Object?>> createBackupPayload() async => {
        'schemaVersion': 1,
        'application': 'udharbook',
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'workspaces':
            (await workspaces.getAll()).map((e) => e.toJson()).toList(),
        'people': (await people.getAll()).map((e) => e.toJson()).toList(),
        'transactions':
            (await transactions.getAll()).map((e) => e.toJson()).toList(),
        'sharedExpenses':
            (await sharedExpenses.getAll()).map((e) => e.toJson()).toList(),
        'settlements':
            (await settlements.getAll()).map((e) => e.toJson()).toList(),
      };

  Future<String> exportJson() async =>
      const JsonEncoder.withIndent('  ').convert(await createBackupPayload());

  Future<String> downloadBackup() async {
    final json = await exportJson();
    final timestamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final filename = 'udharbook_backup_$timestamp.json';
    await downloadBackupFile(filename, json);
    return filename;
  }

  Future<MigrationImportResult> importJson(String json,
      {bool merge = true}) async {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic> || decoded['schemaVersion'] != 1) {
      throw const FormatException(
          'Unsupported or invalid Udhar Book backup schema.');
    }
    final parsed = _parsePayload(decoded);
    // Parse every record before touching persistent storage so invalid backups are atomic.
    if (!merge) await _clearAll();
    for (final record in parsed.workspaces) {
      await workspaces.save(record);
    }
    for (final record in parsed.people) {
      await people.save(record);
    }
    for (final record in parsed.transactions) {
      await transactions.save(record);
    }
    for (final record in parsed.sharedExpenses) {
      await sharedExpenses.save(record);
    }
    for (final record in parsed.settlements) {
      await settlements.save(record);
    }
    return MigrationImportResult(
        workspaces: parsed.workspaces.length,
        people: parsed.people.length,
        transactions: parsed.transactions.length,
        sharedExpenses: parsed.sharedExpenses.length,
        settlements: parsed.settlements.length);
  }

  Future<String?> pickBackupJson() async {
    return pickBackupFile();
  }

  Future<MigrationImportResult?> importBackupFile({bool merge = true}) async {
    final json = await pickBackupJson();
    if (json == null) return null;
    return importJson(json, merge: merge);
  }

  _ParsedBackup _parsePayload(Map<String, dynamic> json) {
    List<T> parseList<T>(
        String key, T Function(Map<String, dynamic>) fromJson) {
      final raw = json[key];
      if (raw is! List) {
        throw FormatException('Backup field "$key" must be a list.');
      }
      return raw.map((item) {
        if (item is! Map) throw FormatException('Invalid record in "$key".');
        return fromJson(Map<String, dynamic>.from(item));
      }).toList();
    }

    final ws = parseList('workspaces', Workspace.fromJson);
    final ps = parseList('people', Person.fromJson);
    final tx = parseList('transactions', LedgerTransaction.fromJson);
    final ex = parseList('sharedExpenses', SharedExpense.fromJson);
    final st = parseList('settlements', Settlement.fromJson);
    final personIds = ps.map((e) => e.id).toSet();
    final workspaceIds = ws.map((e) => e.id).toSet();
    for (final transaction in tx) {
      if (transaction.workspaceId != null &&
          !workspaceIds.contains(transaction.workspaceId)) {
        throw FormatException(
            'Transaction ${transaction.id} refers to a missing workspace.');
      }
      if (transaction.parties
          .any((party) => !personIds.contains(party.personId))) {
        throw FormatException(
            'Transaction ${transaction.id} refers to a missing person.');
      }
    }
    for (final expense in ex) {
      if (expense.workspaceId != null &&
          !workspaceIds.contains(expense.workspaceId)) {
        throw FormatException(
            'Shared expense ${expense.id} refers to a missing workspace.');
      }
      if (expense.participants.any((p) => !personIds.contains(p.personId))) {
        throw FormatException(
            'Shared expense ${expense.id} refers to a missing person.');
      }
    }
    for (final settlement in st) {
      if ((!personIds.contains(settlement.fromPersonId) &&
              settlement.fromPersonId != 'local-user') ||
          (!personIds.contains(settlement.toPersonId) &&
              settlement.toPersonId != 'local-user')) {
        throw FormatException(
            'Settlement ${settlement.id} refers to a missing person.');
      }
    }
    return _ParsedBackup(ws, ps, tx, ex, st);
  }

  Future<void> _clearAll() async {
    for (final e in await transactions.getAll()) {
      await transactions.delete(e.id);
    }
    for (final e in await people.getAll()) {
      await people.delete(e.id);
    }
    for (final e in await workspaces.getAll()) {
      await workspaces.delete(e.id);
    }
    for (final e in await sharedExpenses.getAll()) {
      await sharedExpenses.delete(e.id);
    }
    for (final e in await settlements.getAll()) {
      await settlements.delete(e.id);
    }
  }
}

class _ParsedBackup {
  const _ParsedBackup(this.workspaces, this.people, this.transactions,
      this.sharedExpenses, this.settlements);
  final List<Workspace> workspaces;
  final List<Person> people;
  final List<LedgerTransaction> transactions;
  final List<SharedExpense> sharedExpenses;
  final List<Settlement> settlements;
}
