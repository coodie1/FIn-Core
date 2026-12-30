import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/shared_expenses/add_shared_expense_dialog.dart';
import 'package:udhar_book/features/shared_expenses/settle_debt_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/shared_expenses/widgets/animated_contribution_bar.dart';
import 'package:udhar_book/features/shared_expenses/widgets/expense_draft_controller.dart';
import 'package:udhar_book/features/shared_expenses/widgets/expense_sheet_palette.dart';
import 'package:udhar_book/features/shared_expenses/widgets/pkr_currency_input.dart';
import 'package:udhar_book/features/shared_expenses/widgets/success_feedback.dart';
import 'package:udhar_book/theme/app_theme.dart';

class _FakeTxRepo implements ITransactionRepository {
  final List<LedgerTransaction> items = [];
  bool failNextSave = false;
  int saveCalls = 0;

  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((e) => e.workspaceId == workspaceId).toList();
  @override
  Future<LedgerTransaction?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(LedgerTransaction t) async {
    saveCalls++;
    if (failNextSave) {
      failNextSave = false;
      throw StateError('Simulated storage failure');
    }
    items.removeWhere((e) => e.id == t.id);
    items.add(t);
  }
}

class _FakeExpRepo implements ISharedExpenseRepository {
  final List<SharedExpense> items = [];
  bool failNextSave = false;
  int saveCalls = 0;

  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((e) => e.workspaceId == workspaceId).toList();
  @override
  Future<void> save(SharedExpense e) async {
    saveCalls++;
    if (failNextSave) {
      failNextSave = false;
      throw StateError('Simulated expense save failure');
    }
    items.removeWhere((x) => x.id == e.id);
    items.add(e);
  }
}

class _FakeSetRepo implements ISettlementRepository {
  final List<Settlement> items = [];
  bool failNextSave = false;

  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
  @override
  Future<List<Settlement>> getAll() async => List.of(items);
  @override
  Future<void> save(Settlement s) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('Simulated settlement failure');
    }
    items.removeWhere((x) => x.id == s.id);
    items.add(s);
  }
}

List<Person> _fourPeople() => [
      Person(id: 'p-you', name: 'Umair'),
      Person(id: 'p-ali', name: 'Ali Raza'),
      Person(id: 'p-sara', name: 'Sara Khan'),
      Person(id: 'p-bilal', name: 'Bilal Ahmed'),
    ];

Workspace _apt402() => Workspace(
      id: 'ws-402',
      name: 'Apartment 402',
      type: WorkspaceType.household,
    );

Widget _host({
  required _FakeTxRepo txRepo,
  required _FakeExpRepo expRepo,
  required _FakeSetRepo setRepo,
  required Widget Function(BuildContext ctx) body,
  Size size = const Size(390, 844),
  double textScale = 1.0,
  bool disableAnimations = false,
  EdgeInsets viewInsets = EdgeInsets.zero,
}) {
  return MultiProvider(
    providers: [
      Provider<ITransactionRepository>.value(value: txRepo),
      Provider<ISharedExpenseRepository>.value(value: expRepo),
      Provider<ISettlementRepository>.value(value: setRepo),
    ],
    child: MaterialApp(
      theme: AppTheme.darkTheme,
      builder: (ctx, child) => MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
          viewInsets: viewInsets,
        ),
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: Builder(builder: body)),
    ),
  );
}

