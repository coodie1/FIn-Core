import '../core/domain/entities.dart';
import '../core/domain/money.dart';
import '../domain/repositories/repositories.dart';
import '../features/reminders/reminder_model.dart';

class SeedData {
  static Future<void> load({
    required IPersonRepository people,
    required ITransactionRepository transactions,
    required IWorkspaceRepository workspaces,
    required ISharedExpenseRepository expenses,
    IReminderRepository? reminders,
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
      await expenses.save(SharedExpense(workspaceId: flat.id, description: 'Electricity bill split', totalAmount: Money.fromRupees(12480), splitMethod: SplitMethod.equal, participants: [contacts['Ali Raza']!, contacts['Ahmed Khan']!, contacts['Bilal Ahmed']!].asMap().entries.map((e) => ExpenseParticipant(personId: e.value.id, assignedShare: shares[e.key], actualContribution: Money.fromPaisa(0))).toList(), isDemo: true));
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
  }

  static Future<void> reset({
    required IPersonRepository people,
    required ITransactionRepository transactions,
    required IWorkspaceRepository workspaces,
    required ISharedExpenseRepository expenses,
    IReminderRepository? reminders,
  }) async {
    for (final p in await people.getAll()) { await people.delete(p.id); }
    for (final t in await transactions.getAll()) { await transactions.delete(t.id); }
    for (final w in await workspaces.getAll()) { await workspaces.delete(w.id); }
    for (final e in await expenses.getAll()) { await expenses.delete(e.id); }
    if (reminders != null) {
      for (final r in await reminders.getAll()) { await reminders.delete(r.id); }
    }
    await load(people: people, transactions: transactions, workspaces: workspaces, expenses: expenses, reminders: reminders);
  }
}
