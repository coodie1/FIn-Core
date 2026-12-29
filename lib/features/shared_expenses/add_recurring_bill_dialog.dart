import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'shared_expense_models.dart';

Future<void> showAddRecurringBillDialog(
  BuildContext context, {
  required List<Person> people,
  required List<Workspace> workspaces,
  required String activeWorkspaceName,
  required VoidCallback onBillAdded,
}) async {
  if (people.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Please add at least one person first.')),
    );
    return;
  }

  await showAppDialog(
    context: context,
    builder: (ctx) => _AddRecurringBillDialogWidget(
      people: people,
      workspaces: workspaces,
      activeWorkspaceName: activeWorkspaceName,
      onBillAdded: onBillAdded,
    ),
  );
}

class _AddRecurringBillDialogWidget extends StatefulWidget {
  const _AddRecurringBillDialogWidget({
    required this.people,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.onBillAdded,
  });

  final List<Person> people;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final VoidCallback onBillAdded;

  @override
  State<_AddRecurringBillDialogWidget> createState() =>
      _AddRecurringBillDialogWidgetState();
}

class _AddRecurringBillDialogWidgetState
    extends State<_AddRecurringBillDialogWidget> {
  final _titleController =
      TextEditingController(text: 'Apartment 402 Monthly Rent');
  final _amountController = TextEditingController(text: '45000');
  final _notesController = TextEditingController(text: 'Payable by 5th of each month');
  int _dueDay = 5;

  late String _selectedWorkspaceId;
  RecurringCategory _category = RecurringCategory.rent;
  final RecurringFrequency _frequency = RecurringFrequency.monthly;

  final Set<String> _selectedMemberIds = {};

  @override
  void initState() {
    super.initState();
    final activeWs = widget.workspaces
        .where((w) => w.name == widget.activeWorkspaceName)
        .firstOrNull;
    _selectedWorkspaceId = activeWs?.id ??
        widget.workspaces.where((w) => w.type == WorkspaceType.household).firstOrNull?.id ??
        widget.workspaces.first.id;

    for (final p in widget.people.take(3)) {
      _selectedMemberIds.add(p.id);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Money get _totalAmount {
    final raw = int.tryParse(_amountController.text.trim()) ?? 0;
    return Money.fromRupees(raw);
  }

  Future<void> _submitBill() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a bill title.')),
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

    if (_selectedMemberIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one member to share this bill.')),
      );
      return;
    }

    final memberIds = _selectedMemberIds.toList();
    final shares = total.allocate(List.filled(memberIds.length, 1));

    final members = <RecurringBillMember>[];
    for (int i = 0; i < memberIds.length; i++) {
      members.add(
        RecurringBillMember(
          personId: memberIds[i],
          shareAmount: shares[i],
          isPaid: false,
        ),
      );
    }

    final now = DateTime.now();
    DateTime nextDue = DateTime(now.year, now.month, _dueDay);
    if (nextDue.isBefore(now)) {
      nextDue = DateTime(now.year, now.month + 1, _dueDay);
    }

    final bill = RecurringBill(
      workspaceId: _selectedWorkspaceId,
      title: title,
      category: _category,
      totalAmount: total,
      frequency: _frequency,
      dueDay: _dueDay,
      nextDueDate: nextDue,
      notes: _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
      members: members,
    );

    final billRepo = context.read<IRecurringBillRepository>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await billRepo.save(bill);
      widget.onBillAdded();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save recurring bill: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _totalAmount;
    final count = _selectedMemberIds.length;
    final perPerson = count > 0 && total.paisa > 0
        ? total.allocate(List.filled(count, 1)).first
        : Money.fromPaisa(0);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 520,
        constraints: const BoxConstraints(maxHeight: 700),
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
          ],
        ),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 16, 16),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.amber.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.amber.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Icon(
                      Icons.event_repeat_rounded,
                      color: AppTheme.amber,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add Recurring Bill or Rent',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'Track monthly rent, utility bills, and contributions',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.mutedLight,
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

            // Scrollable Content
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(22),
                children: [
                  // Title
                  const Text(
                    'BILL TITLE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppTheme.mutedLight,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _titleController,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'e.g. October Rent, K-Electric, WiFi bill',
                      filled: true,
                      fillColor: AppTheme.surfaceCard,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.borderColor),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Category & Total Amount
                  Row(
                    children: [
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
                                child: DropdownButton<RecurringCategory>(
                                  value: _category,
                                  isExpanded: true,
                                  dropdownColor: AppTheme.elevatedSurface,
                                  items: RecurringCategory.values.map((c) {
                                    return DropdownMenuItem(
                                      value: c,
                                      child: Text(
                                        c.name.toUpperCase(),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (v) {
                                    if (v != null) setState(() => _category = v);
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
                                  borderSide:
                                      const BorderSide(color: AppTheme.borderColor),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Due Day Slider & Workspace
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Text(
                                  'DUE DAY OF MONTH',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                    color: AppTheme.mutedLight,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  'Day $_dueDay',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.amber,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Slider(
                              value: _dueDay.toDouble(),
                              min: 1,
                              max: 28,
                              divisions: 27,
                              activeColor: AppTheme.amber,
                              inactiveColor: AppTheme.surfaceCard,
                              onChanged: (val) =>
                                  setState(() => _dueDay = val.round()),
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
                                          fontSize: 12,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() => _selectedWorkspaceId = v);
                                    }
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Contributing Roommates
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
                            const Text(
                              'Contributing Roommates / Members',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            const Spacer(),
                            if (count > 0)
                              Text(
                                '~ ${perPerson.formatted} each',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.brightEmerald,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: widget.people.map((p) {
                            final isSelected = _selectedMemberIds.contains(p.id);
                            return FilterChip(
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
                              onSelected: (val) {
                                setState(() {
                                  if (val) {
                                    _selectedMemberIds.add(p.id);
                                  } else if (_selectedMemberIds.length > 1) {
                                    _selectedMemberIds.remove(p.id);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Notes / Payment Info
                  const Text(
                    'BILL NOTES / ACCOUNT INFO (OPTIONAL)',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: AppTheme.mutedLight,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _notesController,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'e.g. K-Electric Consumer # 04000189281, Landlord Raast',
                      filled: true,
                      fillColor: AppTheme.surfaceCard,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.borderColor),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Footer
            const Divider(height: 1, color: AppTheme.borderColor),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                  ),
                  const Spacer(),
                  AppScaleTap(
                    onTap: _submitBill,
                    child: FilledButton.icon(
                      onPressed: _submitBill,
                      icon: const Icon(Icons.add_task_rounded, size: 16),
                      label: const Text('Create Recurring Bill'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.emerald,
                        foregroundColor: const Color(0xFF06101B),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
