import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'budget_models.dart';

Future<void> showSetBudgetDialog(
  BuildContext context, {
  CategoryBudget? existingBudget,
  String? defaultCategory,
  String? workspaceId,
  required int month,
  required int year,
  required VoidCallback onBudgetSaved,
}) async {
  await showAppDialog(
    context: context,
    builder: (ctx) => _SetBudgetDialogWidget(
      existingBudget: existingBudget,
      defaultCategory: defaultCategory,
      workspaceId: workspaceId,
      month: month,
      year: year,
      onBudgetSaved: onBudgetSaved,
    ),
  );
}

class _SetBudgetDialogWidget extends StatefulWidget {
  const _SetBudgetDialogWidget({
    this.existingBudget,
    this.defaultCategory,
    this.workspaceId,
    required this.month,
    required this.year,
    required this.onBudgetSaved,
  });

  final CategoryBudget? existingBudget;
  final String? defaultCategory;
  final String? workspaceId;
  final int month;
  final int year;
  final VoidCallback onBudgetSaved;

  @override
  State<_SetBudgetDialogWidget> createState() => _SetBudgetDialogWidgetState();
}

class _SetBudgetDialogWidgetState extends State<_SetBudgetDialogWidget> {
  final _amountController = TextEditingController();
  final _categoryController = TextEditingController();
  late double _alertThreshold;
  bool _saving = false;

  static const List<String> standardCategories = [
    'Utilities',
    'Groceries',
    'Rent',
    'Internet & Wi-Fi',
    'Dining & Food',
    'Fuel & Transport',
    'Flat Maintenance',
    'General',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.existingBudget != null) {
      _categoryController.text = widget.existingBudget!.category;
      _amountController.text =
          widget.existingBudget!.limitAmount.rupees.toString();
      _alertThreshold = widget.existingBudget!.alertThreshold;
    } else {
      _categoryController.text = widget.defaultCategory ?? 'Utilities';
      _amountController.text = '20000';
      _alertThreshold = 0.8;
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _categoryController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cat = _categoryController.text.trim();
    if (cat.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter or pick a category')),
      );
      return;
    }

    final rawAmount = int.tryParse(_amountController.text.trim()) ?? 0;
    if (rawAmount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid budget amount')),
      );
      return;
    }

    setState(() => _saving = true);
    final repo = context.read<IBudgetRepository>();

    final budget = (widget.existingBudget != null)
        ? widget.existingBudget!.copyWith(
            category: cat,
            limitAmount: Money.fromRupees(rawAmount),
            alertThreshold: _alertThreshold,
          )
        : CategoryBudget(
            workspaceId: widget.workspaceId,
            category: cat,
            month: widget.month,
            year: widget.year,
            limitAmount: Money.fromRupees(rawAmount),
            alertThreshold: _alertThreshold,
          );

    try {
      await repo.save(budget);
      if (!mounted) return;
      widget.onBudgetSaved();
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Budget for "$cat" saved!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save budget: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (widget.existingBudget == null) return;
    setState(() => _saving = true);
    final repo = context.read<IBudgetRepository>();
    try {
      await repo.delete(widget.existingBudget!.id);
      if (!mounted) return;
      widget.onBudgetSaved();
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Budget for "${widget.existingBudget!.category}" removed.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete budget: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final monthLabel = '${months[widget.month - 1]} ${widget.year}';

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 480),
        decoration: BoxDecoration(
          color: AppTheme.darkTeal,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppTheme.borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 30,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppTheme.glassEmerald,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: AppTheme.brightEmerald.withValues(alpha: 0.3)),
                    ),
                    child: const Icon(Icons.savings_outlined,
                        color: AppTheme.brightEmerald, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.existingBudget != null
                              ? 'Edit Category Budget'
                              : 'Set Category Budget',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'Target spending limit for $monthLabel',
                          style: const TextStyle(
                              fontSize: 12, color: AppTheme.mutedLight),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close,
                        size: 20, color: AppTheme.mutedLight),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Category Preset Chips
              const Text(
                'Category',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: standardCategories.map((cat) {
                  final isSelected =
                      _categoryController.text.trim().toLowerCase() ==
                          cat.toLowerCase();
                  return AppScaleTap(
                    onTap: () => setState(() => _categoryController.text = cat),
                    child: AnimatedContainer(
                      duration: AppMotion.shortDuration,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.brightEmerald.withValues(alpha: 0.2)
                            : AppTheme.surfaceCard,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? AppTheme.brightEmerald
                              : AppTheme.borderColor,
                        ),
                      ),
                      child: Text(
                        cat,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight:
                              isSelected ? FontWeight.w800 : FontWeight.w600,
                          color: isSelected ? Colors.white : Colors.white70,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),

              // Category input
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.surfaceCard,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderColor),
                ),
                child: TextField(
                  controller: _categoryController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.label_outline,
                        color: AppTheme.mutedLight, size: 18),
                    hintText: 'Or enter custom category name',
                    hintStyle:
                        TextStyle(color: AppTheme.mutedLight, fontSize: 12),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Budget Limit Amount
              const Text(
                'Monthly Limit (PKR)',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.surfaceCard,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderColor),
                ),
                child: TextField(
                  controller: _amountController,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800),
                  decoration: const InputDecoration(
                    prefixText: 'Rs ',
                    prefixStyle: TextStyle(
                        color: AppTheme.brightEmerald,
                        fontWeight: FontWeight.w800,
                        fontSize: 16),
                    hintText: '25000',
                    hintStyle:
                        TextStyle(color: AppTheme.mutedLight, fontSize: 16),
                    border: InputBorder.none,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // Quick Amount Presets
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [5000, 15000, 25000, 45000, 80000].map((amt) {
                  return InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () =>
                        setState(() => _amountController.text = amt.toString()),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceCardLight,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.borderColor),
                      ),
                      child: Text(
                        'Rs $amt',
                        style: const TextStyle(
                            fontSize: 10,
                            color: AppTheme.mutedLight,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 18),

              // Alert Threshold Slider
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Early Warning Alert at',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white),
                  ),
                  Text(
                    '${(_alertThreshold * 100).toInt()}% of budget',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.amber,
                    ),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: AppTheme.amber,
                  inactiveTrackColor: Colors.white12,
                  thumbColor: AppTheme.amber,
                  trackHeight: 4,
                ),
                child: Slider(
                  value: _alertThreshold,
                  min: 0.5,
                  max: 0.95,
                  divisions: 9,
                  onChanged: (val) => setState(() => _alertThreshold = val),
                ),
              ),
              const SizedBox(height: 22),

              // Actions
              Row(
                children: [
                  if (widget.existingBudget != null) ...[
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _delete,
                      icon: const Icon(Icons.delete_outline,
                          size: 15, color: Color(0xFFEF4444)),
                      label: const Text('Delete',
                          style: TextStyle(
                              fontSize: 12, color: Color(0xFFEF4444))),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color:
                                const Color(0xFFEF4444).withValues(alpha: 0.5)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: AppScaleTap(
                      onTap: _saving ? null : _save,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: const Icon(Icons.check_rounded, size: 16),
                        label: Text(_saving ? 'Saving…' : 'Save Budget Target'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.emerald,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
