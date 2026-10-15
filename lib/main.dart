import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:provider/provider.dart';
import 'data/repositories/hive_repositories.dart';
import 'data/seed_data.dart';
import 'domain/repositories/repositories.dart';
import 'theme/app_theme.dart';
import 'presentation/udhar_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  final peopleBox = await Hive.openBox<String>('people_v1');
  final transactionsBox = await Hive.openBox<String>('transactions_v1');
  final workspacesBox = await Hive.openBox<String>('workspaces_v1');
  final expensesBox = await Hive.openBox<String>('shared_expenses_v1');
  final settlementBox = await Hive.openBox<String>('settlements_v1');
  final people = HivePersonRepository(peopleBox);
  final transactions = HiveTransactionRepository(transactionsBox);
  final workspaces = HiveWorkspaceRepository(workspacesBox);
  final expenses = HiveSharedExpenseRepository(expensesBox);
  await SeedData.load(people: people, transactions: transactions, workspaces: workspaces, expenses: expenses);
  runApp(MultiProvider(providers: [Provider<IPersonRepository>.value(value: people), Provider<ITransactionRepository>.value(value: transactions), Provider<IWorkspaceRepository>.value(value: workspaces), Provider<ISharedExpenseRepository>.value(value: expenses), Provider<ISettlementRepository>.value(value: HiveSettlementRepository(settlementBox))], child: MaterialApp(debugShowCheckedModeBanner: false, title: 'Udhar Book', theme: AppTheme.light, home: const UdharApp())));
}