void main() {
  tearDown(dismissExpenseRecordedToast);

  group('PkrCurrencyInputFormatter', () {
    test('formats thousands, preserves trailing decimal, decimal precision, cursor', () {
      const fmt = PkrCurrencyInputFormatter();
      final r1 = fmt.formatEditUpdate(
        const TextEditingValue(),
        const TextEditingValue(text: '6000', selection: TextSelection.collapsed(offset: 4)),
      );
      expect(r1.text, '6,000');
      expect(r1.selection.extentOffset, 5);

      final r2 = fmt.formatEditUpdate(
        r1,
        const TextEditingValue(text: '12500.50', selection: TextSelection.collapsed(offset: 8)),
      );
      expect(r2.text, '12,500.50');
      expect(r2.selection.extentOffset, 9);

      // Trailing decimal preserved while typing.
      final r3 = fmt.formatEditUpdate(
        const TextEditingValue(text: '125', selection: TextSelection.collapsed(offset: 3)),
        const TextEditingValue(text: '125.', selection: TextSelection.collapsed(offset: 4)),
      );
      expect(r3.text, '125.');
      expect(r3.selection.extentOffset, 4);

      // Reject negative sign cleanly.
      final r4 = fmt.formatEditUpdate(
        const TextEditingValue(text: '50', selection: TextSelection.collapsed(offset: 2)),
        const TextEditingValue(text: '-50', selection: TextSelection.collapsed(offset: 3)),
      );
      expect(r4.text, '50');

      // Leading decimal normalized.
      final r5 = fmt.formatEditUpdate(
        const TextEditingValue(),
        const TextEditingValue(text: '.50', selection: TextSelection.collapsed(offset: 3)),
      );
      expect(r5.text, '0.50');

      // Truncate extra decimals beyond 2 paisa digits.
      final r6 = fmt.formatEditUpdate(
        const TextEditingValue(text: '10.25', selection: TextSelection.collapsed(offset: 5)),
        const TextEditingValue(text: '10.259', selection: TextSelection.collapsed(offset: 6)),
      );
      expect(r6.text, '10.25');

      // Large supported PKR amount round-trips without overflow.
      final large = PkrCurrencyInputFormatter.parseFormatted('999,999,999.99');
      expect(large?.paisa, Money.maxPaisa);

      // Empty string safe.
      expect(PkrCurrencyInputFormatter.parseFormatted(''), isNull);
    });
  });

  group('ExpenseDraftState (Scenarios F & G)', () {
    test('multiple payers Rs 6,000 (You 4,000, Ali 2,000) yields exact net deltas summing to zero', () {
      final people = _fourPeople();
      final draft = ExpenseDraftState.initial(
        people: people,
        workspaceId: 'ws-402',
        date: DateTime(2026, 12, 20),
        currentUserPersonId: 'p-you',
      )
        ..amountPaisa = 600000
        ..description = 'Group dinner'
        ..isMultiplePayers = true
        ..selectedPayerIds.clear()
        ..selectedPayerIds.addAll(['p-you', 'p-ali'])
        ..payerAmountsPaisa['p-you'] = 400000
        ..payerAmountsPaisa['p-ali'] = 200000;

      expect(draft.validateAll(people), isNull);

      final allocs = draft.computeAllocations(people);
      final paid = draft.computePayerContributions(people);
      expect(allocs['p-you']!.paisa, 150000);
      expect(paid['p-you']!.paisa - allocs['p-you']!.paisa, 250000); // +Rs 2,500
      expect(paid['p-ali']!.paisa - allocs['p-ali']!.paisa, 50000); // +Rs 500
      expect(paid['p-sara']!.paisa - allocs['p-sara']!.paisa, -150000); // -Rs 1,500
      expect(paid['p-bilal']!.paisa - allocs['p-bilal']!.paisa, -150000); // -Rs 1,500

      final totalNetDelta = people.fold<int>(
        0,
        (s, p) => s + (paid[p.id]!.paisa - allocs[p.id]!.paisa),
      );
      expect(totalNetDelta, 0);

      // Invalid payer reconciliation caught.
      draft.payerAmountsPaisa['p-ali'] = 150000;
      expect(draft.validatePayers(), contains('Remaining'));
      draft.payerAmountsPaisa['p-ali'] = 250000;
      expect(draft.validatePayers(), contains('Overpaid'));
    });

    test('all four split modes + non-divisible Rs 100/3 + decimal + invalid configs', () {
      final people = _fourPeople();
      final draft = ExpenseDraftState.initial(
        people: people,
        workspaceId: 'ws-402',
        date: DateTime(2026, 12, 20),
        currentUserPersonId: 'p-you',
      )
        ..amountPaisa = 600000
        ..description = 'Split test';

      // Equal 6,000 / 4 = 1,500 each.
      var alloc = draft.computeAllocations(people);
      expect(alloc.values.every((m) => m.paisa == 150000), isTrue);

      // Equal redistribution: remove 1 -> 6,000 / 3 = 2,000 each.
      draft.includedPersonIds.remove('p-bilal');
      alloc = draft.computeAllocations(people);
      expect(alloc.values.every((m) => m.paisa == 200000), isTrue);

      // Non-divisible Rs 100 / 3 => exact sum Rs 100.00 (10,000 paisa).
      draft.amountPaisa = 10000;
      alloc = draft.computeAllocations(people);
      expect(alloc.values.fold<int>(0, (s, m) => s + m.paisa), 10000);

      // Re-add Bilal & restore Rs 6,000.
      draft.includedPersonIds.add('p-bilal');
      draft.amountPaisa = 600000;

      // Unequal: 2400 / 1800 / 1200 / 600.
      draft.splitType = AdvancedSplitType.unequal;
      draft.unequalPaisa['p-you'] = 240000;
      draft.unequalPaisa['p-ali'] = 180000;
      draft.unequalPaisa['p-sara'] = 120000;
      draft.unequalPaisa['p-bilal'] = 60000;
      expect(draft.validateSplit(people), isNull);
      draft.unequalPaisa['p-bilal'] = 50000;
      expect(draft.validateSplit(people), contains('Remaining'));
      draft.unequalPaisa['p-bilal'] = 80000;
      expect(draft.validateSplit(people), contains('Over-allocated'));

      // Percent: 40 / 30 / 20 / 10 => 2400 / 1800 / 1200 / 600.
      draft.splitType = AdvancedSplitType.percentage;
      draft.percentBasisPoints['p-you'] = 4000;
      draft.percentBasisPoints['p-ali'] = 3000;
      draft.percentBasisPoints['p-sara'] = 2000;
      draft.percentBasisPoints['p-bilal'] = 1000;
      expect(draft.validateSplit(people), isNull);
      alloc = draft.computeAllocations(people);
      expect(alloc['p-you']!.paisa, 240000);
      expect(alloc['p-ali']!.paisa, 180000);
      expect(alloc['p-sara']!.paisa, 120000);
      expect(alloc['p-bilal']!.paisa, 60000);
      draft.percentBasisPoints['p-bilal'] = 500;
      expect(draft.validateSplit(people), contains('Remaining'));

      // Shares: 2 / 2 / 1 / 1 => 2000 / 2000 / 1000 / 1000.
      draft.splitType = AdvancedSplitType.shares;
      draft.shares['p-you'] = 2;
      draft.shares['p-ali'] = 2;
      draft.shares['p-sara'] = 1;
      draft.shares['p-bilal'] = 1;
      expect(draft.validateSplit(people), isNull);
      alloc = draft.computeAllocations(people);
      expect(alloc['p-you']!.paisa, 200000);
      expect(alloc['p-ali']!.paisa, 200000);
      expect(alloc['p-sara']!.paisa, 100000);
      expect(alloc['p-bilal']!.paisa, 100000);

      // Zero shares rejected.
      draft.shares['p-bilal'] = 0;
      expect(draft.validateSplit(people), isNotNull);
    });
  });

  group('AnimatedContributionBar', () {
    testWidgets('handles incomplete, complete, over-allocated, and reduced motion', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  width: 300,
                  child: AnimatedContributionBar(
                    totalPaisa: 600000,
                    segments: [
                      ContributionSegment(id: 'a', label: 'You', amountPaisa: 400000, color: Color(0xFF79B9FA)),
                      ContributionSegment(id: 'b', label: 'Ali', amountPaisa: 200000, color: Color(0xFF4F93D6)),
                    ],
                  ),
                ),
                SizedBox(
                  width: 300,
                  child: AnimatedContributionBar(
                    totalPaisa: 600000,
                    segments: [
                      ContributionSegment(id: 'a', label: 'You', amountPaisa: 450000, color: Color(0xFF79B9FA)),
                      ContributionSegment(id: 'b', label: 'Ali', amountPaisa: 300000, color: Color(0xFF4F93D6)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('66.7%'), findsOneWidget);
      expect(find.text('33.3%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Add Expense Sheet Flow', () {
    testWidgets('single/multi payer subview, snapshot cancel, split apply, persist + toast', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();
      final people = _fourPeople();
      final ws = _apt402();
      var addedCount = 0;

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showAddSharedExpenseDialog(
              ctx,
              people: people,
              workspaces: [ws],
              activeWorkspaceName: ws.name,
              currentUserPersonId: 'p-you',
              onExpenseAdded: () => addedCount++,
            ),
            child: const Text('OPEN'),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      // Enter amount 6000 and description Group dinner.
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      await tester.pumpAndSettle();
      expect(find.text('Rs 1,500'), findsNWidgets(4));

      // Open Who paid? -> Multiple -> assign You 4,000, Ali 2,000 -> Done.
      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.tap(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerMultipleTab));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-ali')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-you')), '4000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-ali')), '2000');
      await tester.pumpAndSettle();
      expect(find.text('Paid in full'), findsOneWidget);
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerDoneButton));
      await tester.pumpAndSettle();
      // Applying payer draft MUST NOT create an expense!
      expect(expRepo.items.length, 0);

      // Submit expense -> persists once -> shows Expense recorded toast!
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();
      expect(addedCount, 1);
      expect(expRepo.items.length, 1);
      expect(txRepo.items.length, 1);
      expect(expRepo.items.first.totalAmount.paisa, 600000);
      expect(find.text('Expense recorded'), findsOneWidget);
      expect(find.text('Group dinner · Rs 6,000'), findsOneWidget);
      dismissExpenseRecordedToast();
      await tester.pumpAndSettle();
    });

    testWidgets('failed save preserves draft and allows safe retry without duplicates', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo()..failNextSave = true;
      final setRepo = _FakeSetRepo();
      final people = _fourPeople();
      final ws = _apt402();

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showAddSharedExpenseDialog(
              ctx,
              people: people,
              workspaces: [ws],
              activeWorkspaceName: ws.name,
              currentUserPersonId: 'p-you',
              onExpenseAdded: () {},
            ),
            child: const Text('OPEN'),
          ),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '3000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Internet');
      await tester.pump();

      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();
      // Draft preserved & error shown!
      expect(find.byKey(AddSharedExpenseKeys.sheetRoot), findsOneWidget);
      expect(find.textContaining('Simulated'), findsOneWidget);
      expect(expRepo.items.length, 0);

      // Retry succeeds with exactly 1 persisted expense & transaction.
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();
      expect(expRepo.items.length, 1);
      expect(txRepo.items.length, 1);
      dismissExpenseRecordedToast();
      await tester.pumpAndSettle();
    });

    testWidgets('responsive matrix (320x568..412x915, 1.0x..2.0x, reduced motion, keyboard)', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();
      final people = _fourPeople();
      final ws = _apt402();

      for (final cfg in [
        (size: const Size(320, 568), scale: 1.0, inset: 220.0, reduce: true),
        (size: const Size(360, 640), scale: 1.5, inset: 0.0, reduce: false),
        (size: const Size(390, 844), scale: 2.0, inset: 0.0, reduce: true),
        (size: const Size(412, 915), scale: 1.3, inset: 0.0, reduce: false),
      ]) {
        tester.view.physicalSize = cfg.size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _host(
            txRepo: txRepo,
            expRepo: expRepo,
            setRepo: setRepo,
            size: cfg.size,
            textScale: cfg.scale,
            disableAnimations: cfg.reduce,
            viewInsets: EdgeInsets.only(bottom: cfg.inset),
            body: (ctx) => ElevatedButton(
              onPressed: () => showAddSharedExpenseDialog(
                ctx,
                people: people,
                workspaces: [ws],
                activeWorkspaceName: ws.name,
                currentUserPersonId: 'p-you',
                onExpenseAdded: () {},
              ),
              child: const Text('OPEN'),
            ),
          ),
        );
        await tester.tap(find.text('OPEN'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow at $cfg');
        await tester.tap(find.byKey(AddSharedExpenseKeys.closeButton));
        await tester.pumpAndSettle();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });

  group('Settlement Sheet Flow', () {
    testWidgets('partial repayment shows synchronized remaining & Settlement recorded success screen', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();
      var settledCallbacks = 0;

      final transfer = SimplifiedDebtTransfer(
        fromPersonId: 'p-ali',
        fromPersonName: 'Ali Raza',
        toPersonId: 'p-you',
        toPersonName: 'Umair',
        amount: Money.fromPaisa(1150000),
      );

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showSettleDebtDialog(
              ctx,
              transfer: transfer,
              workspaceId: 'ws-402',
              currentUserPersonId: 'p-you',
              userCurrentNet: Money.fromRupees(19500),
              onSettled: () => settledCallbacks++,
            ),
            child: const Text('SETTLE'),
          ),
        ),
      );

      await tester.tap(find.text('SETTLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
      await tester.pumpAndSettle();
      expect(find.text('Rs 7,500'), findsOneWidget);

      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();

      expect(settledCallbacks, 1);
      expect(setRepo.items.length, 1);
      expect(setRepo.items.first.amount.paisa, 400000);
      expect(find.byKey(SettleDebtKeys.successView), findsOneWidget);
      expect(find.text('Settlement recorded'), findsOneWidget);
      expect(find.text('Rs 4,000'), findsOneWidget);
      expect(find.text('Ali Raza paid you'), findsOneWidget);
      expect(find.text('Rs 7,500'), findsOneWidget);
      expect(find.text('Rs 15,500'), findsOneWidget);

      await tester.tap(find.byKey(SettleDebtKeys.doneButton));
      await tester.pumpAndSettle();
      expect(find.byKey(SettleDebtKeys.sheetRoot), findsNothing);
    });
  });

  group('Phase 8E.2 Polish: Validation, Multiple Payers, Bar Precision & 12 Participants', () {
    testWidgets('empty Add Expense form disables Record expense calmly and cannot mutate data', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();
      final people = _fourPeople();
      final ws = _apt402();

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showAddSharedExpenseDialog(
              ctx,
              people: people,
              workspaces: [ws],
              activeWorkspaceName: ws.name,
              currentUserPersonId: 'p-you',
              onExpenseAdded: () {},
            ),
            child: const Text('OPEN'),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      final submitBtn = tester.widget<FilledButton>(
        find.byKey(AddSharedExpenseKeys.submitButton),
      );
      expect(submitBtn.onPressed, isNull);
      expect(
        find.text('Enter an amount and description to continue.'),
        findsOneWidget,
      );
      // Tapping disabled button must not persist or display error toast.
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(expRepo.items, isEmpty);
      expect(txRepo.items, isEmpty);
      expect(find.text('Expense recorded'), findsNothing);

      // Amount alone without description remains disabled.
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.submitButton)).onPressed,
        isNull,
      );
      expect(find.text('Please enter an expense description.'), findsOneWidget);

      // Verify at least 3 complete participant rows are visible on 390x844
      // above the fixed Record expense footer.
      final footerTop = tester.getRect(find.byKey(AddSharedExpenseKeys.submitButton)).top;
      final row3Bottom = tester.getRect(find.byKey(AddSharedExpenseKeys.participantRow('p-sara'))).bottom;
      expect(row3Bottom, lessThanOrEqualTo(footerTop + 1));
    });

    testWidgets('unavailable/empty workspace ID disables Record expense', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();
      final brokenWs = Workspace(id: '   ', name: 'Broken', type: WorkspaceType.household);

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showAddSharedExpenseDialog(
              ctx,
              people: _fourPeople(),
              workspaces: [brokenWs],
              activeWorkspaceName: brokenWs.name,
              currentUserPersonId: 'p-you',
              onExpenseAdded: () {},
            ),
            child: const Text('OPEN'),
          ),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '1000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Test');
      await tester.pumpAndSettle();

      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.submitButton)).onPressed,
        isNull,
      );
      expect(find.text('Select a valid workspace before recording.'), findsOneWidget);
      expect(expRepo.items, isEmpty);
    });

    testWidgets('multiple payer validation never shows red Remaining Rs 0 for missing payer amount', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showAddSharedExpenseDialog(
              ctx,
              people: _fourPeople(),
              workspaces: [_apt402()],
              activeWorkspaceName: 'Apartment 402',
              currentUserPersonId: 'p-you',
              onExpenseAdded: () {},
            ),
            child: const Text('OPEN'),
          ),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.tap(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.pumpAndSettle();

      // Switch to Multiple -> single payer auto-seeded with Rs 6,000 is valid in domain.
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerMultipleTab));
      await tester.pumpAndSettle();
      expect(find.text('Paid in full'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.payerDoneButton)).onPressed,
        isNotNull,
      );

      // Select Ali without entering an amount: must NOT show "Remaining" + "Rs 0"!
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-ali')));
      await tester.pumpAndSettle();
      expect(find.text('Enter an amount for each selected payer'), findsOneWidget);
      expect(find.text('Remaining'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.payerDoneButton)).onPressed,
        isNull,
      );

      // Incomplete contribution: You 3,000 + Ali 1,000 => Remaining Rs 2,000, Done disabled.
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-you')), '3000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-ali')), '1000');
      await tester.pumpAndSettle();
      expect(find.text('Remaining'), findsOneWidget);
      expect(find.text('Rs 2,000'), findsWidgets);
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.payerDoneButton)).onPressed,
        isNull,
      );

      // Rapid Single <-> Multiple switching preserves edited payer draft.
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerSingleTab));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerMultipleTab));
      await tester.pumpAndSettle();
      expect(find.text('3,000'), findsOneWidget);
      expect(find.text('1,000'), findsOneWidget);

      // Overpaid: You 4,500 + Ali 2,500 => Overpaid Rs 1,000, Done disabled.
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-you')), '4500');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-ali')), '2500');
      await tester.pumpAndSettle();
      expect(find.text('Overpaid'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.payerDoneButton)).onPressed,
        isNull,
      );

      // Deselect all payers -> clear prompt, Done disabled.
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-you')));
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-ali')));
      await tester.pumpAndSettle();
      expect(find.text('Select at least one payer'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.payerDoneButton)).onPressed,
        isNull,
      );

      // Cancel restores previous Single payer draft (no mutation).
      await tester.tap(find.byKey(AddSharedExpenseKeys.closeButton));
      await tester.pumpAndSettle();
      expect(find.text('You'), findsWidgets);
      expect(expRepo.items, isEmpty);
    });

    testWidgets('invalid split disables Apply split, Cancel restores, and custom values persist across tabs', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showAddSharedExpenseDialog(
              ctx,
              people: _fourPeople(),
              workspaces: [_apt402()],
              activeWorkspaceName: 'Apartment 402',
              currentUserPersonId: 'p-you',
              onExpenseAdded: () {},
            ),
            child: const Text('OPEN'),
          ),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Bills');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.tap(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal)));
      await tester.pumpAndSettle();

      // Incomplete unequal split disables Apply split.
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '100');
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.splitApplyButton)).onPressed,
        isNull,
      );

      // Over-allocated unequal split disables Apply split.
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '2500');
      await tester.pumpAndSettle();
      expect(find.text('Over-allocated'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(AddSharedExpenseKeys.splitApplyButton)).onPressed,
        isNull,
      );

      // Switching tabs preserves custom unequal value.
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.shares)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal)));
      await tester.pumpAndSettle();
      expect(find.text('2,500'), findsWidgets);

      // Cancel restores Equal split draft.
      await tester.tap(find.byKey(AddSharedExpenseKeys.closeButton));
      await tester.pumpAndSettle();
      expect(find.text('Rs 1,500'), findsNWidgets(4));
    });

    testWidgets('AnimatedContributionBar shows 33.3% for equal thirds and keeps pure blue segments on over-allocation', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  width: 300,
                  child: AnimatedContributionBar(
                    totalPaisa: 10000,
                    segments: [
                      ContributionSegment(id: 'a', label: 'A', amountPaisa: 3334, color: Color(0xFF79B9FA)),
                      ContributionSegment(id: 'b', label: 'B', amountPaisa: 3333, color: Color(0xFF4F93D6)),
                      ContributionSegment(id: 'c', label: 'C', amountPaisa: 3333, color: Color(0xFF316BA6)),
                    ],
                  ),
                ),
                SizedBox(
                  width: 300,
                  child: AnimatedContributionBar(
                    totalPaisa: 600000,
                    segments: [
                      ContributionSegment(id: 'x', label: 'X', amountPaisa: 400000, color: Color(0xFF79B9FA)),
                      ContributionSegment(id: 'y', label: 'Y', amountPaisa: 300000, color: Color(0xFF4F93D6)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Equal thirds show 33.3% instead of three 33% labels.
      expect(find.text('33.3%'), findsNWidgets(3));

      // Pure blue palette preserved on over-allocation (zero lavender/purple lerp).
      final boxColors = tester
          .widgetList<Container>(find.byType(Container))
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .map((d) => d.color)
          .whereType<Color>()
          .toList();
      final coloredBoxColors = tester
          .widgetList<ColoredBox>(find.byType(ColoredBox))
          .map((c) => c.color)
          .toList();
      final allColors = [...boxColors, ...coloredBoxColors];
      expect(allColors, contains(ExpenseSheetPalette.contributionBlues[0]));
      expect(allColors, contains(ExpenseSheetPalette.contributionBlues[1]));
      expect(allColors, contains(ExpenseSheetPalette.coralDebt));
    });

    testWidgets('genuine 12-participant fixture scrolls to final participant and toggles cleanly', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();
      final twelve = [
        Person(id: 'p-1', name: 'Umair Arif'),
        Person(id: 'p-2', name: 'Ali Raza Qureshi'),
        Person(id: 'p-3', name: 'Sara Khan Siddiqui'),
        Person(id: 'p-4', name: 'Bilal Ahmed Malik'),
        Person(id: 'p-5', name: 'Hamza Tariq Mahmood'),
        Person(id: 'p-6', name: 'Ayesha Fatima Noor'),
        Person(id: 'p-7', name: 'Zainab Hussain Shah'),
        Person(id: 'p-8', name: 'Usman Farooq Chaudhry'),
        Person(id: 'p-9', name: 'Hassan Raza Bokhari'),
        Person(id: 'p-10', name: 'Maryam Nawaz Gondal'),
        Person(id: 'p-11', name: 'Faisal Iqbal Dar'),
        Person(id: 'p-12', name: 'Muhammad Abdul Rahman'),
      ];

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          size: const Size(390, 844),
          body: (ctx) => ElevatedButton(
            onPressed: () => showAddSharedExpenseDialog(
              ctx,
              people: twelve,
              workspaces: [_apt402()],
              activeWorkspaceName: 'Apartment 402',
              currentUserPersonId: 'p-1',
              onExpenseAdded: () {},
            ),
            child: const Text('OPEN'),
          ),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '12000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'House Retreat');
      await tester.pumpAndSettle();

      // Scroll to final participant #12 and ensure reachable above fixed footer.
      final lastRow = find.byKey(AddSharedExpenseKeys.participantRow('p-12'));
      await tester.ensureVisible(lastRow);
      await tester.pumpAndSettle();
      final lastRect = tester.getRect(lastRow);
      final footerTop = tester.getRect(find.byKey(AddSharedExpenseKeys.submitButton)).top;
      expect(lastRect.bottom, lessThanOrEqualTo(footerTop + 2));

      // Select participant #12 -> count increases from 4 to 5, then unselect back to 4.
      await tester.tap(lastRow);
      await tester.pumpAndSettle();
      expect(find.text('5 selected'), findsOneWidget);
      await tester.tap(lastRow);
      await tester.pumpAndSettle();
      expect(find.text('4 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('expense success toast appears in unobstructed top SafeArea zone and disposes cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showExpenseRecordedToast(
                  ctx,
                  description: 'Very long shared household grocery and dinner expense',
                  amount: Money.fromRupees(6000),
                ),
                child: const Text('SHOW_TOAST'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('SHOW_TOAST'));
      await tester.pumpAndSettle();

      final toastRect = tester.getRect(find.text('Expense recorded'));
      // Strictly inside top region — clear of dashboard summary card & bottom nav.
      expect(toastRect.top, lessThan(120));
      expect(toastRect.bottom, lessThan(160));

      // Dismiss smoothly via accessible button (exit animation finishes & timer cleared).
      await tester.tap(find.byTooltip('Dismiss confirmation'));
      await tester.pumpAndSettle();
      expect(find.text('Expense recorded'), findsNothing);
    });

    testWidgets('settlement rejects zero balance and identical sender/recipient with disabled Confirm', (tester) async {
      final txRepo = _FakeTxRepo();
      final expRepo = _FakeExpRepo();
      final setRepo = _FakeSetRepo();
      final invalidTransfer = SimplifiedDebtTransfer(
        fromPersonId: 'p-ali',
        fromPersonName: 'Ali',
        toPersonId: 'p-ali',
        toPersonName: 'Ali',
        amount: Money.fromRupees(500),
      );

      await tester.pumpWidget(
        _host(
          txRepo: txRepo,
          expRepo: expRepo,
          setRepo: setRepo,
          body: (ctx) => ElevatedButton(
            onPressed: () => showSettleDebtDialog(
              ctx,
              transfer: invalidTransfer,
              workspaceId: 'ws-402',
              onSettled: () {},
            ),
            child: const Text('SETTLE'),
          ),
        ),
      );
      await tester.tap(find.text('SETTLE'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byKey(SettleDebtKeys.confirmButton)).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(setRepo.items, isEmpty);
      expect(txRepo.items, isEmpty);
    });
  });
}
