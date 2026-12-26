import '../core/domain/entities.dart';
import '../core/domain/money.dart';
import '../domain/repositories/repositories.dart';
import '../features/budgeting/budget_models.dart';
import '../features/reminders/reminder_model.dart';
import '../features/shared_expenses/shared_expense_models.dart';

class SeedData {
  static Future<void> load({
    required IPersonRepository people,
    required ITransactionRepository transactions,
    required IWorkspaceRepository workspaces,
    required ISharedExpenseRepository expenses,
    IReminderRepository? reminders,
    IRecurringBillRepository? recurringBills,
    IBudgetRepository? budgets,
  }) async {
    final existingPeople = await people.getAll();
    if (!existingPeople.any((p) => p.isDemo)) {
      final personal = Workspace(name: 'Personal', type: WorkspaceType.personal, color: '#178B72', isDemo: true);
      final flat = Workspace(name: 'Flatmates', type: WorkspaceType.household, color: '#E9A94B', isDemo: true);
      final rental = Workspace(name: 'Rental', type: WorkspaceType.rental, color: '#7586E8', isDemo: true);
      await Future.wait([workspaces.save(personal), workspaces.save(flat), workspaces.save(rental)]);
      final names = ['Ali Raza', 'Ahmed Khan', 'Sara Malik', 'Bilal Ahmed', 'Hassan'];
      final contacts = <String, Person>{};
      for (final name in names) { final p = Person(name: name, phone: '+92 300 555 ${1000 + names.indexOf(name)}', isDemo: true); contacts[name] = p; await people.save(p); }
      final now = DateTime.now();
      final rows = [
        LedgerTransaction(workspaceId: personal.id, type: TransactionType.debtGiven, description: 'Dinner — Ali will return', amount: Money.fromRupees(4500), date: now.subtract(const Duration(days: 1)), parties: [TransactionParty(personId: contacts['Ali Raza']!.id, role: PartyRole.recipient)], isDemo: true),
        LedgerTransaction(workspaceId: personal.id, type: TransactionType.repaymentReceived, description: 'Ahmed paid back', amount: Money.fromRupees(8000), date: now.subtract(const Duration(days: 2)), parties: [TransactionParty(personId: contacts['Ahmed Khan']!.id, role: PartyRole.payer)], isDemo: true),
        LedgerTransaction(workspaceId: rental.id, type: TransactionType.rentPayment, description: 'October rent — Sara Malik', amount: Money.fromRupees(35000), date: now.subtract(const Duration(days: 3)), parties: [TransactionParty(personId: contacts['Sara Malik']!.id, role: PartyRole.payer)], isDemo: true),
        LedgerTransaction(workspaceId: flat.id, type: TransactionType.expense, description: 'Electricity bill', amount: Money.fromRupees(12480), date: now.subtract(const Duration(days: 4)), category: 'Utilities', isDemo: true),
        LedgerTransaction(workspaceId: flat.id, type: TransactionType.debtReceived, description: 'Groceries split', amount: Money.fromRupees(2850), date: now.subtract(const Duration(days: 5)), parties: [TransactionParty(personId: contacts['Bilal Ahmed']!.id, role: PartyRole.payer)], isDemo: true),
      ];
      for (final t in rows) { await transactions.save(t); }
      final shares = Money.fromRupees(12480).allocate([1, 1, 1]);
      await expenses.save(SharedExpense(
        workspaceId: flat.id,
        description: 'Electricity bill split',
        totalAmount: Money.fromRupees(12480),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: contacts['Ali Raza']!.id,
            assignedShare: shares[0],
            actualContribution: Money.fromRupees(12480), // Ali paid upfront!
          ),
          ExpenseParticipant(
            personId: contacts['Ahmed Khan']!.id,
            assignedShare: shares[1],
            actualContribution: Money.fromPaisa(0),
          ),
          ExpenseParticipant(
            personId: contacts['Bilal Ahmed']!.id,
            assignedShare: shares[2],
            actualContribution: Money.fromPaisa(0),
          ),
        ],
        isDemo: true,
      ));

