import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';

void main() {
  late Directory tempDir;
  late List<int> encryptionKey;
  late HiveAesCipher cipher;

  setUp(() async {
    tempDir =
        await Directory.systemTemp.createTemp('udhar_encrypted_repo_test_');
    Hive.init(tempDir.path);
    encryptionKey = Hive.generateSecureKey();
    cipher = HiveAesCipher(encryptionKey);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Production Encrypted Hive Repositories Suite', () {
    test(
        '1. HivePersonRepository supports CRUD, empty state, and missing records in encrypted box',
        () async {
      final box =
          await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
      final repo = HivePersonRepository(box);

      // Empty repository behavior
      expect(await repo.getAll(), isEmpty);
      expect(await repo.getById('non-existent-id'), isNull);

      // Create / Save
      final person1 = Person(
        id: 'person-uuid-1',
        name: 'Tariq Mehmood',
        phone: '+92 300 1234567',
        email: 'tariq@supplier.com',
        notes: 'Wholesale sugar vendor',
      );
      final person2 = Person(
        id: 'person-uuid-2',
        name: 'Zainab Bibi',
        phone: '+92 321 7654321',
      );

      await repo.save(person1);
      await repo.save(person2);

      // Read / GetById
      final fetched1 = await repo.getById('person-uuid-1');
      expect(fetched1, isNotNull);
      expect(fetched1!.name, equals('Tariq Mehmood'));
      expect(fetched1.phone, equals('+92 300 1234567'));
      expect(fetched1.notes, equals('Wholesale sugar vendor'));

      // Read / GetAll
      final all = await repo.getAll();
      expect(all.length, equals(2));
      expect(all.map((p) => p.id),
          containsAll(['person-uuid-1', 'person-uuid-2']));

      // Update
      final updated1 = Person(
        id: 'person-uuid-1',
        name: 'Tariq Mehmood (Updated)',
        phone: '+92 300 9999999',
        notes: 'Preferred supplier',
      );
      await repo.save(updated1);

      final reFetched1 = await repo.getById('person-uuid-1');
      expect(reFetched1!.name, equals('Tariq Mehmood (Updated)'));
      expect(reFetched1.phone, equals('+92 300 9999999'));

      // Delete
      await repo.delete('person-uuid-1');
      expect(await repo.getById('person-uuid-1'), isNull);
      expect((await repo.getAll()).length, equals(1));
    });

    test(
        '2. HiveTransactionRepository supports CRUD, workspace filtering, and descending date sorting',
        () async {
      final box = await Hive.openBox<String>('transactions_v1',
          encryptionCipher: cipher);
      final repo = HiveTransactionRepository(box);

      final dateEarly = DateTime.utc(2026, 11, 1, 10, 0);
      final dateMid = DateTime.utc(2026, 11, 5, 14, 30);
      final dateLate = DateTime.utc(2026, 11, 10, 18, 0);

      final tx1 = LedgerTransaction(
        id: 'tx-uuid-1',
        workspaceId: 'ws-shop',
        type: TransactionType.debtGiven,
        description: 'Atta 20kg bag credit',
        amount: Money.fromPaisa(285000), // PKR 2,850.00 exact integer paisa
        date: dateEarly,
        parties: [
          const TransactionParty(
              personId: 'person-uuid-1', role: PartyRole.recipient),
        ],
      );

      final tx2 = LedgerTransaction(
        id: 'tx-uuid-2',
        workspaceId: 'ws-shop',
        type: TransactionType.repaymentReceived,
        description: 'Cash installment payment',
        amount: Money.fromPaisa(150000), // PKR 1,500.00
        date: dateLate,
        parties: [
          const TransactionParty(
              personId: 'person-uuid-1', role: PartyRole.payer),
        ],
      );

      final txOtherWs = LedgerTransaction(
        id: 'tx-uuid-3',
        workspaceId: 'ws-home',
        type: TransactionType.expense,
        description: 'Grocery home items',
        amount: Money.fromPaisa(450050), // PKR 4,500.50
        date: dateMid,
      );

      await repo.save(tx1);
      await repo.save(tx2);
      await repo.save(txOtherWs);

      // Read single
      final fetched = await repo.getById('tx-uuid-1');
      expect(fetched, isNotNull);
      expect(fetched!.amount.paisa, equals(285000));
      expect(fetched.description, equals('Atta 20kg bag credit'));

      // Workspace filtering: ws-shop
      final shopTxs = await repo.getAll(workspaceId: 'ws-shop');
      expect(shopTxs.length, equals(2));
      expect(shopTxs.every((t) => t.workspaceId == 'ws-shop'), isTrue);

      // Descending date sort verification: dateLate must precede dateEarly
      expect(shopTxs[0].id, equals('tx-uuid-2'));
      expect(shopTxs[1].id, equals('tx-uuid-1'));

      // Workspace filtering: ws-home
      final homeTxs = await repo.getAll(workspaceId: 'ws-home');
      expect(homeTxs.length, equals(1));
      expect(homeTxs.single.id, equals('tx-uuid-3'));

      // Global getAll (no workspace filter)
      final allTxs = await repo.getAll();
      expect(allTxs.length, equals(3));
      expect(allTxs[0].id, equals('tx-uuid-2')); // late
      expect(allTxs[1].id, equals('tx-uuid-3')); // mid
      expect(allTxs[2].id, equals('tx-uuid-1')); // early

      // Delete
      await repo.delete('tx-uuid-3');
      expect(await repo.getById('tx-uuid-3'), isNull);
      expect(await repo.getAll(workspaceId: 'ws-home'), isEmpty);
    });

    test(
        '3. HiveWorkspaceRepository supports CRUD, attribute preservation, and empty checks',
        () async {
      final box =
          await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher);
      final repo = HiveWorkspaceRepository(box);

      expect(await repo.getAll(), isEmpty);
      expect(await repo.getById('ws-none'), isNull);

      final ws1 = Workspace(
        id: 'ws-biz',
        name: 'General Store Main Ledger',
        type: WorkspaceType.business,
        color: '#0F766E',
        description: 'Commercial inventory & customer ledger',
      );
      final ws2 = Workspace(
        id: 'ws-personal',
        name: 'Personal Household',
        type: WorkspaceType.household,
        color: '#F59E0B',
      );

      await repo.save(ws1);
      await repo.save(ws2);

      final all = await repo.getAll();
      expect(all.length, equals(2));

      final fetchedBiz = await repo.getById('ws-biz');
      expect(fetchedBiz, isNotNull);
      expect(fetchedBiz!.name, equals('General Store Main Ledger'));
      expect(fetchedBiz.type, equals(WorkspaceType.business));
      expect(fetchedBiz.color, equals('#0F766E'));
      expect(fetchedBiz.description,
          equals('Commercial inventory & customer ledger'));

      await repo.delete('ws-biz');
      expect(await repo.getById('ws-biz'), isNull);
      expect((await repo.getAll()).length, equals(1));
    });

    test(
        '4. HiveSharedExpenseRepository supports multi-participant splits and workspace isolation',
        () async {
      final box = await Hive.openBox<String>('shared_expenses_v1',
          encryptionCipher: cipher);
      final repo = HiveSharedExpenseRepository(box);

      final exp1 = SharedExpense(
        id: 'exp-1',
        workspaceId: 'ws-apt',
        description: 'Apartment Generator Fuel',
        totalAmount: Money.fromPaisa(1200000), // PKR 12,000.00
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'person-1',
            assignedShare: Money.fromPaisa(600000),
            actualContribution: Money.fromPaisa(1200000),
          ),
          ExpenseParticipant(
            personId: 'person-2',
            assignedShare: Money.fromPaisa(600000),
            actualContribution: Money.fromPaisa(0),
          ),
        ],
      );

      final exp2 = SharedExpense(
        id: 'exp-2',
        workspaceId: 'ws-office',
        description: 'Internet Fiber Bill',
        totalAmount: Money.fromPaisa(450000),
        splitMethod: SplitMethod.custom,
        participants: [
          ExpenseParticipant(
            personId: 'person-1',
            assignedShare: Money.fromPaisa(450000),
            actualContribution: Money.fromPaisa(450000),
          ),
        ],
      );

      await repo.save(exp1);
      await repo.save(exp2);

      // Workspace filtering
      final aptExpenses = await repo.getAll(workspaceId: 'ws-apt');
      expect(aptExpenses.length, equals(1));
      expect(
          aptExpenses.single.description, equals('Apartment Generator Fuel'));
      expect(aptExpenses.single.participants.length, equals(2));
      expect(aptExpenses.single.participants[0].assignedShare.paisa,
          equals(600000));
      expect(aptExpenses.single.participants[0].actualContribution.paisa,
          equals(1200000));
      expect(aptExpenses.single.participants[1].outstandingAmount.paisa,
          equals(600000));

      final officeExpenses = await repo.getAll(workspaceId: 'ws-office');
      expect(officeExpenses.length, equals(1));
      expect(officeExpenses.single.id, equals('exp-2'));

      // Delete
      await repo.delete('exp-1');
      expect(await repo.getAll(workspaceId: 'ws-apt'), isEmpty);
      expect((await repo.getAll()).length, equals(1));
    });

    test('5. HiveSettlementRepository supports monetary precision and CRUD',
        () async {
      final box = await Hive.openBox<String>('settlements_v1',
          encryptionCipher: cipher);
      final repo = HiveSettlementRepository(box);

      expect(await repo.getAll(), isEmpty);

      final settlement = Settlement(
        id: 'stl-1',
        fromPersonId: 'person-debtor',
        toPersonId: 'person-creditor',
        amount: Money.fromPaisa(875025), // PKR 8,750.25 exact paisa
      );

      await repo.save(settlement);

      final all = await repo.getAll();
      expect(all.length, equals(1));
      expect(all.single.id, equals('stl-1'));
      expect(all.single.fromPersonId, equals('person-debtor'));
      expect(all.single.toPersonId, equals('person-creditor'));
      expect(all.single.amount.paisa, equals(875025));

      await repo.delete('stl-1');
      expect(await repo.getAll(), isEmpty);
    });

    test(
        '6. HiveReminderRepository supports ascending date sort and pending status filtering',
        () async {
      final box =
          await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher);
      final repo = HiveReminderRepository(box);

      final earlyDate = DateTime.utc(2026, 11, 15, 9, 0);
      final lateDate = DateTime.utc(2026, 11, 28, 17, 0);

      final rem1 = ScheduledReminder(
        id: 'rem-1',
        recipientName: 'Late Customer',
        amount: Money.fromPaisa(500000),
        reason: 'Invoice payment',
        scheduledDate: lateDate,
        intervalLabel: 'Weekly',
        status: ReminderStatus.scheduled,
      );

      final rem2 = ScheduledReminder(
        id: 'rem-2',
        recipientName: 'Urgent Customer',
        amount: Money.fromPaisa(120000),
        reason: 'Monthly milk bill',
        scheduledDate: earlyDate,
        intervalLabel: 'Monthly',
        status: ReminderStatus.scheduled,
      );

      final remCancelled = ScheduledReminder(
        id: 'rem-3',
        recipientName: 'Cancelled Contact',
        amount: Money.fromPaisa(90000),
        reason: 'Disputed charge',
        scheduledDate: earlyDate,
        intervalLabel: 'One-off',
        status: ReminderStatus.cancelled,
      );

      await repo.save(rem1);
      await repo.save(rem2);
      await repo.save(remCancelled);

      // Ascending date sorting: rem2 (Nov 15) must precede rem1 (Nov 28)
      final all = await repo.getAll();
      expect(all.length, equals(3));
      expect(all.first.scheduledDate.isBefore(all.last.scheduledDate), isTrue);

      // Pending filtering: only status == ReminderStatus.scheduled
      final pending = await repo.getPendingReminders();
      expect(pending.length, equals(2));
      expect(pending.any((r) => r.id == 'rem-cancelled'), isFalse);
      expect(
          pending.every((r) => r.status == ReminderStatus.scheduled), isTrue);

      await repo.delete('rem-2');
      expect((await repo.getPendingReminders()).length, equals(1));
    });

    test(
        '7. HiveRecurringBillRepository supports workspace filtering and nextDueDate sorting',
        () async {
      final box = await Hive.openBox<String>('recurring_bills_v1',
          encryptionCipher: cipher);
      final repo = HiveRecurringBillRepository(box);

      final dueFirst = DateTime.utc(2026, 12, 1);
      final dueSecond = DateTime.utc(2026, 12, 15);

      final billShop = RecurringBill(
        id: 'bill-rent',
        workspaceId: 'ws-commercial',
        title: 'Shop Rent Plaza',
        totalAmount: Money.fromPaisa(3500000),
        dueDay: 1,
        category: RecurringCategory.rent,
        frequency: RecurringFrequency.monthly,
        nextDueDate: dueFirst,
        members: [
          RecurringBillMember(
            personId: 'landlord-1',
            shareAmount: Money.fromPaisa(3500000),
          ),
        ],
      );

      final billShopLater = RecurringBill(
        id: 'bill-cleaning',
        workspaceId: 'ws-commercial',
        title: 'Market Cleaning Fee',
        totalAmount: Money.fromPaisa(200000),
        dueDay: 15,
        category: RecurringCategory.cleaning,
        frequency: RecurringFrequency.monthly,
        nextDueDate: dueSecond,
        members: [],
      );

      final billHome = RecurringBill(
        id: 'bill-internet',
        workspaceId: 'ws-home',
        title: 'Home WiFi FTTH',
        totalAmount: Money.fromPaisa(450000),
        dueDay: 1,
        category: RecurringCategory.internet,
        frequency: RecurringFrequency.monthly,
        nextDueDate: dueFirst,
        members: [],
      );

      await repo.save(billShop);
      await repo.save(billShopLater);
      await repo.save(billHome);

      // Single lookup
      final fetched = await repo.getById('bill-rent');
      expect(fetched, isNotNull);
      expect(fetched!.title, equals('Shop Rent Plaza'));
      expect(fetched.members.single.personId, equals('landlord-1'));

      // Workspace filtering and nextDueDate ascending sort
      final shopBills = await repo.getAll(workspaceId: 'ws-commercial');
      expect(shopBills.length, equals(2));
      expect(shopBills[0].id, equals('bill-rent'));
      expect(shopBills[1].id, equals('bill-cleaning'));

      final homeBills = await repo.getAll(workspaceId: 'ws-home');
      expect(homeBills.length, equals(1));
      expect(homeBills.single.id, equals('bill-internet'));

      await repo.delete('bill-cleaning');
      expect(
          (await repo.getAll(workspaceId: 'ws-commercial')).length, equals(1));
    });

    test(
        '8. HiveBudgetRepository supports multi-dimensional filtering across workspace, month, and year',
        () async {
      final box =
          await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher);
      final repo = HiveBudgetRepository(box);

      final b1 = CategoryBudget(
        id: 'b-nov-26-store',
        workspaceId: 'ws-store',
        category: 'Packaging',
        month: 11,
        year: 2026,
        limitAmount: Money.fromPaisa(500000),
        alertThreshold: 0.80,
      );

      final b2 = CategoryBudget(
        id: 'b-dec-26-store',
        workspaceId: 'ws-store',
        category: 'Packaging',
        month: 12,
        year: 2026,
        limitAmount: Money.fromPaisa(650000),
        alertThreshold: 0.85,
      );

      final b3 = CategoryBudget(
        id: 'b-nov-26-other',
        workspaceId: 'ws-other',
        category: 'Stationery',
        month: 11,
        year: 2026,
        limitAmount: Money.fromPaisa(200000),
      );

      await repo.save(b1);
      await repo.save(b2);
      await repo.save(b3);

      // Single lookup
      final fetched = await repo.getById('b-nov-26-store');
      expect(fetched, isNotNull);
      expect(fetched!.limitAmount.paisa, equals(500000));
      expect(fetched.alertThreshold, equals(0.80));

      // Multi-dimensional query: workspace=ws-store, month=11, year=2026
      final queryNovStore =
          await repo.getAll(workspaceId: 'ws-store', month: 11, year: 2026);
      expect(queryNovStore.length, equals(1));
      expect(queryNovStore.single.id, equals('b-nov-26-store'));

      // Filter month=12, year=2026
      final queryDecStore =
          await repo.getAll(workspaceId: 'ws-store', month: 12, year: 2026);
      expect(queryDecStore.length, equals(1));
      expect(queryDecStore.single.id, equals('b-dec-26-store'));

      // Filter across all workspaces for month 11
      final queryNovAll =
          await repo.getAll(workspaceId: 'all', month: 11, year: 2026);
      expect(queryNovAll.length, equals(2));

      await repo.delete('b-nov-26-store');
      expect(await repo.getById('b-nov-26-store'), isNull);
    });

    test(
        '9. Cold-Restart Persistence: all 8 repositories survive full Hive close and reopen with key',
        () async {
      // -----------------------------------------------------------------------
      // Session 1: Create, populate all 8 boxes, flush and close Hive
      // -----------------------------------------------------------------------
      {
        final pBox =
            await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
        final tBox = await Hive.openBox<String>('transactions_v1',
            encryptionCipher: cipher);
        final wBox = await Hive.openBox<String>('workspaces_v1',
            encryptionCipher: cipher);
        final eBox = await Hive.openBox<String>('shared_expenses_v1',
            encryptionCipher: cipher);
        final sBox = await Hive.openBox<String>('settlements_v1',
            encryptionCipher: cipher);
        final rBox = await Hive.openBox<String>('reminders_v1',
            encryptionCipher: cipher);
        final bBox = await Hive.openBox<String>('recurring_bills_v1',
            encryptionCipher: cipher);
        final bgBox =
            await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher);

        await HivePersonRepository(pBox)
            .save(Person(id: 'cold-p1', name: 'Cold Start Person'));
        await HiveTransactionRepository(tBox).save(
          LedgerTransaction(
            id: 'cold-tx1',
            workspaceId: 'cold-ws1',
            type: TransactionType.debtGiven,
            description: 'Cold Start Transaction',
            amount: Money.fromPaisa(750000),
          ),
        );
        await HiveWorkspaceRepository(wBox).save(
          Workspace(id: 'cold-ws1', name: 'Cold Start Workspace'),
        );
        await HiveSharedExpenseRepository(eBox).save(
          SharedExpense(
            id: 'cold-exp1',
            workspaceId: 'cold-ws1',
            description: 'Cold Start Shared Expense',
            totalAmount: Money.fromPaisa(300000),
            splitMethod: SplitMethod.equal,
            participants: [
              ExpenseParticipant(
                personId: 'cold-p1',
                assignedShare: Money.fromPaisa(300000),
                actualContribution: Money.fromPaisa(300000),
              ),
            ],
          ),
        );
        await HiveSettlementRepository(sBox).save(
          Settlement(
            id: 'cold-set1',
            fromPersonId: 'cold-p1',
            toPersonId: 'cold-p2',
            amount: Money.fromPaisa(150000),
          ),
        );
        await HiveReminderRepository(rBox).save(
          ScheduledReminder(
            id: 'cold-rem1',
            recipientName: 'Cold Reminder Recipient',
            amount: Money.fromPaisa(45000),
            reason: 'Cold Reminder Reason',
            scheduledDate: DateTime.utc(2026, 12, 25),
            intervalLabel: 'Annual',
          ),
        );
        await HiveRecurringBillRepository(bBox).save(
          RecurringBill(
            id: 'cold-bill1',
            workspaceId: 'cold-ws1',
            title: 'Cold Recurring Bill',
            totalAmount: Money.fromPaisa(990000),
            dueDay: 1,
            category: RecurringCategory.internet,
            frequency: RecurringFrequency.monthly,
            nextDueDate: DateTime.utc(2026, 12, 1),
            members: [],
          ),
        );
        await HiveBudgetRepository(bgBox).save(
          CategoryBudget(
            id: 'cold-bg1',
            workspaceId: 'cold-ws1',
            category: 'Utilities',
            month: 11,
            year: 2026,
            limitAmount: Money.fromPaisa(1200000),
          ),
        );

        // Explicitly close all opened boxes and Hive subsystem
        await Hive.close();
      }

      // -----------------------------------------------------------------------
      // Session 2: Fresh startup in identical directory with same key
      // -----------------------------------------------------------------------
      {
        Hive.init(tempDir.path);
        final freshCipher = HiveAesCipher(encryptionKey);

        final pBox = await Hive.openBox<String>('people_v1',
            encryptionCipher: freshCipher);
        final tBox = await Hive.openBox<String>('transactions_v1',
            encryptionCipher: freshCipher);
        final wBox = await Hive.openBox<String>('workspaces_v1',
            encryptionCipher: freshCipher);
        final eBox = await Hive.openBox<String>('shared_expenses_v1',
            encryptionCipher: freshCipher);
        final sBox = await Hive.openBox<String>('settlements_v1',
            encryptionCipher: freshCipher);
        final rBox = await Hive.openBox<String>('reminders_v1',
            encryptionCipher: freshCipher);
        final bBox = await Hive.openBox<String>('recurring_bills_v1',
            encryptionCipher: freshCipher);
        final bgBox = await Hive.openBox<String>('budgets_v1',
            encryptionCipher: freshCipher);

        final person = await HivePersonRepository(pBox).getById('cold-p1');
        expect(person, isNotNull);
        expect(person!.name, equals('Cold Start Person'));

        final tx = await HiveTransactionRepository(tBox).getById('cold-tx1');
        expect(tx, isNotNull);
        expect(tx!.description, equals('Cold Start Transaction'));
        expect(tx.amount.paisa, equals(750000));

        final ws = await HiveWorkspaceRepository(wBox).getById('cold-ws1');
        expect(ws, isNotNull);
        expect(ws!.name, equals('Cold Start Workspace'));

        final exp = (await HiveSharedExpenseRepository(eBox)
                .getAll(workspaceId: 'cold-ws1'))
            .single;
        expect(exp.description, equals('Cold Start Shared Expense'));
        expect(exp.totalAmount.paisa, equals(300000));

        final set = (await HiveSettlementRepository(sBox).getAll()).single;
        expect(set.amount.paisa, equals(150000));

        final rem = (await HiveReminderRepository(rBox).getAll()).single;
        expect(rem.recipientName, equals('Cold Reminder Recipient'));

        final bill =
            await HiveRecurringBillRepository(bBox).getById('cold-bill1');
        expect(bill, isNotNull);
        expect(bill!.title, equals('Cold Recurring Bill'));

        final budget = await HiveBudgetRepository(bgBox).getById('cold-bg1');
        expect(budget, isNotNull);
        expect(budget!.limitAmount.paisa, equals(1200000));
      }
    });

    test(
        '10. Plaintext leakage inspection: raw encrypted .hive files do not contain sensitive plaintext strings',
        () async {
      final pBox =
          await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
      final tBox = await Hive.openBox<String>('transactions_v1',
          encryptionCipher: cipher);
      final wBox =
          await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher);

      const secretPersonName = 'SecretWholesaleVendor_QasimAli';
      const secretTxDescription = 'ConfidentialGoldLoanMortgagePKR5000000';
      const secretWsDescription = 'PrivateSpecialEconomicLedger_2026';

      await HivePersonRepository(pBox).save(
        Person(id: 'sec-p1', name: secretPersonName),
      );
      await HiveTransactionRepository(tBox).save(
        LedgerTransaction(
          id: 'sec-tx1',
          workspaceId: 'sec-ws1',
          type: TransactionType.debtGiven,
          description: secretTxDescription,
          amount: Money.fromPaisa(500000000),
        ),
      );
      await HiveWorkspaceRepository(wBox).save(
        Workspace(
          id: 'sec-ws1',
          name: 'Classified Workspace',
          description: secretWsDescription,
        ),
      );

      // Flush writes to disk and close boxes
      await pBox.flush();
      await tBox.flush();
      await wBox.flush();
      await pBox.close();
      await tBox.close();
      await wBox.close();

      // Read raw binary files directly from disk
      final peopleFile = File('${tempDir.path}/people_v1.hive');
      final txFile = File('${tempDir.path}/transactions_v1.hive');
      final wsFile = File('${tempDir.path}/workspaces_v1.hive');

      expect(peopleFile.existsSync(), isTrue);
      expect(txFile.existsSync(), isTrue);
      expect(wsFile.existsSync(), isTrue);

      final peopleBytes = peopleFile.readAsBytesSync();
      final txBytes = txFile.readAsBytesSync();
      final wsBytes = wsFile.readAsBytesSync();

      final peopleStr = String.fromCharCodes(peopleBytes);
      final txStr = String.fromCharCodes(txBytes);
      final wsStr = String.fromCharCodes(wsBytes);

      // Verify plaintext strings are completely absent in the raw encrypted disk frames
      expect(
        peopleStr.contains(secretPersonName),
        isFalse,
        reason:
            'Sensitive person name must never appear as plaintext in raw people_v1.hive',
      );
      expect(
        txStr.contains(secretTxDescription),
        isFalse,
        reason:
            'Sensitive transaction description must never appear as plaintext in raw transactions_v1.hive',
      );
      expect(
        wsStr.contains(secretWsDescription),
        isFalse,
        reason:
            'Sensitive workspace description must never appear as plaintext in raw workspaces_v1.hive',
      );

      // Documentation note:
      // This test proves that representative sensitive strings are not stored in plaintext
      // anywhere in the raw binary Hive box files on disk, verifying that HiveAesCipher 256-bit AES
      // is actively encrypting disk frames. It does not prove formal cryptographic entropy.
    });
  });
}
