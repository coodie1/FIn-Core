// ignore_for_file: annotate_overrides

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/shared_expenses/settle_debt_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/features/shared_expenses/shared_finance_dashboard_view.dart';

class MockTxRepo implements ITransactionRepository {
  final List<LedgerTransaction> rows = [];
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async => rows
      .where((t) => workspaceId == null || t.workspaceId == workspaceId)
      .toList();
  @override
  Future<LedgerTransaction?> getById(String id) async =>
      rows.where((t) => t.id == id).firstOrNull;
  @override
  Future<void> save(LedgerTransaction value) async => rows.add(value);
  @override
  Future<void> delete(String id) async => rows.removeWhere((t) => t.id == id);
}

class MockSettlementRepo implements ISettlementRepository {
  final List<Settlement> rows = [];
  @override
  Future<List<Settlement>> getAll() async => rows;
  @override
  Future<void> save(Settlement value) async => rows.add(value);
  @override
  Future<void> delete(String id) async => rows.removeWhere((s) => s.id == id);
}

void main() {
  group('FIN-03-02: Workspace Debt Simplification Isolation in SharedFinanceDashboardView', () {
    final personA = Person(id: 'person-a', name: 'Alice');
    final personB = Person(id: 'person-b', name: 'Bob');
    final ws = Workspace(id: 'ws-1', name: 'Flatmates', type: WorkspaceType.household);

    final expense = SharedExpense(
      workspaceId: 'ws-1',
      description: 'Groceries',
      totalAmount: Money.fromRupees(1000),
      splitMethod: SplitMethod.equal,
      participants: [
        ExpenseParticipant(
          personId: 'person-a',
          assignedShare: Money.fromRupees(500),
          actualContribution: Money.fromRupees(1000),
        ),
        ExpenseParticipant(
          personId: 'person-b',
          assignedShare: Money.fromRupees(500),
          actualContribution: Money.fromRupees(0),
        ),
      ],
    );

    testWidgets('disables debt simplification when All workspaces is active', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      await tester.binding.setSurfaceSize(const Size(1600, 1200));
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1600,
              height: 1200,
              child: SharedFinanceDashboardView(
                transactions: const [],
                people: [personA, personB],
                workspaces: [ws],
                sharedExpenses: [expense],
                recurringBills: const [],
                settlements: const [],
                activeWorkspaceName: 'All workspaces',
                wide: true,
                onDataChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Matrix header shows workspace-scoped message
      expect(find.text('Debt simplification is workspace-scoped'), findsOneWidget);
      expect(
        find.textContaining('Debt simplification is disabled when viewing all workspaces to prevent cross-workspace transfer pairing'),
        findsOneWidget,
      );

      // No Settle button should be generated or displayed
      expect(find.text('Settle Up'), findsNothing);
      expect(find.text('Simplified'), findsNothing);
    });

    testWidgets('enables debt simplification when a specific workspace is active', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      await tester.binding.setSurfaceSize(const Size(1600, 1200));
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1600,
              height: 1200,
              child: SharedFinanceDashboardView(
                transactions: const [],
                people: [personA, personB],
                workspaces: [ws],
                sharedExpenses: [expense],
                recurringBills: const [],
                settlements: const [],
                activeWorkspaceName: 'Flatmates',
                wide: true,
                onDataChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Matrix is enabled for Flatmates
      expect(find.text('1 direct payment clears all group debts'), findsOneWidget);
      expect(find.text('Simplified'), findsOneWidget);
      expect(find.text('Settle Up'), findsOneWidget);
    });

    testWidgets(
        'MED-02: All workspaces aggregates per-workspace unsettled debt without cross-workspace netting or transfers',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      await tester.binding.setSurfaceSize(const Size(1600, 1200));
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
      });

      final ws2 = Workspace(id: 'ws-2', name: 'Office', type: WorkspaceType.business);
      // In ws-1 (Flatmates), Alice paid 1000 -> Bob owes Alice 500
      // In ws-2 (Office), Bob paid 1000 -> Alice owes Bob 500
      // Cross-workspace global netting would cancel to 0, whereas true per-workspace unsettled debt is 1000!
      final officeExpense = SharedExpense(
        workspaceId: 'ws-2',
        description: 'Office Supplies',
        totalAmount: Money.fromRupees(1000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'person-a',
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(0),
          ),
          ExpenseParticipant(
            personId: 'person-b',
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(1000),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1600,
              height: 1200,
              child: SharedFinanceDashboardView(
                transactions: const [],
                people: [personA, personB],
                workspaces: [ws, ws2],
                sharedExpenses: [expense, officeExpense],
                recurringBills: const [],
                settlements: const [],
                activeWorkspaceName: 'All workspaces',
                wide: true,
                onDataChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // KPI displays actual unsettled debt (Rs 1,000) and accurate subtitle, never Rs 0 / "All debts are balanced!"
      expect(find.text('Rs 1,000'), findsOneWidget);
      expect(find.text('Pending settlements across workspaces'), findsOneWidget);
      expect(find.text('All debts are balanced!'), findsNothing);

      // Debt simplification remains disabled in All workspaces
      expect(find.text('Debt simplification is workspace-scoped'), findsOneWidget);
      expect(find.text('Settle Up'), findsNothing);
    });

    testWidgets(
        'MED-02: All workspaces reports Rs 0 and All debts are balanced! when workspaces are genuinely settled',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      await tester.binding.setSurfaceSize(const Size(1600, 1200));
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
      });

      final settlement = Settlement(
        fromPersonId: 'person-b',
        toPersonId: 'person-a',
        amount: Money.fromRupees(500),
      );
      final settlementTx = LedgerTransaction(
        workspaceId: 'ws-1',
        type: TransactionType.repaymentReceived,
        description: 'Flatmates settled',
        amount: Money.fromRupees(500),
        relatedTransactionId: settlement.id,
        parties: [
          TransactionParty(
              personId: 'person-b',
              role: PartyRole.payer,
              amount: Money.fromRupees(500)),
          TransactionParty(
              personId: 'person-a',
              role: PartyRole.recipient,
              amount: Money.fromRupees(500)),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1600,
              height: 1200,
              child: SharedFinanceDashboardView(
                transactions: [settlementTx],
                people: [personA, personB],
                workspaces: [ws],
                sharedExpenses: [expense],
                recurringBills: const [],
                settlements: [settlement],
                activeWorkspaceName: 'All workspaces',
                wide: true,
                onDataChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Rs 0'), findsOneWidget);
      expect(find.text('All debts are balanced!'), findsOneWidget);
      expect(find.text('Settle Up'), findsNothing);
    });

    testWidgets(
        'LOW-01: disables simplification and settlements when workspace cannot resolve or has empty ID',
        (tester) async {
      tester.view.physicalSize = const Size(1800, 1200);
      tester.view.devicePixelRatio = 1.0;
      await tester.binding.setSurfaceSize(const Size(1800, 1200));
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
      });

      // 1. Selected workspace name does not resolve to any Workspace in list
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1800,
              height: 1200,
              child: SharedFinanceDashboardView(
                transactions: const [],
                people: [personA, personB],
                workspaces: [ws],
                sharedExpenses: [expense],
                recurringBills: const [],
                settlements: const [],
                activeWorkspaceName: 'Deleted Workspace',
                wide: true,
                onDataChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Workspace selection required'), findsOneWidget);
      expect(find.text('Select a valid workspace'), findsOneWidget);
      expect(find.text('Settle Up'), findsNothing);

      // 2. Selected workspace resolves to an invalid empty/whitespace ID
      final emptyIdWs = Workspace(id: '   ', name: 'BrokenWs', type: WorkspaceType.household);
      final brokenExpense = SharedExpense(
        workspaceId: '   ',
        description: 'Broken expense',
        totalAmount: Money.fromRupees(500),
        splitMethod: SplitMethod.equal,
        participants: expense.participants,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1800,
              height: 1200,
              child: SharedFinanceDashboardView(
                transactions: const [],
                people: [personA, personB],
                workspaces: [emptyIdWs],
                sharedExpenses: [brokenExpense],
                recurringBills: const [],
                settlements: const [],
                activeWorkspaceName: 'BrokenWs',
                wide: true,
                onDataChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Workspace selection required'), findsOneWidget);
      expect(find.text('Settle Up'), findsNothing);
    });

    test('LOW-01: scopeSettlementsToWorkspace rejects unresolved/empty non-All workspaces', () {
      final settlement = Settlement(
        fromPersonId: 'person-b',
        toPersonId: 'person-a',
        amount: Money.fromRupees(500),
      );
      final tx = LedgerTransaction(
        workspaceId: 'ws-1',
        type: TransactionType.repaymentReceived,
        description: 'Settlement',
        amount: Money.fromRupees(500),
        relatedTransactionId: settlement.id,
        parties: [
          TransactionParty(personId: 'person-b', role: PartyRole.payer),
          TransactionParty(personId: 'person-a', role: PartyRole.recipient),
        ],
      );

      expect(
        SharedFinanceDashboardView.scopeSettlementsToWorkspace(
          activeWorkspaceName: 'Deleted Workspace',
          activeWorkspaceId: null,
          transactions: [tx],
          settlements: [settlement],
        ),
        isEmpty,
      );

      expect(
        SharedFinanceDashboardView.scopeSettlementsToWorkspace(
          activeWorkspaceName: 'EmptyWs',
          activeWorkspaceId: '  ',
          transactions: [tx],
          settlements: [settlement],
        ),
        isEmpty,
      );
    });
  });

  group('FIN-03-01 & LOW-01: SettleDebtDialog & Guarded Settlement Persistence', () {
    test('LOW-01: recordGroupSettlement rejects null and empty workspace IDs without mutating repos', () async {
      final txRepo = MockTxRepo();
      final setRepo = MockSettlementRepo();

      final transfer = SimplifiedDebtTransfer(
        fromPersonId: 'bob',
        fromPersonName: 'Bob',
        toPersonId: 'alice',
        toPersonName: 'Alice',
        amount: Money.fromPaisa(3333),
      );

      for (final invalidWs in [null, '', '   ']) {
        await expectLater(
          () => SettleDebtDialogHelper.recordGroupSettlement(
            transactionRepository: txRepo,
            settlementRepository: setRepo,
            transfer: transfer,
            amount: Money.fromPaisa(3333),
            workspaceId: invalidWs,
            paymentMethod: PaymentMethod.bankTransfer,
          ),
          throwsArgumentError,
        );
      }

      expect(setRepo.rows, isEmpty);
      expect(txRepo.rows, isEmpty);
    });

    testWidgets('LOW-01: showSettleDebtDialog refuses to open or record when workspaceId is null or empty', (tester) async {
      final txRepo = MockTxRepo();
      final setRepo = MockSettlementRepo();

      final transfer = SimplifiedDebtTransfer(
        fromPersonId: 'bob',
        fromPersonName: 'Bob',
        toPersonId: 'alice',
        toPersonName: 'Alice',
        amount: Money.fromPaisa(3333),
      );

      String? currentWsId;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: txRepo),
            Provider<ISettlementRepository>.value(value: setRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showSettleDebtDialog(
                    ctx,
                    transfer: transfer,
                    workspaceId: currentWsId,
                    onSettled: () {},
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1. null workspaceId
      currentWsId = null;
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Record Debt Settlement'), findsNothing);
      expect(
        find.textContaining('Please select a valid workspace before recording a group settlement'),
        findsOneWidget,
      );
      expect(setRepo.rows, isEmpty);
      expect(txRepo.rows, isEmpty);

      ScaffoldMessenger.of(tester.element(find.byType(Scaffold))).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      // 2. empty/whitespace workspaceId
      currentWsId = '   ';
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Record Debt Settlement'), findsNothing);
      expect(setRepo.rows, isEmpty);
      expect(txRepo.rows, isEmpty);
    });
    testWidgets('settles exact odd-paisa amount (Rs 33.33) in full without rupee rounding', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final txRepo = MockTxRepo();
      final setRepo = MockSettlementRepo();

      final transfer = SimplifiedDebtTransfer(
        fromPersonId: 'bob',
        fromPersonName: 'Bob',
        toPersonId: 'alice',
        toPersonName: 'Alice',
        amount: Money.fromPaisa(3333), // Rs 33.33
      );

      bool settledCalled = false;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: txRepo),
            Provider<ISettlementRepository>.value(value: setRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showSettleDebtDialog(
                    ctx,
                    transfer: transfer,
                    workspaceId: 'ws-1',
                    onSettled: () => settledCalled = true,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      // Open dialog
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Check Full mode displays exact formatted rupees with cents
      expect(find.byKey(SettleDebtKeys.fullChip), findsOneWidget);
      expect(find.text('Rs 33.33'), findsWidgets);

      // Tap Confirm settlement (Full)
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();

      expect(settledCalled, isTrue);

      // Verify recorded settlement and transaction amounts are exact 3333 paisa (zero truncation)
      expect(setRepo.rows.length, equals(1));
      expect(setRepo.rows.first.amount.paisa, equals(3333));
      expect(setRepo.rows.first.fromPersonId, equals('bob'));
      expect(setRepo.rows.first.toPersonId, equals('alice'));

      expect(txRepo.rows.length, equals(1));
      expect(txRepo.rows.first.amount.paisa, equals(3333));
    });

    testWidgets('settles partial decimal amount (Rs 10.50 out of Rs 33.33)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final txRepo = MockTxRepo();
      final setRepo = MockSettlementRepo();

      final transfer = SimplifiedDebtTransfer(
        fromPersonId: 'bob',
        fromPersonName: 'Bob',
        toPersonId: 'alice',
        toPersonName: 'Alice',
        amount: Money.fromPaisa(3333), // Rs 33.33
      );

      bool settledCalled = false;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: txRepo),
            Provider<ISettlementRepository>.value(value: setRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showSettleDebtDialog(
                    ctx,
                    transfer: transfer,
                    workspaceId: 'ws-1',
                    onSettled: () => settledCalled = true,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Switch to Partial
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await tester.pumpAndSettle();

      // Enter 10.50
      final textFieldFinder = find.byKey(SettleDebtKeys.amountField);
      await tester.enterText(textFieldFinder, '10.50');
      await tester.pumpAndSettle();

      // Tap Confirm settlement
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();

      expect(settledCalled, isTrue);
      expect(setRepo.rows.length, equals(1));
      expect(setRepo.rows.first.amount.paisa, equals(1050)); // Rs 10.50
      expect(txRepo.rows.length, equals(1));
      expect(txRepo.rows.first.amount.paisa, equals(1050));
    });

    testWidgets('rejects zero amount and oversized amount in settle dialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final txRepo = MockTxRepo();
      final setRepo = MockSettlementRepo();

      final transfer = SimplifiedDebtTransfer(
        fromPersonId: 'bob',
        fromPersonName: 'Bob',
        toPersonId: 'alice',
        toPersonName: 'Alice',
        amount: Money.fromPaisa(3333), // Rs 33.33
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: txRepo),
            Provider<ISettlementRepository>.value(value: setRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showSettleDebtDialog(
                    ctx,
                    transfer: transfer,
                    workspaceId: 'ws-1',
                    onSettled: () {},
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await tester.pumpAndSettle();

      final textFieldFinder = find.byKey(SettleDebtKeys.amountField);

      // 1. Enter zero -> Confirm settlement must be disabled and show inline error
      await tester.enterText(textFieldFinder, '0.00');
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byKey(SettleDebtKeys.confirmButton)).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('valid positive repayment amount'), findsOneWidget);
      expect(setRepo.rows, isEmpty);

      // 2. Enter oversized amount (50.00 > 33.33) -> disabled and rejected
      await tester.enterText(textFieldFinder, '50.00');
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byKey(SettleDebtKeys.confirmButton)).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('cannot exceed Rs 33.33'), findsOneWidget);
      expect(setRepo.rows, isEmpty);
    });
  });
}
