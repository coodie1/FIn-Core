import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../data/repositories/hybrid_repositories.dart';
import '../../domain/repositories/repositories.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'shared_expense_calc_engine.dart';
import 'shared_expense_models.dart';

/// Stable keys for explicit targeting in shared expense creation tests.
abstract final class AddSharedExpenseKeys {
  static const Key descField = Key('add_shared_expense_desc_field');
  static const Key amountField = Key('add_shared_expense_amount_field');
  static const Key submitButton = Key('add_shared_expense_submit_btn');
}

Future<void> showAddSharedExpenseDialog(
  BuildContext context, {
  required List<Person> people,
  required List<Workspace> workspaces,
  required String activeWorkspaceName,
  required VoidCallback onExpenseAdded,
  DateTime? initialDate,
}) async {
  if (people.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Please add at least one person first.')),
    );
    return;
  }

  await showAppDialog(
    context: context,
    builder: (ctx) => _AddSharedExpenseDialogWidget(
      people: people,
      workspaces: workspaces,
      activeWorkspaceName: activeWorkspaceName,
      onExpenseAdded: onExpenseAdded,
      initialDate: initialDate,
    ),
  );
}

class _AddSharedExpenseDialogWidget extends StatefulWidget {
  const _AddSharedExpenseDialogWidget({
    required this.people,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.onExpenseAdded,
    this.initialDate,
  });

  final List<Person> people;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final VoidCallback onExpenseAdded;
  final DateTime? initialDate;

  @override
  State<_AddSharedExpenseDialogWidget> createState() =>
      _AddSharedExpenseDialogWidgetState();
}

