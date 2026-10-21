import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:provider/provider.dart';
import 'core/sync/http_sync_transport.dart';
import 'core/sync/sync_engine.dart';
import 'core/sync/sync_queue.dart';
import 'data/repositories/hive_repositories.dart';
import 'data/repositories/hybrid_repositories.dart';
import 'data/seed_data.dart';
import 'domain/repositories/repositories.dart';
import 'features/auth/auth_session_service.dart';
import 'features/nlp/llm_gateway.dart';
import 'presentation/udhar_app.dart';
import 'core/security/encryption_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();

  // Platform-backed AES-256 encryption for local Hive storage
  final encryptionService = HiveEncryptionService();
  final cipher = await encryptionService.getCipher();

  final peopleBox = await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
  final transactionsBox = await Hive.openBox<String>('transactions_v1', encryptionCipher: cipher);
  final workspacesBox = await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher);
  final expensesBox = await Hive.openBox<String>('shared_expenses_v1', encryptionCipher: cipher);
  final settlementBox = await Hive.openBox<String>('settlements_v1', encryptionCipher: cipher);
  final remindersBox = await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher);
  final recurringBillsBox = await Hive.openBox<String>('recurring_bills_v1', encryptionCipher: cipher);
  final budgetsBox = await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher);
  final syncQueueBox = await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);

  final hivePeople = HivePersonRepository(peopleBox);
  final hiveTransactions = HiveTransactionRepository(transactionsBox);
  final hiveWorkspaces = HiveWorkspaceRepository(workspacesBox);
  final hiveExpenses = HiveSharedExpenseRepository(expensesBox);
  final reminders = HiveReminderRepository(remindersBox);
  final recurringBills = HiveRecurringBillRepository(recurringBillsBox);
  final budgets = HiveBudgetRepository(budgetsBox);

  // Cloud Sync & Auth Infrastructure
  final syncQueue = HiveSyncQueue(syncQueueBox);
  final authService = AuthSessionService();
  final syncTransport = HttpSyncTransport(
    baseUrl: 'http://localhost:8080',
    getAuthToken: () => authService.accessToken ?? '',
  );

  final syncEngine = SyncEngine(
    queue: syncQueue,
    transport: syncTransport,
    onApplyPulledEntities: (entityType, entities) async {
      for (final item in entities) {
        final id = item['id']?.toString();
        if (id == null) continue;
        final isDeleted = item['is_deleted'] == true;
        final jsonStr = jsonEncode(item);

        if (entityType.contains('transaction')) {
          if (isDeleted) {
            await transactionsBox.delete(id);
          } else {
            await transactionsBox.put(id, jsonStr);
          }
        } else if (entityType.contains('person')) {
          if (isDeleted) {
            await peopleBox.delete(id);
          } else {
            await peopleBox.put(id, jsonStr);
          }
        } else if (entityType.contains('shared_expense')) {
          if (isDeleted) {
            await expensesBox.delete(id);
          } else {
            await expensesBox.put(id, jsonStr);
          }
        } else if (entityType.contains('workspace')) {
          if (isDeleted) {
            await workspacesBox.delete(id);
          } else {
            await workspacesBox.put(id, jsonStr);
          }
        } else if (entityType.contains('settlement')) {
          if (isDeleted) {
            await settlementBox.delete(id);
          } else {
            await settlementBox.put(id, jsonStr);
          }
        } else if (entityType.contains('reminder')) {
          if (isDeleted) {
            await remindersBox.delete(id);
          } else {
            await remindersBox.put(id, jsonStr);
          }
        } else if (entityType.contains('recurring_bill')) {
          if (isDeleted) {
            await recurringBillsBox.delete(id);
          } else {
            await recurringBillsBox.put(id, jsonStr);
          }
        } else if (entityType.contains('budget')) {
          if (isDeleted) {
            await budgetsBox.delete(id);
          } else {
            await budgetsBox.put(id, jsonStr);
          }
        }
      }
    },
  );

  final people = HybridPersonRepository(
    localRepo: hivePeople,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );
  final transactions = HybridTransactionRepository(
    localRepo: hiveTransactions,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );
  final workspaces = HybridWorkspaceRepository(
    localRepo: hiveWorkspaces,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );
  final expenses = HybridSharedExpenseRepository(
    localRepo: hiveExpenses,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );
  final settlements = HybridSettlementRepository(
    localRepo: HiveSettlementRepository(settlementBox),
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );
  final hybridReminders = HybridReminderRepository(
    localRepo: reminders,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );
  final hybridBills = HybridRecurringBillRepository(
    localRepo: recurringBills,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );
  final hybridBudgets = HybridBudgetRepository(
    localRepo: budgets,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
  );

  await SeedData.load(
    people: people,
    transactions: transactions,
    workspaces: workspaces,
    expenses: expenses,
    reminders: hybridReminders,
    recurringBills: hybridBills,
    budgets: hybridBudgets,
  );

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthSessionService>.value(value: authService),
        Provider<SyncEngine>.value(value: syncEngine),
        Provider<ISyncQueue>.value(value: syncQueue),
        Provider<IPersonRepository>.value(value: people),
        Provider<ITransactionRepository>.value(value: transactions),
        Provider<IWorkspaceRepository>.value(value: workspaces),
        Provider<ISharedExpenseRepository>.value(value: expenses),
        Provider<ISettlementRepository>.value(value: settlements),
        Provider<IReminderRepository>.value(value: hybridReminders),
        Provider<IRecurringBillRepository>.value(value: hybridBills),
        Provider<IBudgetRepository>.value(value: hybridBudgets),
        Provider<ILlmGateway>.value(value: MockLlmGateway()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Udhar Book',
        theme: AppTheme.light,
        home: const UdharApp(),
      ),
    ),
  );
}