      if (recurringBills != null) {
        final rentShares = Money.fromRupees(45000).allocate([1, 1, 1]);
        await recurringBills.save(RecurringBill(
          workspaceId: flat.id,
          title: 'Apartment 402 Monthly Rent',
          category: RecurringCategory.rent,
          totalAmount: Money.fromRupees(45000),
          dueDay: 5,
          nextDueDate: DateTime(now.year, now.month, 5).isBefore(now)
              ? DateTime(now.year, now.month + 1, 5)
              : DateTime(now.year, now.month, 5),
          notes: 'Payable to Landlord Chaudhry Sahib via Raast',
          members: [
            RecurringBillMember(
              personId: contacts['Ali Raza']!.id,
              shareAmount: rentShares[0],
              isPaid: true,
              paidDate: now.subtract(const Duration(days: 1)),
              paymentMethod: PaymentMethod.bankTransfer,
              referenceNote: 'Paid via Raast',
            ),
            RecurringBillMember(
              personId: contacts['Ahmed Khan']!.id,
              shareAmount: rentShares[1],
              isPaid: true,
              paidDate: now.subtract(const Duration(days: 2)),
              paymentMethod: PaymentMethod.cash,
              referenceNote: 'Handed cash',
            ),
            RecurringBillMember(
              personId: contacts['Bilal Ahmed']!.id,
              shareAmount: rentShares[2],
              isPaid: false,
              referenceNote: 'Pending transfer',
            ),
          ],
          isDemo: true,
        ));

        final netShares = Money.fromRupees(3900).allocate([1, 1, 1]);
        await recurringBills.save(RecurringBill(
          workspaceId: flat.id,
          title: 'StormFiber 50Mbps Fiber Net',
          category: RecurringCategory.internet,
          totalAmount: Money.fromRupees(3900),
          dueDay: 15,
          nextDueDate: DateTime(now.year, now.month, 15).isBefore(now)
              ? DateTime(now.year, now.month + 1, 15)
              : DateTime(now.year, now.month, 15),
          notes: 'Account ID: SF-994821',
          members: [
            RecurringBillMember(
              personId: contacts['Ali Raza']!.id,
              shareAmount: netShares[0],
              isPaid: true,
              paidDate: now.subtract(const Duration(days: 3)),
              paymentMethod: PaymentMethod.mobileWallet,
            ),
            RecurringBillMember(
              personId: contacts['Ahmed Khan']!.id,
              shareAmount: netShares[1],
              isPaid: true,
              paidDate: now.subtract(const Duration(days: 2)),
              paymentMethod: PaymentMethod.mobileWallet,
            ),
            RecurringBillMember(
              personId: contacts['Bilal Ahmed']!.id,
              shareAmount: netShares[2],
              isPaid: true,
              paidDate: now.subtract(const Duration(days: 1)),
              paymentMethod: PaymentMethod.cash,
            ),
          ],
          isDemo: true,
        ));
      }
    }

    if (reminders != null && (await reminders.getAll()).isEmpty) {
      final now = DateTime.now();
      await reminders.save(ScheduledReminder(
        recipientName: 'Ali Raza',
        recipientPhone: '+92 300 555 1000',
        amount: Money.fromRupees(4200),
        reason: 'Dinner — Ali will return',
        scheduledDate: now.subtract(const Duration(minutes: 5)),
        intervalLabel: '3 Days',
        referenceId: 'UB-7A75',
        status: ReminderStatus.scheduled,
      ));
    }

    if (budgets != null && (await budgets.getAll()).isEmpty) {
      final now = DateTime.now();
      final allWs = await workspaces.getAll();
      final flatWs = allWs.where((w) => w.type == WorkspaceType.household).firstOrNull;
      final personalWs = allWs.where((w) => w.type == WorkspaceType.personal).firstOrNull;

      final sampleBudgets = [
        if (flatWs != null) ...[
          CategoryBudget(
            workspaceId: flatWs.id,
            category: 'Utilities',
            month: now.month,
            year: now.year,
            limitAmount: Money.fromRupees(20000),
            alertThreshold: 0.8,
            isDemo: true,
          ),
          CategoryBudget(
            workspaceId: flatWs.id,
            category: 'Groceries',
            month: now.month,
            year: now.year,
            limitAmount: Money.fromRupees(25000),
            alertThreshold: 0.8,
            isDemo: true,
          ),
          CategoryBudget(
            workspaceId: flatWs.id,
            category: 'Rent',
            month: now.month,
            year: now.year,
            limitAmount: Money.fromRupees(45000),
            alertThreshold: 0.9,
            isDemo: true,
          ),
          CategoryBudget(
            workspaceId: flatWs.id,
            category: 'Internet & Wi-Fi',
            month: now.month,
            year: now.year,
            limitAmount: Money.fromRupees(5000),
            alertThreshold: 0.85,
            isDemo: true,
          ),
          CategoryBudget(
            workspaceId: flatWs.id,
            category: 'Flat Maintenance',
            month: now.month,
            year: now.year,
            limitAmount: Money.fromRupees(8000),
            alertThreshold: 0.75,
            isDemo: true,
          ),
        ],
        if (personalWs != null) ...[
          CategoryBudget(
            workspaceId: personalWs.id,
            category: 'Dining & Food',
            month: now.month,
            year: now.year,
            limitAmount: Money.fromRupees(12000),
            alertThreshold: 0.8,
            isDemo: true,
          ),
          CategoryBudget(
            workspaceId: personalWs.id,
            category: 'Fuel & Transport',
            month: now.month,
            year: now.year,
            limitAmount: Money.fromRupees(15000),
            alertThreshold: 0.8,
            isDemo: true,
          ),
        ],
      ];

      for (final b in sampleBudgets) {
        await budgets.save(b);
      }
    }
  }

  static Future<void> reset({
    required IPersonRepository people,
    required ITransactionRepository transactions,
    required IWorkspaceRepository workspaces,
    required ISharedExpenseRepository expenses,
    ISettlementRepository? settlements,
    IReminderRepository? reminders,
    IRecurringBillRepository? recurringBills,
    IBudgetRepository? budgets,
  }) async {
    for (final p in await people.getAll()) { await people.delete(p.id); }
    for (final t in await transactions.getAll()) { await transactions.delete(t.id); }
    for (final w in await workspaces.getAll()) { await workspaces.delete(w.id); }
    for (final e in await expenses.getAll()) { await expenses.delete(e.id); }
    if (settlements != null) {
      for (final s in await settlements.getAll()) { await settlements.delete(s.id); }
    }
    if (reminders != null) {
      for (final r in await reminders.getAll()) { await reminders.delete(r.id); }
    }
    if (recurringBills != null) {
      for (final b in await recurringBills.getAll()) { await recurringBills.delete(b.id); }
    }
    if (budgets != null) {
      for (final bg in await budgets.getAll()) { await budgets.delete(bg.id); }
    }
    await load(
      people: people,
      transactions: transactions,
      workspaces: workspaces,
      expenses: expenses,
      reminders: reminders,
      recurringBills: recurringBills,
      budgets: budgets,
    );
  }
}