class _AddSharedExpenseDialogWidgetState
    extends State<_AddSharedExpenseDialogWidget> {
  final _descController = TextEditingController(text: 'Group dinner');
  final _amountController = TextEditingController(text: '6000');
  late final DateTime _selectedDate = widget.initialDate ?? DateTime.now();

  late String _selectedWorkspaceId;
  String _selectedCategory = 'Food & Dining';
  AdvancedSplitType _splitType = AdvancedSplitType.equal;

  // Payers: single payer by default
  bool _isMultiplePayers = false;
  late String _singlePayerId;
  final Map<String, TextEditingController> _customPayerControllers = {};

  // Participants: who is included in the split
  final Set<String> _includedPersonIds = {};

  // Custom inputs per person
  final Map<String, TextEditingController> _unequalControllers = {};
  final Map<String, TextEditingController> _percentageControllers = {};
  final Map<String, double> _percentages = {};
  final Map<String, int> _shares = {};
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    // Default workspace
    final activeWs = widget.workspaces
        .where((w) => w.name == widget.activeWorkspaceName)
        .firstOrNull;
    _selectedWorkspaceId = activeWs?.id ??
        widget.workspaces.where((w) => w.type == WorkspaceType.household).firstOrNull?.id ??
        widget.workspaces.first.id;

    _singlePayerId = widget.people.first.id;

    final initialGroup = widget.people.take(4).toList();
    final pctDefault = initialGroup.isEmpty ? 0.0 : 100.0 / initialGroup.length;
    for (final p in initialGroup) {
      _includedPersonIds.add(p.id);
      _unequalControllers[p.id] = TextEditingController(text: '0');
      _percentages[p.id] = pctDefault;
      _percentageControllers[p.id] =
          TextEditingController(text: pctDefault.toStringAsFixed(1));
      _shares[p.id] = 1;
      _customPayerControllers[p.id] = TextEditingController(text: '0');
    }
  }

  @override
  void dispose() {
    _descController.dispose();
    _amountController.dispose();
    for (final c in _unequalControllers.values) {
      c.dispose();
    }
    for (final c in _percentageControllers.values) {
      c.dispose();
    }
    for (final c in _customPayerControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Money get _totalAmount {
    return Money.tryParsePkr(_amountController.text.trim()) ??
        Money.fromPaisa(0);
  }

  Map<String, Money> _computeAllocations() {
    final total = _totalAmount;
    final included = _includedPersonIds.toList();
    if (included.isEmpty || total.isZero) return {};

    switch (_splitType) {
      case AdvancedSplitType.equal:
        return SharedExpenseCalcEngine.calculateEqualSplit(
          total: total,
          personIds: included,
        );
      case AdvancedSplitType.percentage:
        final pcts = <String, double>{};
        for (final id in included) {
          pcts[id] = _percentages[id] ?? 0.0;
        }
        return SharedExpenseCalcEngine.calculatePercentageSplit(
          total: total,
          percentages: pcts,
        );
      case AdvancedSplitType.shares:
        final sMap = <String, int>{};
        for (final id in included) {
          sMap[id] = _shares[id] ?? 1;
        }
        return SharedExpenseCalcEngine.calculateSharesSplit(
          total: total,
          shares: sMap,
        );
      case AdvancedSplitType.unequal:
        final uMap = <String, Money>{};
        for (final id in included) {
          final amt = int.tryParse(_unequalControllers[id]?.text ?? '0') ?? 0;
          uMap[id] = Money.fromRupees(amt);
        }
        return uMap;
    }
  }

  Map<String, Money> _computePayerContributions() {
    final total = _totalAmount;
    final result = <String, Money>{};
    if (!_isMultiplePayers) {
      for (final p in widget.people) {
        result[p.id] =
            p.id == _singlePayerId ? total : Money.fromPaisa(0);
      }
    } else {
      for (final p in widget.people) {
        final amt =
            int.tryParse(_customPayerControllers[p.id]?.text ?? '0') ?? 0;
        result[p.id] = Money.fromRupees(amt);
      }
    }
    return result;
  }

  Future<void> _submitExpense() async {
    if (_isSubmitting) return;
    final desc = _descController.text.trim();
    if (desc.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter an expense description.')),
      );
      return;
    }

    final total = _totalAmount;
    if (total.isZero || total.isNegative) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a positive amount.')),
      );
      return;
    }

    if (_includedPersonIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one participant.')),
      );
      return;
    }

    final allocations = _computeAllocations();
    final contributions = _computePayerContributions();

    // In unequal split, verify that sum of custom amounts equals total
    if (_splitType == AdvancedSplitType.unequal) {
      int sumPaisa = 0;
      for (final id in _includedPersonIds) {
        sumPaisa += (allocations[id]?.paisa ?? 0);
      }
      if (sumPaisa != total.paisa) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Allocations sum (${Money.fromPaisa(sumPaisa).formatted}) does not match total (${total.formatted}).',
            ),
          ),
        );
        return;
      }
    }

    // In multiple payers, verify contributions match total
    if (_isMultiplePayers) {
      int payerSum = 0;
      for (final p in widget.people) {
        payerSum += (contributions[p.id]?.paisa ?? 0);
      }
      if (payerSum != total.paisa) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Payer contributions sum (${Money.fromPaisa(payerSum).formatted}) does not match total (${total.formatted}).',
            ),
          ),
        );
        return;
      }
    }

    // Combine into participants
    final participants = <ExpenseParticipant>[];
    final allInvolvedIds = {..._includedPersonIds};
    if (!_isMultiplePayers) {
      allInvolvedIds.add(_singlePayerId);
    } else {
      for (final p in widget.people) {
        if ((contributions[p.id]?.paisa ?? 0) > 0) {
          allInvolvedIds.add(p.id);
        }
      }
    }

    for (final id in allInvolvedIds) {
      final assigned = allocations[id] ?? Money.fromPaisa(0);
      final paid = contributions[id] ?? Money.fromPaisa(0);
      participants.add(
        ExpenseParticipant(
          personId: id,
          assignedShare: assigned,
          actualContribution: paid,
        ),
      );
    }

    final splitMethodEnum = switch (_splitType) {
      AdvancedSplitType.equal => SplitMethod.equal,
      AdvancedSplitType.unequal => SplitMethod.unequal,
      AdvancedSplitType.percentage => SplitMethod.percentage,
      AdvancedSplitType.shares => SplitMethod.custom,
    };

    const uuid = Uuid();
    final txId = uuid.v4();
    final expenseId = uuid.v4();

    final linkedTransaction = LedgerTransaction(
      id: txId,
      workspaceId: _selectedWorkspaceId,
      type: TransactionType.sharedExpense,
      description: desc,
      amount: total,
      category: _selectedCategory,
      date: _selectedDate,
      parties: [
        for (final p in participants) ...[
          if (p.actualContribution.paisa > 0)
            TransactionParty(
              personId: p.personId,
              role: PartyRole.payer,
              amount: p.actualContribution,
            ),
          if (p.assignedShare.paisa > 0)
            TransactionParty(
              personId: p.personId,
              role: PartyRole.participant,
              amount: p.assignedShare,
            ),
        ]
      ],
    );

    final sharedExpense = SharedExpense(
      id: expenseId,
      workspaceId: _selectedWorkspaceId,
      transactionId: txId,
      description: desc,
      totalAmount: total,
      splitMethod: splitMethodEnum,
      participants: participants,
      date: _selectedDate,
    );

    final expRepo = context.read<ISharedExpenseRepository>();
    final txRepo = context.read<ITransactionRepository>();
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _isSubmitting = true);
    try {
      await saveSharedExpenseWithTransaction(
        txRepo: txRepo,
        expRepo: expRepo,
        transaction: linkedTransaction,
        expense: sharedExpense,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      final message = e is PairedSaveException
          ? e.message
          : 'Could not save shared expense: $e';
      messenger.showSnackBar(
        SnackBar(content: Text(message)),
      );
      return;
    }

    // Post-save UI callbacks and navigation run strictly outside the financial
    // rollback boundary so UI errors can never delete committed data.
    try {
      widget.onExpenseAdded();
    } catch (uiErr, st) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: uiErr,
          stack: st,
          library: 'udhar_book',
          context: ErrorDescription('while running onExpenseAdded callback'),
        ),
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final allocations = _computeAllocations();
    final total = _totalAmount;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 580,
        constraints: const BoxConstraints(maxHeight: 740),
        decoration: BoxDecoration(
          color: AppTheme.elevatedSurface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppTheme.borderColor, width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.6),
              blurRadius: 30,
              offset: const Offset(0, 10),
            ),
            BoxShadow(
              color: AppTheme.emerald.withValues(alpha: 0.15),
              blurRadius: 20,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          children: [
            // Modal Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 16, 16),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.glassEmerald,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.brightEmerald.withValues(alpha: 0.3),
                      ),
                    ),
                    child: const Icon(
                      Icons.call_split_rounded,
                      color: AppTheme.brightEmerald,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add Shared Bill',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: AppTheme.mutedLight),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppTheme.borderColor),

            // Scrollable Form Content
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(22),
                children: [
                  // Title & Amount Row
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'DESCRIPTION',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: AppTheme.mutedLight,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextField(
                              key: AddSharedExpenseKeys.descField,
                              controller: _descController,
                              style: const TextStyle(color: Colors.white, fontSize: 14),
                              decoration: InputDecoration(
                                hintText: 'e.g. Dinner, Groceries, WiFi bill',
                                hintStyle: const TextStyle(color: Colors.white38),
                                filled: true,
                                fillColor: AppTheme.surfaceCard,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: AppTheme.borderColor),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'TOTAL AMOUNT',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: AppTheme.brightEmerald,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextField(
                              key: AddSharedExpenseKeys.amountField,
                              controller: _amountController,
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setState(() {}),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                              decoration: InputDecoration(
                                prefixText: 'Rs ',
                                prefixStyle: const TextStyle(
                                  color: AppTheme.brightEmerald,
                                  fontWeight: FontWeight.w800,
                                ),
                                filled: true,
                                fillColor: AppTheme.surfaceCard,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(color: AppTheme.borderColor),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Workspace & Category Row
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'WORKSPACE',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: AppTheme.mutedLight,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceCard,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppTheme.borderColor),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: _selectedWorkspaceId,
                                  isExpanded: true,
                                  dropdownColor: AppTheme.elevatedSurface,
                                  items: widget.workspaces.map((w) {
                                    return DropdownMenuItem(
                                      value: w.id,
                                      child: Text(
                                        w.name,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (v) {
                                    if (v != null) setState(() => _selectedWorkspaceId = v);
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'CATEGORY',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: AppTheme.mutedLight,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceCard,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppTheme.borderColor),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: _selectedCategory,
                                  isExpanded: true,
                                  dropdownColor: AppTheme.elevatedSurface,
                                  items: const [
                                    'Food & Dining',
                                    'Utilities',
                                    'Rent',
                                    'Groceries',
                                    'Travel & Fuel',
                                    'Entertainment',
                                    'Other',
                                  ].map((c) {
                                    return DropdownMenuItem(
                                      value: c,
                                      child: Text(
                                        c,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (v) {
                                    if (v != null) setState(() => _selectedCategory = v);
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Who Paid Section
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceCard,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.payments_outlined,
                              size: 16,
                              color: AppTheme.brightEmerald,
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Who paid for this bill?',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () => setState(
                                  () => _isMultiplePayers = !_isMultiplePayers),
                              child: Text(
                                _isMultiplePayers
                                    ? 'Switch to Single Payer'
                                    : 'Multiple Payers?',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.brightEmerald,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (!_isMultiplePayers) ...[
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: widget.people.map((p) {
                              final isSelected = p.id == _singlePayerId;
                              return ChoiceChip(
                                label: Text(p.name),
                                selected: isSelected,
                                selectedColor: AppTheme.emerald,
                                backgroundColor: AppTheme.darkTeal,
                                labelStyle: TextStyle(
                                  color: isSelected ? Colors.white : AppTheme.mutedLight,
                                  fontWeight:
                                      isSelected ? FontWeight.w700 : FontWeight.w500,
                                  fontSize: 12,
                                ),
                                onSelected: (_) =>
                                    setState(() => _singlePayerId = p.id),
                              );
                            }).toList(),
                          ),
                        ] else ...[
                          const Text(
                            'Enter exact amount paid by each person:',
                            style: TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                          ),
                          const SizedBox(height: 8),
                          ...widget.people.map((p) {
                            _customPayerControllers.putIfAbsent(
                              p.id,
                              () => TextEditingController(text: '0'),
                            );
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    radius: 12,
                                    backgroundColor: AppTheme.darkTeal,
                                    child: Text(
                                      p.name[0],
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.brightEmerald,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      p.name,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 110,
                                    height: 36,
                                    child: TextField(
                                      controller: _customPayerControllers[p.id],
                                      keyboardType: TextInputType.number,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                      decoration: InputDecoration(
                                        prefixText: 'Rs ',
                                        prefixStyle: const TextStyle(
                                          color: AppTheme.mutedLight,
                                          fontSize: 11,
                                        ),
                                        contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        filled: true,
                                        fillColor: AppTheme.darkTeal,
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(8),
                                          borderSide: const BorderSide(
                                              color: AppTheme.borderColor),
                                        ),
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Split Method Selector Tabs
                  const Text(
                    'SPLIT METHOD',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppTheme.brightEmerald,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Row(
                      children: [
                        _buildSplitTab(
                          label: '= Equal',
                          type: AdvancedSplitType.equal,
                        ),
                        _buildSplitTab(
                          label: '≠ Unequal',
                          type: AdvancedSplitType.unequal,
                        ),
                        _buildSplitTab(
                          label: '% Percent',
                          type: AdvancedSplitType.percentage,
                        ),
                        _buildSplitTab(
                          label: '÷ Shares',
                          type: AdvancedSplitType.shares,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Participants List & Inline Adjustments
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceCard,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Participants & Shares',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${_includedPersonIds.length} included',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.brightEmerald,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ...widget.people.map((p) {
                          final isIncluded = _includedPersonIds.contains(p.id);
                          final allocatedShare = allocations[p.id];

                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: isIncluded,
                                  activeColor: AppTheme.emerald,
                                  onChanged: (val) {
                                    setState(() {
                                      if (val == true) {
                                        _includedPersonIds.add(p.id);
                                        _percentages[p.id] =
                                            100.0 / _includedPersonIds.length;
                                        _shares[p.id] = 1;
                                      } else if (_includedPersonIds.length > 1) {
                                        _includedPersonIds.remove(p.id);
                                      }
                                    });
                                  },
                                ),
                                CircleAvatar(
                                  radius: 12,
                                  backgroundColor: AppTheme.darkTeal,
                                  child: Text(
                                    p.name[0],
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.brightEmerald,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    p.name,
                                    style: TextStyle(
                                      color: isIncluded ? Colors.white : Colors.white38,
                                      fontSize: 13,
                                      fontWeight: isIncluded
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ),
                                if (isIncluded) ...[
                                  // Inline input depending on split type
                                  if (_splitType == AdvancedSplitType.unequal) ...[
                                    SizedBox(
                                      width: 100,
                                      height: 34,
                                      child: TextField(
                                        controller: _unequalControllers.putIfAbsent(
                                          p.id,
                                          () => TextEditingController(text: '0'),
                                        ),
                                        keyboardType: TextInputType.number,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                        ),
                                        decoration: InputDecoration(
                                          prefixText: 'Rs ',
                                          prefixStyle: const TextStyle(
                                            color: AppTheme.mutedLight,
                                            fontSize: 11,
                                          ),
                                          contentPadding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          filled: true,
                                          fillColor: AppTheme.darkTeal,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                        ),
                                        onChanged: (_) => setState(() {}),
                                      ),
                                    ),
                                  ] else if (_splitType ==
                                      AdvancedSplitType.percentage) ...[
                                    SizedBox(
                                      width: 80,
                                      height: 34,
                                      child: TextField(
                                        controller: _percentageControllers
                                            .putIfAbsent(
                                          p.id,
                                          () => TextEditingController(
                                            text: (_percentages[p.id] ?? 0.0)
                                                .toStringAsFixed(1),
                                          ),
                                        ),
                                        keyboardType: TextInputType.number,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                        ),
                                        decoration: InputDecoration(
                                          suffixText: '%',
                                          suffixStyle: const TextStyle(
                                            color: AppTheme.brightEmerald,
                                          ),
                                          contentPadding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          filled: true,
                                          fillColor: AppTheme.darkTeal,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                        ),
                                        onSubmitted: (val) {
                                          final parsed = double.tryParse(val) ?? 0.0;
                                          setState(() => _percentages[p.id] = parsed);
                                        },
                                      ),
                                    ),
                                  ] else if (_splitType ==
                                      AdvancedSplitType.shares) ...[
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(
                                            Icons.remove_circle_outline,
                                            size: 18,
                                            color: AppTheme.mutedLight,
                                          ),
                                          onPressed: () {
                                            final cur = _shares[p.id] ?? 1;
                                            if (cur > 1) {
                                              setState(() => _shares[p.id] = cur - 1);
                                            }
                                          },
                                        ),
                                        Text(
                                          '${_shares[p.id] ?? 1} share',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.add_circle_outline,
                                            size: 18,
                                            color: AppTheme.brightEmerald,
                                          ),
                                          onPressed: () {
                                            final cur = _shares[p.id] ?? 1;
                                            setState(() => _shares[p.id] = cur + 1);
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(width: 10),
                                  Text(
                                    allocatedShare?.formatted ?? 'Rs 0',
                                    style: const TextStyle(
                                      color: AppTheme.brightEmerald,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                    ),
                                  ),
                                ] else ...[
                                  const Text(
                                    'Excluded',
                                    style: TextStyle(
                                      color: Colors.white30,
                                      fontSize: 11,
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
                ],
              ),
            ),

            // Modal Footer / Submit Button
            const Divider(height: 1, color: AppTheme.borderColor),
            Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, footerConstraints) {
                  final compactFooter = footerConstraints.maxWidth < 380;
                  final totalWidget = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Total to Record',
                        style: TextStyle(fontSize: 10, color: AppTheme.mutedLight),
                      ),
                      Text(
                        total.formatted,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  );
                  final cancelBtn = TextButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                  );
                  final submitBtn = FilledButton.icon(
                    key: AddSharedExpenseKeys.submitButton,
                    onPressed: _isSubmitting ? null : _submitExpense,
                    icon: const Icon(Icons.check_circle_rounded, size: 16),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _isSubmitting ? 'Saving…' : 'Record Expense',
                        maxLines: 1,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.emerald,
                      foregroundColor: const Color(0xFF06101B),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  );
                  if (compactFooter) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        totalWidget,
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            cancelBtn,
                            const SizedBox(width: 8),
                            Expanded(child: submitBtn),
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      totalWidget,
                      const Spacer(),
                      cancelBtn,
                      const SizedBox(width: 8),
                      submitBtn,
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSplitTab({
    required String label,
    required AdvancedSplitType type,
  }) {
    final isSelected = _splitType == type;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _splitType = type),
        child: AnimatedContainer(
          duration: AppMotion.shortDuration,
          curve: AppMotion.curveEnter,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppTheme.emerald : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? Colors.white : AppTheme.mutedLight,
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
