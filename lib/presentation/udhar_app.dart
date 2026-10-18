// ignore_for_file: curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/domain/entities.dart';
import '../core/domain/money.dart';
import '../data/seed_data.dart';
import '../data/services/data_migration_service.dart';
import '../data/services/settlement_service.dart';
import '../domain/repositories/repositories.dart';
import '../features/nlp/rule_based_parser.dart';
import '../features/nlp/draft_transaction.dart';
import '../features/nlp/llm_gateway.dart';
import '../features/nlp/multi_payer_split.dart';
import '../features/reminders/reminder_service.dart';
import '../features/reminders/reminder_model.dart';
import '../features/reminders/reminder_gateway.dart';

class UdharApp extends StatefulWidget {
  const UdharApp({super.key});

  @override
  State<UdharApp> createState() => _UdharAppState();
}

class _UdharAppState extends State<UdharApp> {
  int _selectedNav = 0;
  String _activeWorkspaceName = 'All workspaces';
  final _inputController = TextEditingController();
  final _parser = RuleBasedParser();

  DraftTransaction? _draft;
  String? _selectedPersonName;
  Money? _overrideAmount;
  NlpIntent? _overrideIntent;
  bool _saving = false;
  bool _resetting = false;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _onInputChanged(String text) async {
    final parsed = text.trim().isEmpty ? null : _parser.parse(text);
    setState(() {
      if (parsed == null) {
        _draft = null;
        _selectedPersonName = null;
        _overrideAmount = null;
        _overrideIntent = null;
      } else {
        _draft = parsed;
        _selectedPersonName = _draft?.personName;
        _overrideAmount = _draft?.amount;
        _overrideIntent = _draft?.intent;
      }
    });
    if (parsed == null || parsed.confidence >= 0.6 || !mounted) return;
    final gateway = context.read<ILlmGateway>();
    try {
      final workspaces = await context.read<IWorkspaceRepository>().getAll();
      final activeId = workspaces
          .where((workspace) => workspace.name == _activeWorkspaceName)
          .firstOrNull
          ?.id;
      final suggestion =
          await gateway.parseComplexPrompt(text, activeWorkspaceId: activeId);
      if (!mounted || _inputController.text.trim() != text.trim()) return;
      if (suggestion != null) {
        setState(() {
          _draft = suggestion;
          _selectedPersonName = suggestion.personName;
          _overrideAmount = suggestion.amount;
          _overrideIntent = suggestion.intent;
        });
      }
    } catch (_) {
      // Keep the deterministic draft visible if the remote proxy is unavailable.
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 940;
    final txRepo = context.read<ITransactionRepository>();
    final personRepo = context.read<IPersonRepository>();
    final wsRepo = context.read<IWorkspaceRepository>();
    final expRepo = context.read<ISharedExpenseRepository>();
    final remRepo = context.read<IReminderRepository>();

    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (wide) _buildSidebar(context),
            Expanded(
              child: FutureBuilder<List<dynamic>>(
                future: Future.wait([
                  txRepo.getAll(),
                  personRepo.getAll(),
                  wsRepo.getAll(),
                  expRepo.getAll(),
                  remRepo.getAll(),
                ]),
                builder: (context, snapshot) {
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final allTransactions =
                      snapshot.data![0] as List<LedgerTransaction>;
                  final people = snapshot.data![1] as List<Person>;
                  final workspaces = snapshot.data![2] as List<Workspace>;
                  final sharedExpenses =
                      snapshot.data![3] as List<SharedExpense>;
                  final reminders =
                      snapshot.data![4] as List<ScheduledReminder>;

                  final filteredTransactions =
                      _activeWorkspaceName == 'All workspaces'
                          ? allTransactions
                          : allTransactions.where((t) {
                              return workspaces.any((w) =>
                                  w.id == t.workspaceId &&
                                  w.name == _activeWorkspaceName);
                            }).toList();

                  return Column(
                    children: [
                      _buildTopBar(context, wide, workspaces),
                      Expanded(
                        child: _buildMainContent(
                          context,
                          wide,
                          filteredTransactions,
                          people,
                          workspaces,
                          sharedExpenses,
                          reminders,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _selectedNav,
              onDestinationSelected: (v) => setState(() => _selectedNav = v),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.space_dashboard_outlined),
                  selectedIcon: Icon(Icons.space_dashboard_rounded),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.people_outline),
                  selectedIcon: Icon(Icons.people_rounded),
                  label: 'People',
                ),
                NavigationDestination(
                  icon: Icon(Icons.call_split_outlined),
                  selectedIcon: Icon(Icons.call_split_rounded),
                  label: 'Splits',
                ),
                NavigationDestination(
                  icon: Icon(Icons.grid_view_outlined),
                  selectedIcon: Icon(Icons.grid_view_rounded),
                  label: 'Spaces',
                ),
              ],
            ),
    );
  }

  Widget _buildSidebar(BuildContext context) {
    return Container(
      width: 220,
      padding: const EdgeInsets.fromLTRB(18, 20, 14, 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: Color(0xFFE9EDE8))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildBrand(),
          const SizedBox(height: 32),
          _buildNavItem(Icons.space_dashboard_outlined, 'Overview', 0),
          _buildNavItem(Icons.people_outline, 'People & ledgers', 1),
          _buildNavItem(Icons.call_split_outlined, 'Shared expenses', 2),
          _buildNavItem(Icons.grid_view_rounded, 'Workspaces', 3),
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F7F5),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE1EBE6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.shield_outlined,
                        size: 14, color: Color(0xFF18765E)),
                    SizedBox(width: 6),
                    Text(
                      'LOCAL PROTOTYPE',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: Color(0xFF18765E),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Records are stored locally in your browser IndexedDB. No cloud sync.',
                  style: TextStyle(
                      fontSize: 10, color: Color(0xFF6B7B74), height: 1.3),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _resetting ? null : _confirmResetData,
                  icon: const Icon(Icons.refresh, size: 13),
                  label: Text(_resetting ? 'Resetting…' : 'Reset sample data',
                      style: const TextStyle(fontSize: 10)),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF8B5E34),
                  ),
                ),
                TextButton.icon(
                  onPressed: _exportBackup,
                  icon: const Icon(Icons.download_outlined, size: 13),
                  label: const Text('Export backup',
                      style: TextStyle(fontSize: 10)),
                  style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact),
                ),
                TextButton.icon(
                  onPressed: _importBackup,
                  icon: const Icon(Icons.upload_file_outlined, size: 13),
                  label: const Text('Import backup',
                      style: TextStyle(fontSize: 10)),
                  style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrand() {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: const Color(0xFF18765E),
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF18765E).withValues(alpha: 0.25),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: const Icon(Icons.account_balance_wallet_rounded,
              color: Colors.white, size: 20),
        ),
        const SizedBox(width: 10),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('udharbook',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6)),
            Text('MONEY, CLEARLY.',
                style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.3,
                    color: Color(0xFF87928D))),
          ],
        ),
      ],
    );
  }

  Widget _buildNavItem(IconData icon, String text, int index) {
    final isSelected = _selectedNav == index;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          selected: isSelected,
          selectedTileColor: const Color(0xFFEAF4EF),
          leading: Icon(
            icon,
            size: 19,
            color: isSelected ? const Color(0xFF18765E) : const Color(0xFF788780),
          ),
          title: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color:
                  isSelected ? const Color(0xFF18765E) : const Color(0xFF33413E),
            ),
          ),
          onTap: () => setState(() => _selectedNav = index),
        ),
      ),
    );
  }

  Widget _buildTopBar(
      BuildContext context, bool wide, List<Workspace> workspaces) {
    final names = ['All workspaces', ...workspaces.map((w) => w.name)];
    final value = names.contains(_activeWorkspaceName)
        ? _activeWorkspaceName
        : 'All workspaces';

    return Padding(
      padding: EdgeInsets.fromLTRB(
          wide ? 28 : 16, wide ? 16 : 12, wide ? 32 : 16, 12),
      child: Row(
        children: [
          if (!wide) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: const Color(0xFF18765E),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.account_balance_wallet_rounded,
                  color: Colors.white, size: 18),
            ),
            const SizedBox(width: 8),
            const Text('udharbook',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5)),
            const Spacer(),
          ] else ...[
            Text(_todayLabel(),
                style: const TextStyle(
                    color: Color(0xFF7A8982),
                    fontSize: 13,
                    fontWeight: FontWeight.w500)),
            const Spacer(),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8E1)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: value,
                isDense: true,
                items: names.map((x) {
                  return DropdownMenuItem(
                    value: x,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.grid_view_rounded,
                            size: 13, color: Color(0xFF18765E)),
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints:
                              BoxConstraints(maxWidth: wide ? 140 : 85),
                          child: Text(
                            x,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
                onChanged: (v) => setState(
                    () => _activeWorkspaceName = v ?? 'All workspaces'),
              ),
            ),
          ),
          if (wide) ...[
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Reset sample data',
              icon: const Icon(Icons.restart_alt_rounded,
                  size: 20, color: Color(0xFF788780)),
              onPressed: _confirmResetData,
            ),
          ],
          PopupMenuButton<String>(
            tooltip: 'Settings & data',
            icon: const Icon(Icons.settings_outlined,
                size: 20, color: Color(0xFF788780)),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onSelected: (action) {
              if (action == 'export') _exportBackup();
              if (action == 'import') _importBackup();
              if (action == 'reset') _confirmResetData();
            },
            itemBuilder: (context) => [
              if (!wide)
                const PopupMenuItem(
                    value: 'reset', child: Text('Reset sample data')),
              const PopupMenuItem(value: 'export', child: Text('Export backup')),
              const PopupMenuItem(value: 'import', child: Text('Import backup')),
            ],
          ),
          const SizedBox(width: 6),
          const CircleAvatar(
            radius: 14,
            backgroundColor: Color(0xFFE5EEE8),
            child: Text('U',
                style: TextStyle(
                    color: Color(0xFF18765E),
                    fontWeight: FontWeight.bold,
                    fontSize: 11)),
          ),
        ],
      ),
    );
  }

  String _todayLabel() {
    final d = DateTime.now();
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday'
    ];
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ];
    return '${days[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';
  }

  Widget _buildMainContent(
    BuildContext context,
    bool wide,
    List<LedgerTransaction> transactions,
    List<Person> people,
    List<Workspace> workspaces,
    List<SharedExpense> sharedExpenses,
    List<ScheduledReminder> reminders,
  ) {
    if (_selectedNav == 1) {
      return _buildPeoplePage(context, people, transactions, wide);
    }
    if (_selectedNav == 2) {
      return _buildExpensesPage(
          context, transactions, people, workspaces, sharedExpenses, wide);
    }
    if (_selectedNav == 3) {
      return _buildWorkspacePage(context, workspaces, wide);
    }

    return _buildDashboardPage(
      context,
      wide,
      transactions,
      people,
      workspaces,
      reminders,
    );
  }

  Widget _buildDashboardPage(
    BuildContext context,
    bool wide,
    List<LedgerTransaction> transactions,
    List<Person> people,
    List<Workspace> workspaces,
    List<ScheduledReminder> reminders,
  ) {

    final receivable = transactions
        .where((t) => [
              TransactionType.debtGiven,
              TransactionType.repaymentReceived
            ].contains(t.type))
        .fold(
            0,
            (sum, t) =>
                sum +
                (t.type == TransactionType.debtGiven
                    ? t.amount.paisa
                    : -t.amount.paisa));

    final payable = transactions
        .where((t) => [
              TransactionType.debtReceived,
              TransactionType.repaymentGiven
            ].contains(t.type))
        .fold(
            0,
            (sum, t) =>
                sum +
                (t.type == TransactionType.debtReceived
                    ? t.amount.paisa
                    : -t.amount.paisa));

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 4, wide ? 32 : 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Good afternoon, Umair',
                        style: TextStyle(
                            fontSize: wide ? 26 : 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.7)),
                    const SizedBox(height: 4),
                    const Text(
                        'Keep every debt, payment, and split in clear view.',
                        style:
                            TextStyle(color: Color(0xFF7A8982), fontSize: 13)),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _showAddPersonDialog(context),
                icon: const Icon(Icons.person_add_alt_1, size: 16),
                label: const Text('Add person'),
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildDueRemindersBanner(context, reminders),
          _buildHero(),
          const SizedBox(height: 16),
          _buildMetrics(receivable, payable, transactions, people.length),
          const SizedBox(height: 22),
          _buildQuickAddCard(context, people, workspaces),
          const SizedBox(height: 26),
          Row(
            children: [
              const Expanded(
                  child: Text('Recent activity',
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800))),
              TextButton(
                onPressed: () => setState(() => _selectedNav = 1),
                child: const Text('View ledger'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (transactions.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              alignment: Alignment.center,
              child: const Text('No transactions recorded for this workspace.',
                  style: TextStyle(color: Color(0xFF85918B))),
            )
          else
            ...transactions
                .take(6)
                .map((t) => _buildTransactionTile(t, people)),
          const SizedBox(height: 24),
          Row(
            children: [
              const Expanded(
                  child: Text('Your spaces',
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800))),
              TextButton(
                onPressed: () => setState(() => _selectedNav = 3),
                child: const Text('Manage spaces'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: workspaces.map(_buildWorkspaceCard).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildHero() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF134E41), Color(0xFF18765E), Color(0xFF289476)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF18765E).withValues(alpha: 0.22),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -20,
            top: -30,
            child: Icon(
              Icons.account_balance_wallet_outlined,
              size: 160,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded,
                      color: Color(0xFFF9D48F), size: 16),
                  const SizedBox(width: 8),
                  Text(
                    'FINANCIAL CLARITY',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Text(
                'Every rupee accounted for.\nExact paisa precision.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  height: 1.25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _buildHeroButton('Record money', Icons.add_rounded, () {
                    _inputController.text = 'Gave Ali 5k for dinner';
                    _onInputChanged(_inputController.text);
                  }),
                  _buildHeroButton('Split a bill', Icons.call_split_rounded,
                      () {
                    setState(() => _selectedNav = 2);
                  }),
                  _buildHeroButton('Rental receipt', Icons.home_work_outlined,
                      () {
                    _inputController.text = 'Ahmed paid 35k rent';
                    _onInputChanged(_inputController.text);
                  }),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeroButton(String label, IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _buildMetrics(int receivable, int payable,
      List<LedgerTransaction> transactions, int peopleCount) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        return GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: compact ? 2 : 4,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: compact ? 1.6 : 1.5,
          children: [
            _buildMetricCard(
                'You will get',
                Money.fromPaisa(receivable).formatted,
                Icons.south_west_rounded,
                const Color(0xFF18805E)),
            _buildMetricCard(
                'You will give',
                Money.fromPaisa(payable).formatted,
                Icons.north_east_rounded,
                const Color(0xFFE28E3A)),
            _buildMetricCard('Active contacts', '$peopleCount people',
                Icons.people_alt_outlined, const Color(0xFF5B6FD1)),
            _buildMetricCard('Transactions', '${transactions.length} entries',
                Icons.receipt_long_outlined, const Color(0xFF388BAE)),
          ],
        );
      },
    );
  }

  Widget _buildMetricCard(
      String title, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE8ECE6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const Spacer(),
          Text(title,
              style: const TextStyle(fontSize: 11, color: Color(0xFF85918B))),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.3),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildQuickAddCard(
      BuildContext context, List<Person> people, List<Workspace> workspaces) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF4EF),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFD5E8DD)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.auto_awesome,
                    color: Color(0xFF18765E), size: 18),
              ),
              const SizedBox(width: 10),
              const Text('Smart Assistant',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF18765E).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'DRAFT FIRST',
                  style: TextStyle(
                      fontSize: 9,
                      color: Color(0xFF18765E),
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _inputController,
            onChanged: _onInputChanged,
            decoration: InputDecoration(
              hintText:
                  'e.g. “Gave Ali 5k for dinner” or “Received 25000 rent from Sara”',
              hintStyle:
                  const TextStyle(color: Color(0xFF919E97), fontSize: 13),
              prefixIcon:
                  const Icon(Icons.edit_note_rounded, color: Color(0xFF7A8D83)),
              suffixIcon: IconButton(
                icon: const Icon(Icons.send_rounded,
                    color: Colors.white, size: 18),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF18765E),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () => _onInputChanged(_inputController.text),
              ),
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
            ),
          ),
          if (_draft != null) ...[
            const SizedBox(height: 14),
            _buildInteractiveDraftCard(context, people, workspaces),
          ],
        ],
      ),
    );
  }

  Widget _buildInteractiveDraftCard(
      BuildContext context, List<Person> people, List<Workspace> workspaces) {
    final d = _draft!;
    if (d.multiPayerSplit != null) {
      return _buildMultiPayerSplitCard(context, d, people, workspaces);
    }
    final effectiveAmount = _overrideAmount ?? d.amount;
    final effectivePersonName = _selectedPersonName ?? d.personName;
    final effectiveIntent = _overrideIntent ?? d.intent;

    final matchedPerson = people
        .where((p) =>
            p.name.toLowerCase() == (effectivePersonName ?? '').toLowerCase())
        .firstOrNull;
    final isComplete = effectiveAmount != null &&
        (effectiveIntent == NlpIntent.sharedExpense ||
            effectiveIntent == NlpIntent.expense ||
            effectivePersonName != null);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFDFE7E2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.fact_check_outlined,
                  color: Color(0xFF18765E), size: 18),
              const SizedBox(width: 8),
              const Text('Draft Transaction Review',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              const Spacer(),
              if (effectiveAmount != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF5EE),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    effectiveAmount.formatted,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF18765E),
                        fontSize: 13),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            d.description?.isEmpty == true
                ? d.rawText
                : d.description ?? d.rawText,
            style: const TextStyle(fontSize: 12, color: Color(0xFF5E6D66)),
          ),
          const Divider(height: 20),

          // Interactive Clarification Controls
          const Text(
            'Interactive Clarifications',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF7A8D83)),
          ),
          const SizedBox(height: 8),

          // Clarification 1: Person Selection
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Contact: ',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ...people.map((p) {
                        final selected = effectivePersonName?.toLowerCase() ==
                            p.name.toLowerCase();
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(p.name,
                                style: const TextStyle(fontSize: 11)),
                            selected: selected,
                            selectedColor: const Color(0xFFD6EDE0),
                            onSelected: (val) {
                              setState(() {
                                _selectedPersonName = val ? p.name : null;
                              });
                            },
                          ),
                        );
                      }),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 14),
                        label:
                            const Text('New', style: TextStyle(fontSize: 11)),
                        onPressed: () async {
                          final personRepo = context.read<IPersonRepository>();
                          final name =
                              await _promptString(context, 'Add contact name');
                          if (name != null && name.isNotEmpty) {
                            final newPerson = Person(name: name);
                            await personRepo.save(newPerson);
                            if (mounted) {
                              setState(() => _selectedPersonName = name);
                            }
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Clarification 2: Quick Amount
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Amount: ',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ...[500, 1000, 2500, 5000, 10000, 25000].map((rupees) {
                        final selected = effectiveAmount?.rupees == rupees;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text('Rs $rupees',
                                style: const TextStyle(fontSize: 11)),
                            selected: selected,
                            selectedColor: const Color(0xFFD6EDE0),
                            onSelected: (val) {
                              setState(() {
                                _overrideAmount =
                                    val ? Money.fromRupees(rupees) : null;
                              });
                            },
                          ),
                        );
                      }),
                      if (effectiveAmount != null &&
                          ![500, 1000, 2500, 5000, 10000, 25000]
                              .contains(effectiveAmount.rupees))
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(effectiveAmount.formatted,
                                style: const TextStyle(fontSize: 11)),
                            selected: true,
                            selectedColor: const Color(0xFFD6EDE0),
                            onSelected: (_) {},
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 14),
                        label: const Text('Custom...',
                            style: TextStyle(fontSize: 11)),
                        onPressed: () async {
                          final rupees = await _promptNumber(
                            context,
                            'Enter amount in Rupees',
                            min: 1,
                            prefix: 'Rs ',
                          );
                          if (rupees != null && rupees > 0) {
                            setState(() {
                              _overrideAmount = Money.fromRupees(rupees);
                            });
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Clarification 3: Intent
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Intent: ',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      NlpIntent.gaveMoney,
                      NlpIntent.gotMoney,
                      NlpIntent.sharedExpense,
                      NlpIntent.rentCollection,
                      NlpIntent.expense,
                    ].map((intent) {
                      final selected = effectiveIntent == intent;
                      final label = switch (intent) {
                        NlpIntent.gaveMoney => 'Gave Money',
                        NlpIntent.gotMoney => 'Received Money',
                        NlpIntent.sharedExpense => 'Split Bill',
                        NlpIntent.rentCollection => 'Rent',
                        NlpIntent.expense => 'Personal Expense',
                        _ => 'Other',
                      };
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label:
                              Text(label, style: const TextStyle(fontSize: 11)),
                          selected: selected,
                          selectedColor: const Color(0xFFD6EDE0),
                          onSelected: (val) {
                            setState(() {
                              _overrideIntent = val ? intent : null;
                            });
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: Text(
                  isComplete
                      ? 'Ready to confirm. Will be saved to local ledger.'
                      : 'Select missing details to complete draft.',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isComplete
                        ? const Color(0xFF18765E)
                        : const Color(0xFFB5702A),
                  ),
                ),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.check, size: 16),
                label: Text(_saving ? 'Saving…' : 'Confirm & Save'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF18765E),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: isComplete && !_saving
                    ? () => _saveDraftTransaction(
                          d,
                          effectiveAmount,
                          effectiveIntent,
                          matchedPerson,
                          workspaces,
                        )
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMultiPayerSplitCard(
    BuildContext context,
    DraftTransaction draft,
    List<Person> people,
    List<Workspace> workspaces,
  ) {
    final split = draft.multiPayerSplit!;
    final result = split.calculateSettlement();
    final remainingGap = split.remainingUnaccounted;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFDFE7E2)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF18765E).withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF5EE),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.calculate_outlined,
                    color: Color(0xFF18765E), size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Shared ${split.title} Breakdown',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                    Text(
                      'Total bill: ${split.totalAmount.formatted}',
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF7A8D83)),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF5EE),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  split.totalAmount.formatted,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF18765E),
                      fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Contributions Summary
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF7FAF8),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE5EDE8)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Recorded Contributions:',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF7A8D83))),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: split.contributions.entries.map((e) {
                    final isUser = e.key == 'You';
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 9,
                          backgroundColor: isUser
                              ? const Color(0xFF18765E)
                              : const Color(0xFFE5EEE8),
                          child: Text(
                            isUser ? 'Y' : e.key[0].toUpperCase(),
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: isUser
                                  ? Colors.white
                                  : const Color(0xFF18765E),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${e.key}: ${e.value.formatted}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                isUser ? FontWeight.w800 : FontWeight.w600,
                            color: isUser
                                ? const Color(0xFF18765E)
                                : const Color(0xFF33413E),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
                if (remainingGap.paisa > 0) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 14, color: Color(0xFFB5702A)),
                      const SizedBox(width: 6),
                      Text(
                        'Unaccounted gap: ${remainingGap.formatted} (Total paid: ${split.totalPaid.formatted} of ${split.totalAmount.formatted})',
                        style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFFB5702A),
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Clarification 1: Participant Count
          Row(
            children: [
              const Text('Number of people sharing: ',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              const Spacer(),
              if (split.participantCount == null)
                const Text('Required to calculate',
                    style: TextStyle(
                        fontSize: 10,
                        color: Color(0xFFB5702A),
                        fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ...[2, 3, 4, 5, 6].map((count) {
                  final isSelected = split.participantCount == count;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('$count People',
                          style: const TextStyle(fontSize: 12)),
                      selected: isSelected,
                      selectedColor: const Color(0xFFD6EDE0),
                      onSelected: (val) {
                        final updated = split.copyWith(
                            participantCount: val ? count : null);
                        _updateMultiSplit(draft, updated);
                      },
                    ),
                  );
                }),
                if (split.participantCount != null &&
                    split.participantCount! > 6)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('${split.participantCount} People',
                          style: const TextStyle(fontSize: 12)),
                      selected: true,
                      selectedColor: const Color(0xFFD6EDE0),
                      onSelected: (_) {},
                    ),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 14),
                  label:
                      const Text('Custom...', style: TextStyle(fontSize: 12)),
                  onPressed: () async {
                    final custom = await _promptNumber(
                      context,
                      'Number of people sharing',
                      min: 2,
                      hintText: 'e.g. 7, 8, 12',
                    );
                    if (custom != null && custom >= 2) {
                      final updated =
                          split.copyWith(participantCount: custom);
                      _updateMultiSplit(draft, updated);
                    }
                  },
                ),
              ],
            ),
          ),

          // Clarification 2: If there is an unaccounted gap, show quick assign chips
          if (remainingGap.paisa > 0) ...[
            const SizedBox(height: 12),
            Text(
              'Who covered the remaining ${remainingGap.formatted}?',
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ActionChip(
                  label: Text('You (+${remainingGap.formatted})',
                      style: const TextStyle(fontSize: 11)),
                  onPressed: () {
                    final curr =
                        split.contributions['You'] ?? Money.fromPaisa(0);
                    final updatedContr =
                        Map<String, Money>.from(split.contributions);
                    updatedContr['You'] = curr + remainingGap;
                    _updateMultiSplit(
                        draft, split.copyWith(contributions: updatedContr));
                  },
                ),
                ...split.contributions.keys
                    .where((k) => k != 'You')
                    .map((name) {
                  return ActionChip(
                    label: Text('$name (+${remainingGap.formatted})',
                        style: const TextStyle(fontSize: 11)),
                    onPressed: () {
                      final curr =
                          split.contributions[name] ?? Money.fromPaisa(0);
                      final updatedContr =
                          Map<String, Money>.from(split.contributions);
                      updatedContr[name] = curr + remainingGap;
                      _updateMultiSplit(
                          draft, split.copyWith(contributions: updatedContr));
                    },
                  );
                }),
                if (split.participantCount != null &&
                    split.participantCount! > split.contributions.length)
                  ActionChip(
                    label: Text('3rd Person (+${remainingGap.formatted})',
                        style: const TextStyle(fontSize: 11)),
                    onPressed: () {
                      final updatedContr =
                          Map<String, Money>.from(split.contributions);
                      updatedContr['Person 3'] = remainingGap;
                      _updateMultiSplit(
                          draft, split.copyWith(contributions: updatedContr));
                    },
                  ),
                ActionChip(
                  avatar: const Icon(Icons.person_add_alt_1, size: 14),
                  label: const Text('+ Other / Custom',
                      style: TextStyle(fontSize: 11)),
                  onPressed: () async {
                    final custom = await _showCustomContributorDialog(
                      context,
                      remainingGap: remainingGap,
                    );
                    if (custom != null &&
                        custom.name.isNotEmpty &&
                        custom.amount.paisa > 0) {
                      final updatedContr =
                          Map<String, Money>.from(split.contributions);
                      final curr =
                          updatedContr[custom.name] ?? Money.fromPaisa(0);
                      updatedContr[custom.name] = curr + custom.amount;
                      _updateMultiSplit(
                        draft,
                        split.copyWith(contributions: updatedContr),
                      );
                    }
                  },
                ),
              ],
            ),
          ],

          // Calculation & Settlement Answer Section
          if (result != null) ...[
            const Divider(height: 24),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: result.userIsOwed
                    ? const Color(0xFFEAF5EE)
                    : const Color(0xFFFFF6ED),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: result.userIsOwed
                      ? const Color(0xFFC5E5D3)
                      : const Color(0xFFF3DEC8),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        result.userIsOwed
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded,
                        color: result.userIsOwed
                            ? const Color(0xFF18765E)
                            : const Color(0xFFB5702A),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          result.userIsOwed
                              ? 'You overpaid: You need to pay Rs 0.00 and will get back ${result.userAbsoluteBalance.formatted}!'
                              : 'You need to pay: ${result.userAbsoluteBalance.formatted}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: result.userIsOwed
                                ? const Color(0xFF18765E)
                                : const Color(0xFFB5702A),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('Settlement instructions:',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF5E6D66))),
                  const SizedBox(height: 6),
                  if (result.transferInstructions.isEmpty)
                    const Text('Everyone is fully settled.',
                        style: TextStyle(fontSize: 12))
                  else
                    ...result.transferInstructions.map((transfer) {
                      final debtor = result.participants
                          .where((p) =>
                              !p.isSelf &&
                              p.owes &&
                              transfer.contains(p.name) &&
                              transfer.contains('to You'))
                          .firstOrNull;
                      final matched = debtor == null
                          ? null
                          : people
                              .where((p) =>
                                  p.name.toLowerCase() ==
                                  debtor.name.toLowerCase())
                              .firstOrNull;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.arrow_forward_rounded,
                                size: 14, color: Color(0xFF18765E)),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                transfer,
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF223832)),
                              ),
                            ),
                            if (debtor != null) ...[
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => _showScheduleReminderDialog(
                                  context,
                                  recipientName: debtor.name,
                                  amount: debtor.absoluteDifference,
                                  reason: '${split.title} share',
                                  phoneNumber: matched?.phone,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF3F7F5),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: const Color(0xFFD6EDE0)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.schedule_rounded,
                                          size: 11, color: Color(0xFF18765E)),
                                      SizedBox(width: 3),
                                      Text(
                                        'Schedule',
                                        style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF18765E)),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  _showReminderDialog(
                                    context,
                                    recipientName: debtor.name,
                                    amount: debtor.absoluteDifference,
                                    reason: '${split.title} share',
                                    phoneNumber: matched?.phone,
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEAF5EE),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: const Color(0xFFC5E5D3)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.chat_bubble_outline_rounded,
                                          size: 12, color: Color(0xFF25D366)),
                                      SizedBox(width: 4),
                                      Text(
                                        'Remind',
                                        style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF18765E)),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Participant Breakdown
            const Text('Participant breakdown:',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF7A8D83))),
            const SizedBox(height: 6),
            ...result.participants.map((p) {
              final isPositive = p.netBalance.paisa > 0;
              final isZero = p.netBalance.paisa == 0;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Text(
                      p.isSelf ? 'You' : p.name,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            p.isSelf ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '(Paid: ${p.amountPaid.formatted} • Share: ${p.fairShare.formatted})',
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF7A8D83)),
                    ),
                    const Spacer(),
                    Text(
                      isZero
                          ? 'Settled (Rs 0)'
                          : '${isPositive ? "+ gets back " : "− owes "}${p.absoluteDifference.formatted}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: isZero
                            ? const Color(0xFF7A8D83)
                            : isPositive
                                ? const Color(0xFF18765E)
                                : const Color(0xFFB5702A),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],

          const SizedBox(height: 16),
          Row(
            children: [
              TextButton(
                onPressed: () {
                  setState(() {
                    _draft = null;
                    _inputController.clear();
                  });
                },
                child: const Text('Cancel'),
              ),
              const Spacer(),
              FilledButton.icon(
                icon: const Icon(Icons.check, size: 16),
                label: Text(_saving ? 'Saving…' : 'Save Shared Bill & Debts'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF18765E),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: result != null && !_saving
                    ? () => _saveMultiPayerSplit(
                        result, split, people, workspaces)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _updateMultiSplit(DraftTransaction draft, MultiPayerSplit updated) {
    final missing = <String>[];
    if (updated.participantCount == null) {
      missing.add(
          'How many people shared the ${updated.title.toLowerCase()}?');
    }
    if (updated.remainingUnaccounted.paisa > 0) {
      missing.add(
          'Rs ${updated.remainingUnaccounted.rupees} is remaining on the Rs ${updated.totalAmount.rupees} bill. Who covered it?');
    }
    setState(() {
      _draft = DraftTransaction(
        rawText: draft.rawText,
        intent: draft.intent,
        amount: updated.totalAmount,
        description: updated.title,
        workspaceHint: draft.workspaceHint,
        date: draft.date,
        missingFields: missing,
        confidence: draft.confidence,
        multiPayerSplit: updated,
      );
    });
  }

  Future<void> _saveMultiPayerSplit(
    MultiPayerSplitResult result,
    MultiPayerSplit split,
    List<Person> people,
    List<Workspace> workspaces,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final pRepo = context.read<IPersonRepository>();
    final tRepo = context.read<ITransactionRepository>();
    final expRepo = context.read<ISharedExpenseRepository>();

    final ws = workspaces
            .where((w) => w.type == WorkspaceType.household)
            .firstOrNull ??
        workspaces.where((w) => w.name == _activeWorkspaceName).firstOrNull ??
        workspaces.firstOrNull;

    setState(() => _saving = true);
    try {
      // 1. Create or resolve contacts for other participants
      final participantMap = <String, Person>{};
      for (final p in result.participants.where((x) => !x.isSelf)) {
        var existing = people
            .where((e) => e.name.toLowerCase() == p.name.toLowerCase())
            .firstOrNull;
        if (existing == null) {
          existing = Person(name: p.name);
          await pRepo.save(existing);
        }
        participantMap[p.name] = existing;
      }

      // 2. Save SharedExpense record
      final participants = result.participants.map((p) {
        final personId = p.isSelf
            ? 'self-user'
            : (participantMap[p.name]?.id ?? 'unknown');
        return ExpenseParticipant(
          personId: personId,
          assignedShare: p.fairShare,
          actualContribution: p.amountPaid,
        );
      }).toList();

      final sharedExp = SharedExpense(
        workspaceId: ws?.id,
        description: split.title,
        totalAmount: split.totalAmount,
        splitMethod: SplitMethod.equal,
        participants: participants,
      );
      await expRepo.save(sharedExp);

      // 3. For any debtor owing You, record a debtGiven LedgerTransaction
      for (final p in result.participants.where((x) => !x.isSelf && x.owes)) {
        final person = participantMap[p.name]!;
        final tx = LedgerTransaction(
          workspaceId: ws?.id,
          type: TransactionType.debtGiven,
          description: '${split.title} share (paid ${p.amountPaid.formatted})',
          amount: p.absoluteDifference,
          parties: [
            TransactionParty(
              personId: person.id,
              role: PartyRole.recipient,
            ),
          ],
        );
        await tRepo.save(tx);
      }

      if (mounted) {
        setState(() {
          _draft = null;
          _inputController.clear();
        });
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Shared ${split.title} saved. Debts recorded for ${result.participants.where((x) => !x.isSelf && x.owes).map((x) => x.name).join(", ")}.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveDraftTransaction(
    DraftTransaction draft,
    Money amount,
    NlpIntent intent,
    Person? person,
    List<Workspace> workspaces,
  ) async {
    final ws =
        workspaces.where((w) => w.name == draft.workspaceHint).firstOrNull ??
            workspaces.where((w) => w.name == _activeWorkspaceName).firstOrNull;

    final type = switch (intent) {
      NlpIntent.gaveMoney || NlpIntent.debtOwed => TransactionType.debtGiven,
      NlpIntent.gotMoney => TransactionType.repaymentReceived,
      NlpIntent.sharedExpense => TransactionType.sharedExpense,
      NlpIntent.rentCollection => TransactionType.rentPayment,
      NlpIntent.expense => TransactionType.expense,
      _ => TransactionType.adjustment,
    };

    final tx = LedgerTransaction(
      workspaceId: ws?.id,
      type: type,
      description: draft.description?.isNotEmpty == true
          ? draft.description!
          : draft.rawText,
      amount: amount,
      date: draft.date,
      category: intent == NlpIntent.rentCollection
          ? 'Rent'
          : intent == NlpIntent.sharedExpense
              ? 'Shared Bill'
              : null,
      parties: person == null
          ? const []
          : [
              TransactionParty(
                personId: person.id,
                role: type == TransactionType.debtGiven
                    ? PartyRole.recipient
                    : PartyRole.payer,
              ),
            ],
    );

    final messenger = ScaffoldMessenger.of(context);
    final txRepo = context.read<ITransactionRepository>();
    setState(() => _saving = true);
    try {
      await txRepo.save(tx);
      if (mounted) {
        setState(() {
          _draft = null;
          _selectedPersonName = null;
          _overrideAmount = null;
          _overrideIntent = null;
          _inputController.clear();
        });
        messenger.showSnackBar(
          const SnackBar(
              content:
                  Text('Transaction confirmed and saved to local ledger.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildPeoplePage(
    BuildContext context,
    List<Person> people,
    List<LedgerTransaction> transactions,
    bool wide,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPageHeader(
          'People & ledgers',
          'Track open debts, repayments, and full contact transaction history.',
          action: OutlinedButton.icon(
            onPressed: () => _showAddPersonDialog(context),
            icon: const Icon(Icons.person_add_alt_1, size: 16),
            label: const Text('Add person'),
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 0, wide ? 32 : 16, 24),
            children: people.map((p) {
              final entries = transactions
                  .where((t) => t.parties.any((x) => x.personId == p.id))
                  .toList();
              final netPaisa = entries.fold<int>(
                  0,
                  (sum, t) =>
                      sum +
                      switch (t.type) {
                        TransactionType.debtGiven ||
                        TransactionType.repaymentGiven =>
                          t.amount.paisa,
                        TransactionType.repaymentReceived ||
                        TransactionType.debtReceived =>
                          -t.amount.paisa,
                        _ => 0,
                      });

              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ExpansionTile(
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFFEAF4EF),
                    child: Text(
                      p.name.isEmpty ? '?' : p.name[0].toUpperCase(),
                      style: const TextStyle(
                          color: Color(0xFF18765E),
                          fontWeight: FontWeight.w800),
                    ),
                  ),
                  title: Text(p.name,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${entries.length} entries • ${p.phone ?? 'No phone'}',
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFF7A8D83)),
                  ),
                  trailing: Text(
                    netPaisa == 0
                        ? 'Rs 0.00'
                        : '${netPaisa >= 0 ? '+' : '−'}${Money.fromPaisa(netPaisa.abs()).formatted}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: netPaisa >= 0
                          ? const Color(0xFF18805E)
                          : const Color(0xFFE18D34),
                    ),
                  ),
                  children: [
                    if (entries.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                            'No transactions recorded for this contact yet.',
                            style: TextStyle(color: Color(0xFF85918B))),
                      )
                    else
                      ...entries.map((t) => _buildTransactionTile(t, people)),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () => _showRecordMoneyDialog(context, p,
                                isGiving: true),
                            icon: const Icon(Icons.arrow_upward_rounded,
                                size: 14),
                            label: const Text('Gave money'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF18765E),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _showRecordMoneyDialog(context, p,
                                isGiving: false),
                            icon: const Icon(Icons.arrow_downward_rounded,
                                size: 14),
                            label: const Text('Received money'),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          if (netPaisa != 0) ...[
                            FilledButton.tonalIcon(
                              onPressed: () => _confirmSettlement(
                                  context, p, Money.fromPaisa(netPaisa)),
                              icon: const Icon(Icons.check_circle_outline,
                                  size: 14),
                              label: const Text('Settle up'),
                            ),
                          ],
                          if (netPaisa > 0) ...[
                            OutlinedButton.icon(
                              onPressed: () => _showScheduleReminderDialog(
                                context,
                                recipientName: p.name,
                                amount: Money.fromPaisa(netPaisa),
                                phoneNumber: p.phone,
                              ),
                              icon: const Icon(Icons.schedule_send_rounded,
                                  size: 14, color: Color(0xFF18765E)),
                              label: const Text('Schedule Bot Notice'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: const Color(0xFF18765E),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _showReminderDialog(
                                context,
                                recipientName: p.name,
                                amount: Money.fromPaisa(netPaisa),
                                phoneNumber: p.phone,
                              ),
                              icon: const Icon(Icons.chat_bubble_outline_rounded,
                                  size: 14, color: Color(0xFF25D366)),
                              label: const Text('Send Reminder'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: const Color(0xFF18765E),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmSettlement(
      BuildContext context, Person person, Money balance) async {
    final contactOwes = !balance.isNegative;
    final action =
        contactOwes ? 'receive from ${person.name}' : 'pay ${person.name}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Settle this balance?'),
        content: Text(
            'Record ${balance.abs.formatted} to $action. This closes the current ledger balance for ${person.name}.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Confirm settlement')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final service = SettlementService(
      transactions: context.read<ITransactionRepository>(),
      settlements: context.read<ISettlementRepository>(),
    );
    final workspaces = await context.read<IWorkspaceRepository>().getAll();
    final workspaceId = workspaces
        .where((workspace) => workspace.name == _activeWorkspaceName)
        .firstOrNull
        ?.id;
    await service.settle(person.id, balance, workspaceId: workspaceId);
    if (mounted) setState(() {});
  }

  DataMigrationService _migrationService(BuildContext context) =>
      DataMigrationService(
        workspaces: context.read<IWorkspaceRepository>(),
        people: context.read<IPersonRepository>(),
        transactions: context.read<ITransactionRepository>(),
        sharedExpenses: context.read<ISharedExpenseRepository>(),
        settlements: context.read<ISettlementRepository>(),
      );

  Future<void> _exportBackup() async {
    try {
      final name = await _migrationService(context).downloadBackup();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Backup downloaded: $name')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Backup export failed: $error')));
      }
    }
  }

  Future<void> _importBackup() async {
    final service = _migrationService(context);
    try {
      final json = await service.pickBackupJson();
      if (json == null || !mounted) return;
      final restore = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Import backup'),
          content: const Text(
              'Merge adds or updates records by ID. Restore replaces the data stored in this browser.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel')),
            OutlinedButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Merge')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Restore')),
          ],
        ),
      );
      if (restore == null || !mounted) return;
      final result = await service.importJson(json, merge: !restore);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Imported ${result.total} records.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Backup import failed: $error')));
      }
    }
  }

  Widget _buildExpensesPage(
    BuildContext context,
    List<LedgerTransaction> transactions,
    List<Person> people,
    List<Workspace> workspaces,
    List<SharedExpense> sharedExpenses,
    bool wide,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPageHeader(
          'Shared expenses',
          'Split household or dinner bills with exact integer paisa allocation.',
          action: FilledButton.icon(
            onPressed: () =>
                _showAddSharedExpenseDialog(context, people, workspaces),
            icon: const Icon(Icons.call_split_rounded, size: 16),
            label: const Text('Add shared bill'),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF18765E)),
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 0, wide ? 32 : 16, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF4EF),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFD6EAE0)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline,
                        color: Color(0xFF18765E), size: 20),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'All bill splits use the Largest Remainder Method (Hare-Niemeyer). Any odd remainder paisa is distributed deterministically with zero loss.',
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: Color(0xFF294E44)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (sharedExpenses.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                        'No shared expenses created yet. Click “Add shared bill” above.',
                        style: TextStyle(color: Color(0xFF85918B))),
                  ),
                )
              else
                ...sharedExpenses.map((exp) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE9F4EF),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(Icons.receipt_rounded,
                                    color: Color(0xFF18765E), size: 18),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(exp.description,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 14)),
                                    Text(
                                      '${exp.splitMethod.name.toUpperCase()} split • ${_formatDate(exp.date)}',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF7A8D83)),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                exp.totalAmount.formatted,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                    color: Color(0xFF18765E)),
                              ),
                            ],
                          ),
                          const Divider(height: 22),
                          const Text('Participant Allocation:',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF7A8D83))),
                          const SizedBox(height: 6),
                          ...exp.participants.map((part) {
                            final person = people
                                .where((p) => p.id == part.personId)
                                .firstOrNull;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    radius: 10,
                                    backgroundColor: const Color(0xFFE5EEE8),
                                    child: Text(person?.name[0] ?? '?',
                                        style: const TextStyle(
                                            fontSize: 10,
                                            color: Color(0xFF18765E))),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(person?.name ?? 'Unknown',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600)),
                                  const Spacer(),
                                  Text(part.assignedShare.formatted,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700)),
                                ],
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWorkspacePage(
      BuildContext context, List<Workspace> workspaces, bool wide) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPageHeader(
          'Your workspaces',
          'Organize finances across personal, household, rental, and freelance contexts.',
          action: OutlinedButton.icon(
            onPressed: () => _showAddWorkspaceDialog(context),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('New workspace'),
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 0, wide ? 32 : 16, 24),
            children: workspaces.map((w) {
              final active = _activeWorkspaceName == w.name;
              final color = Color(
                  int.parse(w.color.substring(1), radix: 16) + 0xFF000000);
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                      color: active
                          ? const Color(0xFF18765E)
                          : const Color(0xFFE8ECE6),
                      width: active ? 1.5 : 1),
                ),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      switch (w.type) {
                        WorkspaceType.personal => Icons.person_outline,
                        WorkspaceType.household => Icons.people_outline,
                        WorkspaceType.rental => Icons.home_work_outlined,
                        WorkspaceType.freelance => Icons.laptop_mac_outlined,
                        WorkspaceType.business => Icons.business_outlined,
                      },
                      color: color,
                      size: 20,
                    ),
                  ),
                  title: Text(w.name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 15)),
                  subtitle: Text(
                      '${w.type.name.toUpperCase()} • Local browser workspace',
                      style: const TextStyle(fontSize: 11)),
                  trailing: active
                      ? const Chip(
                          label: Text('ACTIVE',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF18765E))),
                          backgroundColor: Color(0xFFEAF5EE),
                        )
                      : TextButton(
                          onPressed: () =>
                              setState(() => _activeWorkspaceName = w.name),
                          child: const Text('Switch'),
                        ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildTransactionTile(LedgerTransaction t, List<Person> people) {
    final party = t.parties.isEmpty
        ? null
        : people.where((p) => p.id == t.parties.first.personId).firstOrNull;
    final negative = [
      TransactionType.expense,
      TransactionType.debtGiven,
      TransactionType.repaymentGiven
    ].contains(t.type);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE8ECE6)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color:
                  negative ? const Color(0xFFFFF4E8) : const Color(0xFFE8F4ED),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              switch (t.type) {
                TransactionType.debtGiven => Icons.north_east_rounded,
                TransactionType.repaymentReceived => Icons.south_west_rounded,
                TransactionType.rentPayment => Icons.home_work_outlined,
                TransactionType.sharedExpense => Icons.call_split_rounded,
                _ => Icons.receipt_long_outlined,
              },
              color:
                  negative ? const Color(0xFFE18D34) : const Color(0xFF18805E),
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.description,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 3),
                Text(
                  '${party?.name ?? t.category ?? t.type.name} • ${_formatDate(t.date)}',
                  style:
                      const TextStyle(fontSize: 11, color: Color(0xFF85918B)),
                ),
              ],
            ),
          ),
          Text(
            '${negative ? '−' : '+'}${t.amount.formatted}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color:
                  negative ? const Color(0xFFB66F37) : const Color(0xFF18805E),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspaceCard(Workspace w) {
    final color =
        Color(int.parse(w.color.substring(1), radix: 16) + 0xFF000000);
    final active = _activeWorkspaceName == w.name;
    return InkWell(
      onTap: () => setState(() => _activeWorkspaceName = w.name),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 160,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: active ? const Color(0xFF18765E) : const Color(0xFFE8ECE6),
              width: active ? 1.5 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                switch (w.type) {
                  WorkspaceType.personal => Icons.person_outline,
                  WorkspaceType.household => Icons.people_outline,
                  WorkspaceType.rental => Icons.home_work_outlined,
                  _ => Icons.business_outlined,
                },
                size: 18,
                color: color,
              ),
            ),
            const SizedBox(height: 10),
            Text(w.name,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
            Text(w.type.name,
                style: const TextStyle(fontSize: 11, color: Color(0xFF89958F))),
          ],
        ),
      ),
    );
  }

  Widget _buildPageHeader(String title, String subtitle, {Widget? action}) {
    final wide = MediaQuery.sizeOf(context).width >= 940;
    return Padding(
      padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 4, wide ? 32 : 16, 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(subtitle,
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xFF7A8982))),
              ],
            ),
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  String _formatDate(DateTime d) {
    final diff = DateTime.now().difference(d).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat('d MMM').format(d);
  }

  // Dialogs & Actions
  Future<void> _showAddPersonDialog(BuildContext context) async {
    final name = await _promptString(context, 'Add contact name');
    if (name != null && name.trim().isNotEmpty && context.mounted) {
      await context.read<IPersonRepository>().save(Person(name: name.trim()));
      setState(() {});
    }
  }

  Future<void> _showRecordMoneyDialog(BuildContext context, Person person,
      {required bool isGiving}) async {
    final amountController = TextEditingController();
    final descriptionController = TextEditingController(
        text: isGiving ? 'Debt given' : 'Repayment received');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
            '${isGiving ? "Give money to" : "Receive money from"} ${person.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountController,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: const InputDecoration(
                  prefixText: 'Rs ', labelText: 'Amount in Rupees'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: descriptionController,
              decoration:
                  const InputDecoration(labelText: 'Description / Note'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF18765E)),
            child: const Text('Save Entry'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      final rupees = int.tryParse(amountController.text.trim());
      if (rupees != null && rupees > 0) {
        final tx = LedgerTransaction(
          type: isGiving
              ? TransactionType.debtGiven
              : TransactionType.repaymentReceived,
          description: descriptionController.text.trim(),
          amount: Money.fromRupees(rupees),
          parties: [
            TransactionParty(
              personId: person.id,
              role: isGiving ? PartyRole.recipient : PartyRole.payer,
            ),
          ],
        );
        await context.read<ITransactionRepository>().save(tx);
        setState(() {});
      }
    }
  }

  Future<void> _showAddSharedExpenseDialog(
    BuildContext context,
    List<Person> people,
    List<Workspace> workspaces,
  ) async {
    if (people.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please add at least one person first.')));
      return;
    }

    final descCtrl = TextEditingController(text: 'Group dinner');
    final amountCtrl = TextEditingController(text: '6000');
    final selectedPeopleIds = people.take(3).map((p) => p.id).toSet();

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final rupees = int.tryParse(amountCtrl.text) ?? 0;
            final count = selectedPeopleIds.length;
            final shares = count > 0 && rupees > 0
                ? Money.fromRupees(rupees).allocate(List.filled(count, 1))
                : <Money>[];

            return AlertDialog(
              title: const Text('New Shared Bill'),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: descCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Bill description'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: amountCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            prefixText: 'Rs ', labelText: 'Total bill amount'),
                        onChanged: (_) => setDialogState(() {}),
                      ),
                      const SizedBox(height: 16),
                      const Text('Select participants:',
                          style: TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(height: 8),
                      ...people.map((p) {
                        final inList = selectedPeopleIds.contains(p.id);
                        return CheckboxListTile(
                          dense: true,
                          value: inList,
                          title: Text(p.name),
                          onChanged: (val) {
                            setDialogState(() {
                              if (val == true) {
                                selectedPeopleIds.add(p.id);
                              } else if (selectedPeopleIds.length > 1) {
                                selectedPeopleIds.remove(p.id);
                              }
                            });
                          },
                        );
                      }),
                      if (shares.isNotEmpty) ...[
                        const Divider(height: 20),
                        const Text(
                          'Exact Split (Largest Remainder Method):',
                          style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                              color: Color(0xFF18765E)),
                        ),
                        const SizedBox(height: 6),
                        ...selectedPeopleIds
                            .toList()
                            .asMap()
                            .entries
                            .map((entry) {
                          final p =
                              people.firstWhere((x) => x.id == entry.value);
                          final share = shares[entry.key];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Text(p.name,
                                    style: const TextStyle(fontSize: 12)),
                                const Spacer(),
                                Text(share.formatted,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold)),
                              ],
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel')),
                FilledButton(
                  onPressed: () async {
                    if (rupees <= 0 || selectedPeopleIds.isEmpty) return;
                    final flatWs = workspaces
                            .where((w) => w.type == WorkspaceType.household)
                            .firstOrNull ??
                        workspaces.firstOrNull;
                    final total = Money.fromRupees(rupees);
                    final allocated = total
                        .allocate(List.filled(selectedPeopleIds.length, 1));

                    final participants =
                        selectedPeopleIds.toList().asMap().entries.map((e) {
                      return ExpenseParticipant(
                        personId: e.value,
                        assignedShare: allocated[e.key],
                        actualContribution: Money.fromPaisa(0),
                      );
                    }).toList();

                    final shared = SharedExpense(
                      workspaceId: flatWs?.id,
                      description: descCtrl.text.trim(),
                      totalAmount: total,
                      splitMethod: SplitMethod.equal,
                      participants: participants,
                    );

                    await context.read<ISharedExpenseRepository>().save(shared);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (context.mounted) setState(() {});
                  },
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF18765E)),
                  child: const Text('Create Shared Expense'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showAddWorkspaceDialog(BuildContext context) async {
    final name = await _promptString(
        context, 'Workspace name (e.g. Flat, Office, Freelance)');
    if (name != null && name.trim().isNotEmpty && context.mounted) {
      final ws = Workspace(
        name: name.trim(),
        type: WorkspaceType.household,
        color: '#18765E',
      );
      await context.read<IWorkspaceRepository>().save(ws);
      setState(() => _activeWorkspaceName = name.trim());
    }
  }

  Future<void> _confirmResetData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset Sample Data?'),
        content: const Text(
            'This will reset your local database and restore the realistic Pakistani sample financial records.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB55D28)),
            child: const Text('Reset'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final messenger = ScaffoldMessenger.of(context);
      final pRepo = context.read<IPersonRepository>();
      final tRepo = context.read<ITransactionRepository>();
      final wRepo = context.read<IWorkspaceRepository>();
      final eRepo = context.read<ISharedExpenseRepository>();
      final remRepo = context.read<IReminderRepository>();
      setState(() => _resetting = true);
      try {
        await SeedData.reset(
          people: pRepo,
          transactions: tRepo,
          workspaces: wRepo,
          expenses: eRepo,
          reminders: remRepo,
        );
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Sample data successfully restored.')),
          );
        }
      } finally {
        if (mounted) setState(() => _resetting = false);
      }
    }
  }

  Future<String?> _promptString(BuildContext context, String title) {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Enter text')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF18765E)),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  Future<int?> _promptNumber(
    BuildContext context,
    String title, {
    int min = 1,
    String? hintText,
    String prefix = '',
  }) {
    final ctrl = TextEditingController();
    String? errorText;

    return showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              prefixText: prefix.isNotEmpty ? prefix : null,
              hintText: hintText ?? 'Enter a number',
              errorText: errorText,
            ),
            onSubmitted: (val) {
              final parsed = int.tryParse(val.trim());
              if (parsed == null || parsed < min) {
                setDialogState(() => errorText = 'Minimum value is $min');
              } else {
                Navigator.pop(ctx, parsed);
              }
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final parsed = int.tryParse(ctrl.text.trim());
                if (parsed == null || parsed < min) {
                  setDialogState(() => errorText = 'Minimum value is $min');
                } else {
                  Navigator.pop(ctx, parsed);
                }
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF18765E),
              ),
              child: const Text('Confirm'),
            ),
          ],
        ),
      ),
    );
  }

  Future<({String name, Money amount})?> _showCustomContributorDialog(
    BuildContext context, {
    required Money remainingGap,
  }) {
    final nameCtrl = TextEditingController();
    final amtCtrl = TextEditingController(text: remainingGap.rupees.toString());
    String? errorText;

    return showDialog<({String name, Money amount})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Contributor'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Person Name',
                  hintText: 'e.g. Bilal, Usman',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Amount Contributed',
                  prefixText: 'Rs ',
                  errorText: errorText,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameCtrl.text.trim();
                final rupees = int.tryParse(amtCtrl.text.trim()) ?? 0;
                if (name.isEmpty) {
                  setDialogState(() => errorText = 'Name cannot be empty');
                  return;
                }
                if (rupees <= 0) {
                  setDialogState(
                      () => errorText = 'Amount must be greater than 0');
                  return;
                }
                Navigator.pop(
                    ctx, (name: name, amount: Money.fromRupees(rupees)));
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF18765E),
              ),
              child: const Text('Add Contribution'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReminderDialog(
    BuildContext context, {
    required String recipientName,
    required Money amount,
    String? reason,
    String? phoneNumber,
  }) {
    const reminderService = ReminderService();
    var language = ReminderLanguage.english;
    final messageCtrl = TextEditingController(
      text: reminderService.generateMessage(
        recipientName: recipientName,
        amount: amount,
        reason: reason,
        language: language,
      ),
    );

    return showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void updateLang(ReminderLanguage newLang) {
            setDialogState(() {
              language = newLang;
              messageCtrl.text = reminderService.generateMessage(
                recipientName: recipientName,
                amount: amount,
                reason: reason,
                language: language,
              );
            });
          }

          return AlertDialog(
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF5EE),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.share_rounded,
                      color: Color(0xFF18765E), size: 18),
                ),
                const SizedBox(width: 10),
                Text('Remind $recipientName',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800)),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('Language: ',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      SegmentedButton<ReminderLanguage>(
                        segments: const [
                          ButtonSegment(
                            value: ReminderLanguage.english,
                            label: Text('English',
                                style: TextStyle(fontSize: 11)),
                          ),
                          ButtonSegment(
                            value: ReminderLanguage.romanUrdu,
                            label: Text('Roman Urdu',
                                style: TextStyle(fontSize: 11)),
                          ),
                        ],
                        selected: {language},
                        onSelectionChanged: (val) {
                          if (val.isNotEmpty) updateLang(val.first);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Message Preview (editable):',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF7A8D83))),
                  const SizedBox(height: 6),
                  TextField(
                    controller: messageCtrl,
                    maxLines: 4,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFFF7FAF8),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFD6EDE0)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy Text'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: messageCtrl.text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Reminder copied to clipboard!')),
                  );
                  Navigator.pop(ctx);
                },
              ),
              FilledButton.icon(
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                label: const Text('Open WhatsApp'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final uri = reminderService.buildWhatsAppUri(
                    message: messageCtrl.text,
                    phoneNumber: phoneNumber,
                  );
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  } else {
                    Clipboard.setData(ClipboardData(text: messageCtrl.text));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text(
                                'Could not launch WhatsApp. Copied to clipboard!')),
                      );
                    }
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDueRemindersBanner(
      BuildContext context, List<ScheduledReminder> reminders) {
    final due = reminders.where((r) => r.isDue).toList();
    if (due.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F8F4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFC7E6D4)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF18765E).withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF18765E),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.smart_toy_rounded,
                    color: Colors.white, size: 16),
              ),
              const SizedBox(width: 8),
              Text(
                'Automated Bot Reminders Due (${due.length})',
                style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: Color(0xFF18765E)),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF18765E).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'ZERO AWKWARDNESS',
                  style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF18765E),
                      letterSpacing: 0.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...due.map((rem) {
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2EBE5)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${rem.referenceId} • ${rem.recipientName} (${rem.amount.formatted})',
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                        Text(
                          '${rem.reason} • Scheduled ${rem.intervalLabel}',
                          style: const TextStyle(
                              fontSize: 10, color: Color(0xFF7A8D83)),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => _dispatchAutomatedReminder(context, rem),
                    icon: const Icon(Icons.send_rounded, size: 12),
                    label: const Text('Dispatch Bot Notice',
                        style: TextStyle(fontSize: 11)),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF18765E),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Future<void> _dispatchAutomatedReminder(
      BuildContext context, ScheduledReminder reminder) async {
    const service = ReminderService();
    final remRepo = context.read<IReminderRepository>();
    final messenger = ScaffoldMessenger.of(context);

    final msg = service.generateMessage(
      recipientName: reminder.recipientName,
      amount: reminder.amount,
      reason: reminder.reason,
      referenceId: reminder.referenceId,
      senderName: 'Umair',
      language: ReminderLanguage.english,
      formalBotStyle: true,
    );

    const gateway = LocalReminderGateway();
    final sent = await gateway.dispatchReminder(reminder, msg);

    // Update status to dispatched
    final updated = reminder.copyWith(status: ReminderStatus.dispatched);
    await remRepo.save(updated);

    if (context.mounted) {
      setState(() {});
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            sent
                ? 'Automated bot notice dispatched for ${reminder.recipientName} (${reminder.referenceId})!'
                : 'Bot notice copied for ${reminder.recipientName} (${reminder.referenceId}).',
          ),
        ),
      );
    }
  }

  Future<void> _showScheduleReminderDialog(
    BuildContext context, {
    required String recipientName,
    required Money amount,
    String? reason,
    String? phoneNumber,
  }) async {
    final remRepo = context.read<IReminderRepository>();
    const service = ReminderService();
    var language = ReminderLanguage.english;
    var formalBotStyle = true;
    var selectedInterval = '3 Days';
    var targetDate = DateTime.now().add(const Duration(days: 3));
    final hex = DateTime.now().millisecondsSinceEpoch.toRadixString(16).toUpperCase();
    final refId = 'UB-${hex.length > 4 ? hex.substring(hex.length - 4) : hex}';

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final previewText = service.generateMessage(
            recipientName: recipientName,
            amount: amount,
            reason: reason,
            referenceId: refId,
            senderName: 'Umair',
            language: language,
            formalBotStyle: formalBotStyle,
          );

          void selectInterval(String label, Duration duration) {
            setDialogState(() {
              selectedInterval = label;
              targetDate = DateTime.now().add(duration);
            });
          }

          return AlertDialog(
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF5EE),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.smart_toy_rounded,
                      color: Color(0xFF18765E), size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Schedule Bot Reminder',
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                      Text('Official non-awkward notice for $recipientName',
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF7A8D83))),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Send reminder after:',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('3 Days', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == '3 Days',
                          selectedColor: const Color(0xFFD6EDE0),
                          onSelected: (_) => selectInterval('3 Days', const Duration(days: 3)),
                        ),
                        ChoiceChip(
                          label: const Text('1 Week', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == '1 Week',
                          selectedColor: const Color(0xFFD6EDE0),
                          onSelected: (_) => selectInterval('1 Week', const Duration(days: 7)),
                        ),
                        ChoiceChip(
                          label: const Text('15 Days', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == '15 Days',
                          selectedColor: const Color(0xFFD6EDE0),
                          onSelected: (_) => selectInterval('15 Days', const Duration(days: 15)),
                        ),
                        ChoiceChip(
                          label: const Text('End of Month', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == 'End of Month',
                          selectedColor: const Color(0xFFD6EDE0),
                          onSelected: (_) {
                            final now = DateTime.now();
                            final endOfMonth = DateTime(now.year, now.month + 1, 0, 18);
                            setDialogState(() {
                              selectedInterval = 'End of Month';
                              targetDate = endOfMonth;
                            });
                          },
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.calendar_today, size: 12),
                          label: Text(
                            selectedInterval.startsWith('Custom') ? selectedInterval : 'Custom Date',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: targetDate,
                              firstDate: DateTime.now(),
                              lastDate: DateTime.now().add(const Duration(days: 365)),
                            );
                            if (picked != null) {
                              setDialogState(() {
                                selectedInterval = 'Custom (${DateFormat('d MMM').format(picked)})';
                                targetDate = picked;
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Text('Language:',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                        const Spacer(),
                        SegmentedButton<ReminderLanguage>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: const [
                            ButtonSegment(
                              value: ReminderLanguage.english,
                              label: Text('English', style: TextStyle(fontSize: 11)),
                            ),
                            ButtonSegment(
                              value: ReminderLanguage.romanUrdu,
                              label: Text('Roman Urdu', style: TextStyle(fontSize: 11)),
                            ),
                          ],
                          selected: {language},
                          onSelectionChanged: (val) {
                            if (val.isNotEmpty) {
                              setDialogState(() => language = val.first);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: formalBotStyle,
                      title: const Text('Send as Official UdharBook Bot Notice',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      subtitle: const Text(
                          'Avoids personal awkwardness by presenting it as a formal system ledger receipt.',
                          style: TextStyle(fontSize: 10, color: Color(0xFF7A8D83))),
                      onChanged: (v) => setDialogState(() => formalBotStyle = v),
                    ),
                    const SizedBox(height: 8),
                    const Text('Receipt Preview:',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF7A8D83))),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF7FAF8),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFD6EDE0)),
                      ),
                      child: Text(
                        previewText,
                        style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            height: 1.4,
                            color: Color(0xFF223832)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.check_rounded, size: 16),
                label: const Text('Confirm Schedule'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF18765E),
                ),
                onPressed: () async {
                  final reminder = ScheduledReminder(
                    recipientName: recipientName,
                    recipientPhone: phoneNumber,
                    amount: amount,
                    reason: reason ?? 'Outstanding balance',
                    scheduledDate: targetDate,
                    intervalLabel: selectedInterval,
                    referenceId: refId,
                  );
                  await remRepo.save(reminder);
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (context.mounted) {
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Automated Bot Reminder scheduled for $recipientName ($selectedInterval).',
                        ),
                      ),
                    );
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
