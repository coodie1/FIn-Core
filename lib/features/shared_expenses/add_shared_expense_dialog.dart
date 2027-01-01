import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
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
import 'widgets/animated_contribution_bar.dart';
import 'widgets/expense_draft_controller.dart';
import 'widgets/expense_sheet_palette.dart';
import 'widgets/liquid_segmented_control.dart';
import 'widgets/pkr_currency_input.dart';
import 'widgets/success_feedback.dart';

/// Stable keys for explicit targeting in shared expense creation tests.
abstract final class AddSharedExpenseKeys {
  static const Key sheetRoot = Key('add_shared_expense_sheet');
  static const Key closeButton = Key('add_shared_expense_close_btn');
  static const Key descField = Key('add_shared_expense_desc_field');
  static const Key amountField = Key('add_shared_expense_amount_field');
  static const Key categoryButton = Key('add_shared_expense_category_btn');
  static const Key dateButton = Key('add_shared_expense_date_btn');
  static const Key workspaceButton = Key('add_shared_expense_workspace_btn');
  static const Key paidByRow = Key('add_shared_expense_paid_by_row');
  static const Key openSplitButton = Key('add_shared_expense_open_split_btn');
  static const Key submitButton = Key('add_shared_expense_submit_btn');

  // Who Paid subview
  static const Key payerSingleTab = Key('who_paid_single_tab');
  static const Key payerMultipleTab = Key('who_paid_multiple_tab');
  static const Key payerDoneButton = Key('who_paid_done_btn');
  static Key payerRow(String personId) => Key('who_paid_row_$personId');
  static Key payerAmountField(String personId) =>
      Key('who_paid_amount_$personId');

  // Split Expense subview
  static const Key splitApplyButton = Key('split_expense_apply_btn');
  static Key splitTab(AdvancedSplitType t) => Key('split_tab_${t.name}');
  static Key participantRow(String personId) => Key('split_part_$personId');
  static Key unequalField(String personId) => Key('split_unequal_$personId');
  static Key percentField(String personId) => Key('split_percent_$personId');
  static Key shareMinus(String personId) => Key('split_share_minus_$personId');
  static Key sharePlus(String personId) => Key('split_share_plus_$personId');
}

enum _ExpenseSheetView { main, whoPaid, split }

const List<String> _kExpenseCategories = [
  'Food & Dining',
  'Rent',
  'Groceries',
  'Utilities',
  'Electricity',
  'Internet',
  'Water',
  'Travel & Fuel',
  'Entertainment',
  'Other',
];

Future<void> showAddSharedExpenseDialog(
  BuildContext context, {
  required List<Person> people,
  required List<Workspace> workspaces,
  required String activeWorkspaceName,
  required VoidCallback onExpenseAdded,
  DateTime? initialDate,
  String? currentUserPersonId,
}) async {
  if (people.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Please add at least one person first.')),
    );
    return;
  }

  final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
  final hostContext = context;

  final saved = await showModalBottomSheet<({String desc, Money amount})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    sheetAnimationStyle: reduce
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: Duration(milliseconds: 380),
            reverseDuration: Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
    builder: (ctx) => _AddSharedExpenseSheet(
      people: people,
      workspaces: workspaces,
      activeWorkspaceName: activeWorkspaceName,
      initialDate: initialDate,
      currentUserPersonId: currentUserPersonId,
      onExpenseAdded: onExpenseAdded,
    ),
  );

  if (saved != null && hostContext.mounted) {
    showExpenseRecordedToast(
      hostContext,
      description: saved.desc,
      amount: saved.amount,
    );
  }
}

class _AddSharedExpenseSheet extends StatefulWidget {
  const _AddSharedExpenseSheet({
    required this.people,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.onExpenseAdded,
    this.initialDate,
    this.currentUserPersonId,
  });

  final List<Person> people;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final VoidCallback onExpenseAdded;
  final DateTime? initialDate;
  final String? currentUserPersonId;

  @override
  State<_AddSharedExpenseSheet> createState() => _AddSharedExpenseSheetState();
}

class _AddSharedExpenseSheetState extends State<_AddSharedExpenseSheet> {
  late ExpenseDraftState _draft;
  ExpenseDraftState? _subviewSnapshot;
  _ExpenseSheetView _view = _ExpenseSheetView.main;

  late final TextEditingController _amountCtrl;
  late final TextEditingController _descCtrl;
  final FocusNode _amountFocus = FocusNode();
  final FocusNode _descFocus = FocusNode();

  final Map<String, TextEditingController> _payerCtrls = {};
  final Map<String, TextEditingController> _unequalCtrls = {};
  final Map<String, TextEditingController> _percentCtrls = {};

  bool _isSubmitting = false;
  bool _amountError = false;
  bool _interactedAmount = false;
  bool _interactedDesc = false;
  bool _interactedPayers = false;
  bool _interactedSplit = false;
  String? _inlineError;
  int _shakeTrigger = 0;

  bool get _isWorkspaceValid => widget.workspaces.any(
        (w) => w.id == _draft.workspaceId && w.id.trim().isNotEmpty,
      );

  String? get _mainValidationError {
    if (!_isWorkspaceValid) {
      return 'Select a valid workspace before recording.';
    }
    return _draft.validateAll(widget.people);
  }

  @override
  void initState() {
    super.initState();
    final activeWs = widget.workspaces
        .where((w) => w.name == widget.activeWorkspaceName)
        .firstOrNull;
    final defaultWsId = activeWs?.id ??
        widget.workspaces
            .where((w) => w.type == WorkspaceType.household)
            .firstOrNull
            ?.id ??
        widget.workspaces.first.id;

    _draft = ExpenseDraftState.initial(
      people: widget.people,
      workspaceId: defaultWsId,
      date: widget.initialDate ?? DateTime.now(),
      currentUserPersonId: widget.currentUserPersonId,
    );

    _amountCtrl = TextEditingController();
    _descCtrl = TextEditingController();

    for (final p in widget.people) {
      _payerCtrls[p.id] = TextEditingController();
      _unequalCtrls[p.id] = TextEditingController();
      final bps = _draft.percentBasisPoints[p.id] ?? 0;
      _percentCtrls[p.id] = TextEditingController(
        text: bps == 0 ? '' : _bpsToEditableString(bps),
      );
    }
  }

  static String _bpsToEditableString(int bps) {
    final whole = bps ~/ 100;
    final rem = bps % 100;
    if (rem == 0) return '$whole';
    if (rem % 10 == 0) return '$whole.${rem ~/ 10}';
    return '$whole.${rem.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _descCtrl.dispose();
    _amountFocus.dispose();
    _descFocus.dispose();
    for (final c in _payerCtrls.values) {
      c.dispose();
    }
    for (final c in _unequalCtrls.values) {
      c.dispose();
    }
    for (final c in _percentCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _displayNameFor(Person p) {
    if (widget.currentUserPersonId != null &&
        p.id == widget.currentUserPersonId) {
      return 'You';
    }
    return p.name;
  }

  List<Person> get _orderedPeople {
    final selfId = widget.currentUserPersonId;
    if (selfId == null) return widget.people;
    return [
      for (final p in widget.people)
        if (p.id == selfId) p,
      for (final p in widget.people)
        if (p.id != selfId) p,
    ];
  }

  String get _payerSummary {
    if (!_draft.isMultiplePayers) {
      final p = widget.people
          .where((e) => e.id == _draft.singlePayerId)
          .firstOrNull;
      return p != null ? _displayNameFor(p) : 'Select payer';
    }
    final count = _draft.selectedPayerIds.length;
    if (count == 0) return 'None selected';
    if (count == 1) {
      final p = widget.people
          .where((e) => e.id == _draft.selectedPayerIds.first)
          .firstOrNull;
      return p != null ? _displayNameFor(p) : '1 payer';
    }
    final firstTwo = _orderedPeople
        .where((p) => _draft.selectedPayerIds.contains(p.id))
        .take(2)
        .map((p) => _displayNameFor(p).split(' ').first)
        .join(', ');
    return count > 2 ? '$firstTwo +${count - 2}' : '$firstTwo ($count)';
  }

  String get _activeWorkspaceName {
    return widget.workspaces
            .where((w) => w.id == _draft.workspaceId)
            .firstOrNull
            ?.name ??
        widget.activeWorkspaceName;
  }

  void _syncControllersFromDraft() {
    for (final p in widget.people) {
      final paid = _draft.payerAmountsPaisa[p.id] ?? 0;
      final paidText = PkrCurrencyInputFormatter.formatPaisa(paid);
      if (_payerCtrls[p.id]!.text != paidText) {
        _payerCtrls[p.id]!.text = paidText;
      }
      final u = _draft.unequalPaisa[p.id] ?? 0;
      final uText = PkrCurrencyInputFormatter.formatPaisa(u);
      if (_unequalCtrls[p.id]!.text != uText) {
        _unequalCtrls[p.id]!.text = uText;
      }
      final bps = _draft.percentBasisPoints[p.id] ?? 0;
      final pText = bps == 0 ? '' : _bpsToEditableString(bps);
      if (_percentCtrls[p.id]!.text != pText) {
        _percentCtrls[p.id]!.text = pText;
      }
    }
  }

  void _openWhoPaid() {
    FocusScope.of(context).unfocus();
    _subviewSnapshot = _draft.copy();
    if (_draft.selectedPayerIds.isEmpty) {
      _draft.selectedPayerIds.add(_draft.singlePayerId);
    }
    _syncControllersFromDraft();
    setState(() {
      _inlineError = null;
      _view = _ExpenseSheetView.whoPaid;
    });
  }

  void _openSplit() {
    FocusScope.of(context).unfocus();
    _subviewSnapshot = _draft.copy();
    _seedCurrentSplitModeIfEmpty();
    _syncControllersFromDraft();
    setState(() {
      _inlineError = null;
      _view = _ExpenseSheetView.split;
    });
  }

  void _seedCurrentSplitModeIfEmpty() {
    final included = _orderedPeople
        .where((p) => _draft.includedPersonIds.contains(p.id))
        .toList();
    if (included.isEmpty) return;

    if (_draft.splitType == AdvancedSplitType.unequal &&
        _draft.unequalSumPaisa(widget.people) == 0 &&
        _draft.amountPaisa > 0) {
      final equal = SharedExpenseCalcEngine.calculateEqualSplit(
        total: _draft.totalMoney,
        personIds: [for (final p in included) p.id],
      );
      for (final p in included) {
        _draft.unequalPaisa[p.id] = equal[p.id]?.paisa ?? 0;
      }
    } else if (_draft.splitType == AdvancedSplitType.percentage &&
        _draft.percentSumBasisPoints(widget.people) == 0) {
      final eqBps = ExpenseDraftState.allocateEqualBasisPoints(included.length);
      for (var i = 0; i < included.length; i++) {
        _draft.percentBasisPoints[included[i].id] = eqBps[i];
      }
    }
  }

  void _cancelSubview() {
    FocusScope.of(context).unfocus();
    final snap = _subviewSnapshot;
    if (snap != null) {
      if (_view == _ExpenseSheetView.whoPaid) {
        _draft.restorePayersFrom(snap);
      } else if (_view == _ExpenseSheetView.split) {
        _draft.restoreSplitFrom(snap);
      }
      _syncControllersFromDraft();
    }
    setState(() {
      _subviewSnapshot = null;
      _inlineError = null;
      _view = _ExpenseSheetView.main;
    });
  }

  void _commitWhoPaid() {
    final err = _draft.validatePayers();
    if (err != null) {
      setState(() {
        _inlineError = err;
        _shakeTrigger++;
      });
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _subviewSnapshot = null;
      _inlineError = null;
      _view = _ExpenseSheetView.main;
    });
  }

  void _commitSplit() {
    final err = _draft.validateSplit(widget.people);
    if (err != null) {
      setState(() {
        _inlineError = err;
        _shakeTrigger++;
      });
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _subviewSnapshot = null;
      _inlineError = null;
      _view = _ExpenseSheetView.main;
    });
  }

  Future<void> _requestDismiss() async {
    if (_isSubmitting) return;
    if (_view != _ExpenseSheetView.main) {
      _cancelSubview();
      return;
    }
    if (!_draft.isDirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ExpenseSheetPalette.sheetBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: ExpenseSheetPalette.standardBorder),
        ),
        title: const Text(
          'Discard expense?',
          style: TextStyle(
            color: ExpenseSheetPalette.primaryText,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: const Text(
          'Your unsaved expense draft will be lost.',
          style: TextStyle(
            color: ExpenseSheetPalette.secondaryText,
            fontSize: 13.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(
              'Keep editing',
              style: TextStyle(color: ExpenseSheetPalette.primaryAction),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Discard',
              style: TextStyle(color: ExpenseSheetPalette.coralDebt),
            ),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _pickCategory() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: ExpenseSheetPalette.sheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetHandle(),
              const SizedBox(height: 14),
              const Text(
                'Choose category',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: ExpenseSheetPalette.primaryText,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _kExpenseCategories.length,
                  separatorBuilder: (_, __) => const Divider(
                    height: 1,
                    color: ExpenseSheetPalette.subtleBorder,
                  ),
                  itemBuilder: (_, idx) {
                    final cat = _kExpenseCategories[idx];
                    final selected = cat == _draft.category;
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: Icon(
                        expenseCategoryIcon(cat),
                        color: selected
                            ? ExpenseSheetPalette.primaryAction
                            : ExpenseSheetPalette.secondaryText,
                        size: 20,
                      ),
                      title: Text(
                        cat,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                          color: ExpenseSheetPalette.primaryText,
                        ),
                      ),
                      trailing: selected
                          ? const Icon(
                              Icons.check_rounded,
                              color: ExpenseSheetPalette.primaryAction,
                              size: 19,
                            )
                          : null,
                      onTap: () => Navigator.of(ctx).pop(cat),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _draft.category = chosen);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _draft.date,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 2),
      builder: (ctx, child) => Theme(
        data: AppTheme.darkTheme.copyWith(
          colorScheme: const ColorScheme.dark(
            primary: ExpenseSheetPalette.primaryAction,
            onPrimary: ExpenseSheetPalette.primaryActionInk,
            surface: ExpenseSheetPalette.sheetBackground,
            onSurface: ExpenseSheetPalette.primaryText,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _draft.date = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _draft.date.hour,
          _draft.date.minute,
        );
      });
    }
  }

  Future<void> _pickWorkspace() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: ExpenseSheetPalette.sheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetHandle(),
              const SizedBox(height: 14),
              const Text(
                'Select workspace',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: ExpenseSheetPalette.primaryText,
                ),
              ),
              const SizedBox(height: 10),
              for (final w in widget.workspaces)
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(
                    w.isSharedWorkspace
                        ? Icons.apartment_rounded
                        : Icons.person_outline_rounded,
                    color: w.id == _draft.workspaceId
                        ? ExpenseSheetPalette.primaryAction
                        : ExpenseSheetPalette.secondaryText,
                  ),
                  title: Text(
                    w.name,
                    style: const TextStyle(
                      color: ExpenseSheetPalette.primaryText,
                      fontSize: 14.5,
                    ),
                  ),
                  trailing: w.id == _draft.workspaceId
                      ? const Icon(
                          Icons.check_rounded,
                          color: ExpenseSheetPalette.primaryAction,
                          size: 19,
                        )
                      : null,
                  onTap: () => Navigator.of(ctx).pop(w.id),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _draft.workspaceId = chosen);
    }
  }

  Future<void> _submitExpense() async {
    if (_isSubmitting) return;
    _draft.description = _descCtrl.text;

    final err = _mainValidationError;
    if (err != null) {
      setState(() {
        _interactedAmount = true;
        _interactedDesc = true;
        _amountError = _draft.amountPaisa <= 0;
        _inlineError = err;
        _shakeTrigger++;
      });
      return;
    }

    final total = _draft.totalMoney;
    final allocations = _draft.computeAllocations(widget.people);
    final contributions = _draft.computePayerContributions(widget.people);

    final allInvolvedIds = <String>{..._draft.includedPersonIds};
    if (!_draft.isMultiplePayers) {
      allInvolvedIds.add(_draft.singlePayerId);
    } else {
      for (final p in widget.people) {
        if ((contributions[p.id]?.paisa ?? 0) > 0) {
          allInvolvedIds.add(p.id);
        }
      }
    }

    final participants = <ExpenseParticipant>[
      for (final id in allInvolvedIds)
        ExpenseParticipant(
          personId: id,
          assignedShare: allocations[id] ?? Money.fromPaisa(0),
          actualContribution: contributions[id] ?? Money.fromPaisa(0),
        ),
    ];

    const uuid = Uuid();
    final txId = uuid.v4();
    final expenseId = uuid.v4();
    final cleanDesc = _draft.description.trim();

    final linkedTransaction = LedgerTransaction(
      id: txId,
      workspaceId: _draft.workspaceId,
      type: TransactionType.sharedExpense,
      description: cleanDesc,
      amount: total,
      category: _draft.category,
      date: _draft.date,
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
        ],
      ],
    );

    final sharedExpense = SharedExpense(
      id: expenseId,
      workspaceId: _draft.workspaceId,
      transactionId: txId,
      description: cleanDesc,
      totalAmount: total,
      splitMethod: _draft.domainSplitMethod,
      participants: participants,
      date: _draft.date,
    );

    final expRepo = context.read<ISharedExpenseRepository>();
    final txRepo = context.read<ITransactionRepository>();

    setState(() {
      _isSubmitting = true;
      _inlineError = null;
      _amountError = false;
    });

    try {
      await saveSharedExpenseWithTransaction(
        txRepo: txRepo,
        expRepo: expRepo,
        transaction: linkedTransaction,
        expense: sharedExpense,
      );
    } catch (e) {
      if (!mounted) return;
      final message = e is PairedSaveException
          ? e.message
          : 'Could not save expense: $e';
      setState(() {
        _isSubmitting = false;
        _inlineError = message;
        _shakeTrigger++;
      });
      return;
    }

    // Run dashboard refresh callback outside rollback boundary.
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

    HapticFeedback.lightImpact();
    if (mounted) {
      Navigator.of(context).pop((desc: cleanDesc, amount: total));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.90;
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestDismiss();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          key: AddSharedExpenseKeys.sheetRoot,
          constraints: BoxConstraints(maxHeight: maxH, maxWidth: 560),
          decoration: BoxDecoration(
            color: ExpenseSheetPalette.sheetBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            border: Border.all(color: ExpenseSheetPalette.subtleBorder),
          ),
          child: SafeArea(
            top: false,
            child: reduce
                ? _buildActiveView()
                : AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    switchInCurve: AppCurves.liquid,
                    switchOutCurve: AppCurves.exit,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.04, 0),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                    child: _buildActiveView(),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveView() => switch (_view) {
        _ExpenseSheetView.main => KeyedSubtree(
            key: const ValueKey('view_main'),
            child: _buildMainView(),
          ),
        _ExpenseSheetView.whoPaid => KeyedSubtree(
            key: const ValueKey('view_who_paid'),
            child: _buildWhoPaidView(),
          ),
        _ExpenseSheetView.split => KeyedSubtree(
            key: const ValueKey('view_split'),
            child: _buildSplitView(),
          ),
      };

  // ---------------------------------------------------------------------------
  // VIEW 0 — ADD EXPENSE (Reference A, left screen)
  // ---------------------------------------------------------------------------
  Widget _buildMainView() {
    final ordered = _orderedPeople;
    final allocations = _draft.computeAllocations(widget.people);
    final selectedCount = _draft.includedPersonIds.length;
    final mq = MediaQuery.of(context);
    final isLargeText = mq.textScaler.scale(1.0) >= 1.4;
    final stackCategoryDate = isLargeText || mq.size.width < 350;
    final dateStr = DateFormat('MMM d, yyyy').format(_draft.date);
    final mainErr = _mainValidationError;
    final canSubmit = mainErr == null && !_isSubmitting;

    final String? footerHelper;
    if (_inlineError != null) {
      footerHelper = null;
    } else if (_isSubmitting) {
      footerHelper = null;
    } else if (mainErr != null) {
      if (_interactedAmount || _interactedDesc || _interactedPayers || _interactedSplit) {
        footerHelper = mainErr;
      } else {
        footerHelper = 'Enter an amount and description to continue.';
      }
    } else {
      footerHelper = null;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildSheetHeader(title: 'Add expense', onClose: _requestDismiss),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 2, 18, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValidationShake(
                  triggerCount: _amountError ? _shakeTrigger : 0,
                  child: ExpenseAmountPanel(
                    controller: _amountCtrl,
                    fieldKey: AddSharedExpenseKeys.amountField,
                    focusNode: _amountFocus,
                    hasError: _amountError,
                    onChanged: (raw) {
                      final parsed =
                          PkrCurrencyInputFormatter.parseFormatted(raw);
                      setState(() {
                        _interactedAmount = true;
                        _draft.amountPaisa = parsed?.paisa ?? 0;
                        if (_draft.amountPaisa > 0) _amountError = false;
                        _inlineError = null;
                      });
                    },
                  ),
                ),
                const SizedBox(height: 8),

                // Description field with dynamic category icon
                Container(
                  decoration: BoxDecoration(
                    color: ExpenseSheetPalette.secondarySurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ExpenseSheetPalette.standardBorder,
                    ),
                  ),
                  child: TextField(
                    key: AddSharedExpenseKeys.descField,
                    controller: _descCtrl,
                    focusNode: _descFocus,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(
                      color: ExpenseSheetPalette.primaryText,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      prefixIcon: Icon(
                        expenseCategoryIcon(_draft.category),
                        color: ExpenseSheetPalette.secondaryText,
                        size: 20,
                      ),
                      hintText: 'What was this expense for?',
                      hintStyle: const TextStyle(
                        color: ExpenseSheetPalette.mutedText,
                        fontWeight: FontWeight.w400,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                    ),
                    onChanged: (v) {
                      setState(() {
                        _interactedDesc = true;
                        _draft.description = v;
                        _inlineError = null;
                      });
                    },
                  ),
                ),
                const SizedBox(height: 8),

                // Compact Category & Date controls
                if (stackCategoryDate) ...[
                  _compactPickerTile(
                    key: AddSharedExpenseKeys.categoryButton,
                    icon: Icons.label_outline_rounded,
                    label: _draft.category,
                    onTap: _pickCategory,
                  ),
                  const SizedBox(height: 8),
                  _compactPickerTile(
                    key: AddSharedExpenseKeys.dateButton,
                    icon: Icons.calendar_today_outlined,
                    label: dateStr,
                    onTap: _pickDate,
                  ),
                ] else
                  Row(
                    children: [
                      Expanded(
                        child: _compactPickerTile(
                          key: AddSharedExpenseKeys.categoryButton,
                          icon: Icons.label_outline_rounded,
                          label: _draft.category,
                          onTap: _pickCategory,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _compactPickerTile(
                          key: AddSharedExpenseKeys.dateButton,
                          icon: Icons.calendar_today_outlined,
                          label: dateStr,
                          onTap: _pickDate,
                        ),
                      ),
                    ],
                  ),

                if (widget.workspaces.length > 1) ...[
                  const SizedBox(height: 8),
                  _compactNavRow(
                    key: AddSharedExpenseKeys.workspaceButton,
                    icon: Icons.apartment_rounded,
                    label: 'Workspace',
                    value: _activeWorkspaceName,
                    onTap: _pickWorkspace,
                  ),
                ],
                const SizedBox(height: 8),

                // Paid by summary row -> opens Who paid? subview
                _compactNavRow(
                  key: AddSharedExpenseKeys.paidByRow,
                  icon: Icons.person_outline_rounded,
                  label: 'Paid by',
                  value: _payerSummary,
                  onTap: _openWhoPaid,
                ),
                const SizedBox(height: 10),

                // Split method header + liquid segmented control
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Split method',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: ExpenseSheetPalette.primaryText,
                        ),
                      ),
                    ),
                    TextButton(
                      key: AddSharedExpenseKeys.openSplitButton,
                      onPressed: _openSplit,
                      style: TextButton.styleFrom(
                        foregroundColor: ExpenseSheetPalette.primaryAction,
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(48, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text(
                        'Customize',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                LiquidSegmentedControl<AdvancedSplitType>(
                  height: 42,
                  selectedValue: _draft.splitType,
                  onChanged: (next) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _interactedSplit = true;
                      _draft.splitType = next;
                      _inlineError = null;
                    });
                    if (next != AdvancedSplitType.equal) {
                      _openSplit();
                    }
                  },
                  segments: [
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.equal),
                      value: AdvancedSplitType.equal,
                      label: 'Equal',
                    ),
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal),
                      value: AdvancedSplitType.unequal,
                      label: 'Unequal',
                    ),
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.percentage),
                      value: AdvancedSplitType.percentage,
                      label: 'Percent',
                    ),
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.shares),
                      value: AdvancedSplitType.shares,
                      label: 'Shares',
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Split between header + animated participant rows
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Split between',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: ExpenseSheetPalette.primaryText,
                        ),
                      ),
                    ),
                    Text(
                      '$selectedCount selected',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: ExpenseSheetPalette.secondaryText,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                for (final p in ordered)
                  _MainParticipantRow(
                    key: AddSharedExpenseKeys.participantRow(p.id),
                    name: _displayNameFor(p),
                    avatarName: _displayNameFor(p),
                    selected: _draft.includedPersonIds.contains(p.id),
                    amount: _draft.includedPersonIds.contains(p.id)
                        ? (allocations[p.id] ?? Money.fromPaisa(0))
                        : Money.fromPaisa(0),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _interactedSplit = true;
                        if (_draft.includedPersonIds.contains(p.id)) {
                          if (_draft.includedPersonIds.length > 1) {
                            _draft.includedPersonIds.remove(p.id);
                          }
                        } else {
                          _draft.includedPersonIds.add(p.id);
                          _draft.shares.putIfAbsent(p.id, () => 1);
                          _draft.unequalPaisa.putIfAbsent(p.id, () => 0);
                          _draft.percentBasisPoints.putIfAbsent(p.id, () => 0);
                        }
                        _inlineError = null;
                      });
                    },
                  ),

                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: _inlineError != null
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: ValidationShake(
                            triggerCount: _shakeTrigger,
                            child: _ErrorBanner(message: _inlineError!),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
        _buildPrimaryFooter(
          buttonKey: AddSharedExpenseKeys.submitButton,
          label: _isSubmitting ? 'Saving…' : 'Record expense',
          isLoading: _isSubmitting,
          helperText: footerHelper,
          onPressed: canSubmit ? _submitExpense : null,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // VIEW 1 — WHO PAID? (Reference A, center & right screens)
  // ---------------------------------------------------------------------------
  ({bool isValid, String title, String? subtitle, String trailing})
      _payerStatusSummary(Money total) {
    final sumPaid = _draft.multiplePayerSumPaisa;
    if (_draft.amountPaisa <= 0) {
      return (
        isValid: false,
        title: 'Enter expense amount first',
        subtitle: 'Set a positive total on the previous screen',
        trailing: 'Rs 0',
      );
    }
    if (_draft.selectedPayerIds.isEmpty) {
      return (
        isValid: false,
        title: 'Select at least one payer',
        subtitle: 'Choose who paid ${total.formatted}',
        trailing: total.formatted,
      );
    }
    final missingIds = _draft.missingPayerIds(widget.people);
    if (missingIds.isNotEmpty) {
      final missingNames = widget.people
          .where((p) => missingIds.contains(p.id))
          .map(_displayNameFor)
          .join(', ');
      final diff = _draft.amountPaisa - sumPaid;
      final trailing = diff > 0
          ? '${Money.fromPaisa(diff).formatted} left'
          : diff < 0
              ? 'Over ${Money.fromPaisa(-diff).formatted}'
              : 'Needs amount';
      return (
        isValid: false,
        title: 'Enter an amount for each selected payer',
        subtitle: missingNames,
        trailing: trailing,
      );
    }
    if (sumPaid != _draft.amountPaisa) {
      final diff = _draft.amountPaisa - sumPaid;
      if (diff > 0) {
        return (
          isValid: false,
          title: 'Remaining',
          subtitle:
              '${Money.fromPaisa(sumPaid).formatted} of ${total.formatted} paid',
          trailing: Money.fromPaisa(diff).formatted,
        );
      }
      return (
        isValid: false,
        title: 'Overpaid',
        subtitle:
            'Reduce contributions by ${Money.fromPaisa(-diff).formatted}',
        trailing: Money.fromPaisa(-diff).formatted,
      );
    }
    return (
      isValid: true,
      title: 'Paid in full',
      subtitle: _draft.selectedPayerIds.length == 1
          ? '1 payer covering full amount'
          : '${_draft.selectedPayerIds.length} payers reconciled',
      trailing: total.formatted,
    );
  }

  Widget _buildWhoPaidView() {
    final ordered = _orderedPeople;
    final payerErr = _draft.validatePayers();
    final total = _draft.totalMoney;
    final sumPaid = _draft.multiplePayerSumPaisa;
    final status = _payerStatusSummary(total);
    final barSegments = <ContributionSegment>[
      for (var i = 0; i < ordered.length; i++)
        if (_draft.selectedPayerIds.contains(ordered[i].id) &&
            (_draft.payerAmountsPaisa[ordered[i].id] ?? 0) > 0)
          ContributionSegment(
            id: ordered[i].id,
            label: _displayNameFor(ordered[i]),
            amountPaisa: _draft.payerAmountsPaisa[ordered[i].id] ?? 0,
            color: ExpenseSheetPalette.barColorForIndex(i),
          ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildSheetHeader(
          title: 'Who paid?',
          onBack: _cancelSubview,
          onClose: _cancelSubview,
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ReadOnlyAmountHeader(
                  amount: total,
                  subtitle: _descCtrl.text.trim().isEmpty
                      ? _draft.category
                      : _descCtrl.text.trim(),
                ),
                const SizedBox(height: 12),
                LiquidSegmentedControl<bool>(
                  height: 44,
                  selectedValue: _draft.isMultiplePayers,
                  onChanged: (isMulti) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _interactedPayers = true;
                      _draft.isMultiplePayers = isMulti;
                      if (isMulti && _draft.selectedPayerIds.isEmpty) {
                        _draft.selectedPayerIds.add(_draft.singlePayerId);
                      }
                      if (isMulti &&
                          _draft.selectedPayerIds.length == 1 &&
                          (_draft.payerAmountsPaisa[
                                      _draft.selectedPayerIds.first] ??
                                  0) ==
                              0 &&
                          _draft.amountPaisa > 0) {
                        final id = _draft.selectedPayerIds.first;
                        _draft.payerAmountsPaisa[id] = _draft.amountPaisa;
                        _payerCtrls[id]!.text =
                            PkrCurrencyInputFormatter.formatPaisa(
                          _draft.amountPaisa,
                        );
                      }
                      _inlineError = null;
                    });
                  },
                  segments: const [
                    LiquidSegment(
                      key: AddSharedExpenseKeys.payerSingleTab,
                      value: false,
                      label: 'Single',
                    ),
                    LiquidSegment(
                      key: AddSharedExpenseKeys.payerMultipleTab,
                      value: true,
                      label: 'Multiple',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final p in ordered)
                  _draft.isMultiplePayers
                      ? _buildMultiPayerRow(p)
                      : _buildSinglePayerRow(p),
                if (_draft.isMultiplePayers) ...[
                  const SizedBox(height: 12),
                  AnimatedContributionBar(
                    segments: barSegments,
                    totalPaisa: _draft.amountPaisa,
                    height: 28,
                    semanticSummary:
                        'Paid ${Money.fromPaisa(sumPaid).formatted} of ${total.formatted}',
                  ),
                  const SizedBox(height: 10),
                  _StatusSummaryRow(
                    isValid: status.isValid,
                    title: status.title,
                    subtitle: status.subtitle,
                    trailing: status.trailing,
                  ),
                ],
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: _inlineError != null
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: ValidationShake(
                            triggerCount: _shakeTrigger,
                            child: _ErrorBanner(message: _inlineError!),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
        _buildPrimaryFooter(
          buttonKey: AddSharedExpenseKeys.payerDoneButton,
          label: 'Done',
          onPressed: payerErr == null ? _commitWhoPaid : null,
        ),
      ],
    );
  }

  Widget _buildSinglePayerRow(Person p) {
    final selected = _draft.singlePayerId == p.id;
    final name = _displayNameFor(p);
    return InkWell(
      key: AddSharedExpenseKeys.payerRow(p.id),
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          _draft.singlePayerId = p.id;
          _inlineError = null;
        });
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Row(
          children: [
            _NavyAvatar(name: name, highlighted: selected),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: ExpenseSheetPalette.primaryText,
                ),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? ExpenseSheetPalette.primaryAction
                      : ExpenseSheetPalette.mutedText,
                  width: 2,
                ),
              ),
              alignment: Alignment.center,
              child: AnimatedScale(
                scale: selected ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutBack,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: ExpenseSheetPalette.primaryAction,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMultiPayerRow(Person p) {
    final selected = _draft.selectedPayerIds.contains(p.id);
    final name = _displayNameFor(p);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          _AnimatedCheckSquare(
            key: AddSharedExpenseKeys.payerRow(p.id),
            checked: selected,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() {
                _interactedPayers = true;
                if (selected) {
                  _draft.selectedPayerIds.remove(p.id);
                } else {
                  _draft.selectedPayerIds.add(p.id);
                }
                _inlineError = null;
              });
            },
          ),
          const SizedBox(width: 10),
          _NavyAvatar(name: name, highlighted: selected),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected
                    ? ExpenseSheetPalette.primaryText
                    : ExpenseSheetPalette.secondaryText,
              ),
            ),
          ),
          if (selected) ...[
            const SizedBox(width: 8),
            SizedBox(
              width: 122,
              child: _InlineAmountField(
                fieldKey: AddSharedExpenseKeys.payerAmountField(p.id),
                controller: _payerCtrls[p.id]!,
                prefixText: 'Rs ',
                onChanged: (raw) {
                  final m = PkrCurrencyInputFormatter.parseFormatted(raw);
                  setState(() {
                    _draft.payerAmountsPaisa[p.id] = m?.paisa ?? 0;
                    _inlineError = null;
                  });
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // VIEW 2 — SPLIT EXPENSE (Reference B — Equal / Unequal / Percent / Shares)
  // ---------------------------------------------------------------------------
  Widget _buildSplitView() {
    final ordered = _orderedPeople;
    final allocations = _draft.computeAllocations(widget.people);
    final splitErr = _draft.validateSplit(widget.people);
    final total = _draft.totalMoney;

    final barSegments = <ContributionSegment>[
      for (var i = 0; i < ordered.length; i++)
        if (_draft.includedPersonIds.contains(ordered[i].id) &&
            (allocations[ordered[i].id]?.paisa ?? 0) > 0)
          ContributionSegment(
            id: ordered[i].id,
            label: _displayNameFor(ordered[i]),
            amountPaisa: allocations[ordered[i].id]!.paisa,
            color: ExpenseSheetPalette.barColorForIndex(i),
            displayPct: _draft.splitType == AdvancedSplitType.percentage
                ? ExpenseDraftState.formatBasisPoints(
                    _draft.percentBasisPoints[ordered[i].id] ?? 0,
                  )
                : _draft.splitType == AdvancedSplitType.shares
                    ? '${(((_draft.shares[ordered[i].id] ?? 1) / (_draft.totalShares(widget.people) > 0 ? _draft.totalShares(widget.people) : 1)) * 100).toStringAsFixed(1)}%'
                        .replaceAll('.0%', '%')
                    : null,
          ),
    ];

    final statusInfo = _splitStatusSummary(total);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildSheetHeader(
          title: 'Split expense',
          onBack: _cancelSubview,
          onClose: _cancelSubview,
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ReadOnlyAmountHeader(
                  amount: total,
                  subtitle: _descCtrl.text.trim().isEmpty
                      ? _draft.category
                      : _descCtrl.text.trim(),
                ),
                const SizedBox(height: 14),
                LiquidSegmentedControl<AdvancedSplitType>(
                  height: 44,
                  selectedValue: _draft.splitType,
                  onChanged: (next) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _draft.splitType = next;
                      _seedCurrentSplitModeIfEmpty();
                      _syncControllersFromDraft();
                      _inlineError = null;
                    });
                  },
                  segments: [
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.equal),
                      value: AdvancedSplitType.equal,
                      label: 'Equal',
                    ),
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal),
                      value: AdvancedSplitType.unequal,
                      label: 'Unequal',
                    ),
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.percentage),
                      value: AdvancedSplitType.percentage,
                      label: 'Percent',
                    ),
                    LiquidSegment(
                      key: AddSharedExpenseKeys.splitTab(AdvancedSplitType.shares),
                      value: AdvancedSplitType.shares,
                      label: 'Shares',
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                for (final p in ordered)
                  _buildSplitParticipantRow(
                    p,
                    allocations[p.id] ?? Money.fromPaisa(0),
                  ),
                const SizedBox(height: 14),
                AnimatedContributionBar(
                  segments: barSegments,
                  totalPaisa: _draft.amountPaisa,
                  height: 30,
                  semanticSummary: statusInfo.subtitle,
                ),
                const SizedBox(height: 12),
                _StatusSummaryRow(
                  isValid: splitErr == null && _draft.amountPaisa > 0,
                  title: statusInfo.title,
                  subtitle: statusInfo.subtitle,
                  trailing: statusInfo.trailing,
                ),
                if (_inlineError != null) ...[
                  const SizedBox(height: 10),
                  ValidationShake(
                    triggerCount: _shakeTrigger,
                    child: _ErrorBanner(message: _inlineError!),
                  ),
                ],
              ],
            ),
          ),
        ),
        _buildPrimaryFooter(
          buttonKey: AddSharedExpenseKeys.splitApplyButton,
          label: 'Apply split',
          onPressed: splitErr == null ? _commitSplit : null,
        ),
      ],
    );
  }

  ({String title, String subtitle, String trailing}) _splitStatusSummary(
    Money total,
  ) {
    switch (_draft.splitType) {
      case AdvancedSplitType.equal:
        final n = _draft.includedPersonIds.length;
        return (
          title: 'Split equally',
          subtitle: n == 1 ? '1 participant' : '$n participants',
          trailing: total.formatted,
        );
      case AdvancedSplitType.unequal:
        final sum = _draft.unequalSumPaisa(widget.people);
        final diff = _draft.amountPaisa - sum;
        if (diff == 0 && _draft.amountPaisa > 0) {
          return (
            title: 'Remaining',
            subtitle: 'All ${total.formatted} allocated',
            trailing: 'Rs 0',
          );
        }
        return (
          title: diff > 0 ? 'Remaining' : 'Over-allocated',
          subtitle: diff > 0
              ? '${Money.fromPaisa(sum).formatted} of ${total.formatted} allocated'
              : 'Reduce allocations by ${Money.fromPaisa(-diff).formatted}',
          trailing: Money.fromPaisa(diff.abs()).formatted,
        );
      case AdvancedSplitType.percentage:
        final bps = _draft.percentSumBasisPoints(widget.people);
        final diff = 10000 - bps;
        if (diff == 0) {
          return (
            title: 'Allocated',
            subtitle: 'Total allocation is complete',
            trailing: '100%',
          );
        }
        return (
          title: diff > 0 ? 'Remaining' : 'Over-allocated',
          subtitle: diff > 0
              ? '${ExpenseDraftState.formatBasisPoints(bps)} allocated so far'
              : 'Reduce by ${ExpenseDraftState.formatBasisPoints(-diff)}',
          trailing: ExpenseDraftState.formatBasisPoints(bps),
        );
      case AdvancedSplitType.shares:
        final totalShares = _draft.totalShares(widget.people);
        final perShare = totalShares > 0
            ? Money.fromPaisa((_draft.amountPaisa + totalShares ~/ 2) ~/ totalShares)
            : Money.fromPaisa(0);
        return (
          title: totalShares == 1 ? '1 share' : '$totalShares shares',
          subtitle: totalShares > 0
              ? 'Each share is ${perShare.formatted}'
              : 'Add at least 1 share',
          trailing: '${perShare.formatted} / share',
        );
    }
  }

  Widget _buildSplitParticipantRow(Person p, Money allocation) {
    final included = _draft.includedPersonIds.contains(p.id);
    final name = _displayNameFor(p);
    final pctEquiv = _draft.amountPaisa > 0
        ? '${((allocation.paisa / _draft.amountPaisa) * 100).round()}%'
        : '0%';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _AnimatedCheckSquare(
            key: AddSharedExpenseKeys.participantRow(p.id),
            checked: included,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() {
                if (included) {
                  if (_draft.includedPersonIds.length > 1) {
                    _draft.includedPersonIds.remove(p.id);
                  }
                } else {
                  _draft.includedPersonIds.add(p.id);
                  _draft.shares.putIfAbsent(p.id, () => 1);
                  _draft.unequalPaisa.putIfAbsent(p.id, () => 0);
                  _draft.percentBasisPoints.putIfAbsent(p.id, () => 0);
                }
                _inlineError = null;
              });
            },
          ),
          const SizedBox(width: 10),
          _NavyAvatar(name: name, highlighted: included),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: included ? FontWeight.w500 : FontWeight.w400,
                color: included
                    ? ExpenseSheetPalette.primaryText
                    : ExpenseSheetPalette.mutedText,
              ),
            ),
          ),
          if (included)
            AnimatedSwitcher(
              duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: child,
              ),
              child: KeyedSubtree(
                key: ValueKey('split_ctrl_${p.id}_${_draft.splitType.name}'),
                child: switch (_draft.splitType) {
                  AdvancedSplitType.equal => AnimatedMoneyText(
                      money: allocation,
                      animateFromZeroOnMount: false,
                      duration: const Duration(milliseconds: 220),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ExpenseSheetPalette.primaryText,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  AdvancedSplitType.unequal => Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 122,
                          child: _InlineAmountField(
                            fieldKey: AddSharedExpenseKeys.unequalField(p.id),
                            controller: _unequalCtrls[p.id]!,
                            prefixText: 'Rs ',
                            onChanged: (raw) {
                              final m = PkrCurrencyInputFormatter.parseFormatted(raw);
                              setState(() {
                                _interactedSplit = true;
                                _draft.unequalPaisa[p.id] = m?.paisa ?? 0;
                                _inlineError = null;
                              });
                            },
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$pctEquiv · ${allocation.formatted}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: ExpenseSheetPalette.secondaryText,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  AdvancedSplitType.percentage => Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 96,
                          child: _InlinePercentField(
                            fieldKey: AddSharedExpenseKeys.percentField(p.id),
                            controller: _percentCtrls[p.id]!,
                            onChanged: (raw) {
                              final bps =
                                  ExpenseDraftState.parsePercentToBasisPoints(raw);
                              if (bps != null) {
                                setState(() {
                                  _interactedSplit = true;
                                  _draft.percentBasisPoints[p.id] = bps;
                                  _inlineError = null;
                                });
                              }
                            },
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          allocation.formatted,
                          style: const TextStyle(
                            fontSize: 11,
                            color: ExpenseSheetPalette.secondaryText,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  AdvancedSplitType.shares => Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ShareStepper(
                          count: _draft.shares[p.id] ?? 1,
                          minusKey: AddSharedExpenseKeys.shareMinus(p.id),
                          plusKey: AddSharedExpenseKeys.sharePlus(p.id),
                          onDecrement: () {
                            final cur = _draft.shares[p.id] ?? 1;
                            if (cur > 1) {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _interactedSplit = true;
                                _draft.shares[p.id] = cur - 1;
                              });
                            }
                          },
                          onIncrement: () {
                            final cur = _draft.shares[p.id] ?? 1;
                            if (cur < 100) {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _interactedSplit = true;
                                _draft.shares[p.id] = cur + 1;
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 3),
                        Text(
                          allocation.formatted,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: ExpenseSheetPalette.secondaryText,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                },
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Shared Sheet Helpers
  // ---------------------------------------------------------------------------
  Widget _sheetHandle() => Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: const Color(0xFF3E444D),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );

  Widget _buildSheetHeader({
    required String title,
    VoidCallback? onBack,
    required VoidCallback onClose,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _sheetHandle(),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: Row(
                children: [
                  if (onBack != null)
                    IconButton(
                      tooltip: 'Back',
                      onPressed: onBack,
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 44,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: ExpenseSheetPalette.primaryText,
                        size: 21,
                      ),
                    )
                  else
                    const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                        color: ExpenseSheetPalette.primaryText,
                      ),
                    ),
                  ),
                  IconButton(
                    key: AddSharedExpenseKeys.closeButton,
                    tooltip: 'Close',
                    onPressed: onClose,
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 44,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.close_rounded,
                      color: ExpenseSheetPalette.secondaryText,
                      size: 22,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _compactPickerTile({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) =>
      InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: ExpenseSheetPalette.secondarySurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ExpenseSheetPalette.standardBorder),
          ),
          child: Row(
            children: [
              Icon(icon, size: 17, color: ExpenseSheetPalette.secondaryText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: ExpenseSheetPalette.primaryText,
                  ),
                ),
              ),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: ExpenseSheetPalette.secondaryText,
              ),
            ],
          ),
        ),
      );

  Widget _compactNavRow({
    required Key key,
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    final stack = MediaQuery.textScalerOf(context).scale(1.0) >= 1.5;
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: ExpenseSheetPalette.secondarySurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ExpenseSheetPalette.standardBorder),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: ExpenseSheetPalette.secondaryText),
            const SizedBox(width: 10),
            if (stack)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: ExpenseSheetPalette.secondaryText,
                      ),
                    ),
                    Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ExpenseSheetPalette.primaryText,
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: ExpenseSheetPalette.secondaryText,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ExpenseSheetPalette.primaryText,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: ExpenseSheetPalette.secondaryText,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryFooter({
    required Key buttonKey,
    required String label,
    required VoidCallback? onPressed,
    String? helperText,
    bool isLoading = false,
  }) {
    final isDisabled = onPressed == null;
    final button = SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton(
        key: buttonKey,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: ExpenseSheetPalette.primaryAction,
          foregroundColor: ExpenseSheetPalette.primaryActionInk,
          disabledBackgroundColor: ExpenseSheetPalette.disabledActionFill,
          disabledForegroundColor: ExpenseSheetPalette.disabledActionText,
          side: isDisabled && !isLoading
              ? const BorderSide(
                  color: ExpenseSheetPalette.disabledActionBorder,
                  width: 0.9,
                )
              : BorderSide.none,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontFamily: AppTheme.fontFamily,
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: ExpenseSheetPalette.disabledActionText,
                ),
              )
            : Text(label),
      ),
    );

    return Container(
      decoration: const BoxDecoration(
        color: ExpenseSheetPalette.sheetBackground,
        border: Border(
          top: BorderSide(color: ExpenseSheetPalette.subtleBorder, width: 1),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            child: helperText != null && helperText.isNotEmpty
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        helperText,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: ExpenseSheetPalette.secondaryText,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Semantics(
            enabled: !isDisabled,
            button: true,
            child: isDisabled
                ? button
                : PressableScale(
                    enableHaptics: false,
                    child: button,
                  ),
          ),
        ],
      ),
    );
  }
}

class _MainParticipantRow extends StatelessWidget {
  const _MainParticipantRow({
    super.key,
    required this.name,
    required this.avatarName,
    required this.selected,
    required this.amount,
    required this.onTap,
  });

  final String name;
  final String avatarName;
  final bool selected;
  final Money amount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            children: [
              _NavyAvatar(name: avatarName, highlighted: selected),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                    color: selected
                        ? ExpenseSheetPalette.primaryText
                        : ExpenseSheetPalette.mutedText,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedOpacity(
                duration:
                    reduce ? Duration.zero : const Duration(milliseconds: 180),
                opacity: selected ? 1.0 : 0.35,
                child: AnimatedMoneyText(
                  money: amount,
                  animateFromZeroOnMount: false,
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: ExpenseSheetPalette.primaryText,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              AnimatedContainer(
                duration:
                    reduce ? Duration.zero : const Duration(milliseconds: 180),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? ExpenseSheetPalette.primaryAction
                      : Colors.transparent,
                  border: Border.all(
                    color: selected
                        ? ExpenseSheetPalette.primaryAction
                        : ExpenseSheetPalette.mutedText,
                    width: 1.6,
                  ),
                ),
                alignment: Alignment.center,
                child: AnimatedScale(
                  scale: selected ? 1.0 : 0.0,
                  duration:
                      reduce ? Duration.zero : const Duration(milliseconds: 180),
                  curve: Curves.easeOutBack,
                  child: const Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: ExpenseSheetPalette.primaryActionInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavyAvatar extends StatelessWidget {
  const _NavyAvatar({required this.name, this.highlighted = false});

  final String name;
  final bool highlighted;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: highlighted
              ? ExpenseSheetPalette.selectedPill
              : ExpenseSheetPalette.avatarFill,
          border: Border.all(
            color: highlighted
                ? ExpenseSheetPalette.primaryAction.withValues(alpha: 0.45)
                : ExpenseSheetPalette.avatarBorder.withValues(alpha: 0.45),
          ),
        ),
        child: Text(
          expenseInitials(name),
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: ExpenseSheetPalette.primaryText,
          ),
        ),
      );
}

class _AnimatedCheckSquare extends StatelessWidget {
  const _AnimatedCheckSquare({
    super.key,
    required this.checked,
    required this.onTap,
  });

  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        checked: checked,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: checked
                      ? ExpenseSheetPalette.primaryAction
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: checked
                        ? ExpenseSheetPalette.primaryAction
                        : ExpenseSheetPalette.mutedText,
                    width: 1.6,
                  ),
                ),
                alignment: Alignment.center,
                child: AnimatedScale(
                  scale: checked ? 1.0 : 0.0,
                  duration:
                      (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                  curve: Curves.easeOutBack,
                  child: const Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: ExpenseSheetPalette.primaryActionInk,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class _InlineAmountField extends StatelessWidget {
  const _InlineAmountField({
    required this.fieldKey,
    required this.controller,
    required this.prefixText,
    required this.onChanged,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String prefixText;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: ExpenseSheetPalette.secondarySurface,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: ExpenseSheetPalette.selectedBorder),
        ),
        alignment: Alignment.centerRight,
        child: TextField(
          key: fieldKey,
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [PkrCurrencyInputFormatter()],
          textAlign: TextAlign.right,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: ExpenseSheetPalette.primaryText,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            isDense: true,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.zero,
            prefixText: prefixText,
            prefixStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: ExpenseSheetPalette.secondaryText,
            ),
            hintText: '0',
            hintStyle: const TextStyle(color: ExpenseSheetPalette.mutedText),
          ),
          onChanged: onChanged,
        ),
      );
}

class _InlinePercentField extends StatelessWidget {
  const _InlinePercentField({
    required this.fieldKey,
    required this.controller,
    required this.onChanged,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: ExpenseSheetPalette.secondarySurface,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: ExpenseSheetPalette.selectedBorder),
        ),
        alignment: Alignment.centerRight,
        child: TextField(
          key: fieldKey,
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textAlign: TextAlign.right,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: ExpenseSheetPalette.primaryText,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: const InputDecoration(
            isDense: true,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.zero,
            suffixText: '%',
            suffixStyle: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ExpenseSheetPalette.secondaryText,
            ),
            hintText: '0',
            hintStyle: TextStyle(color: ExpenseSheetPalette.mutedText),
          ),
          onChanged: onChanged,
        ),
      );
}

class _ShareStepper extends StatelessWidget {
  const _ShareStepper({
    required this.count,
    required this.minusKey,
    required this.plusKey,
    required this.onDecrement,
    required this.onIncrement,
  });

  final int count;
  final Key minusKey;
  final Key plusKey;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) => Container(
        height: 38,
        decoration: BoxDecoration(
          color: ExpenseSheetPalette.secondarySurface,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: ExpenseSheetPalette.selectedBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              label: 'Decrease shares',
              child: InkWell(
                key: minusKey,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(10),
                ),
                onTap: onDecrement,
                child: const SizedBox(
                  width: 34,
                  height: 38,
                  child: Icon(
                    Icons.remove_rounded,
                    size: 17,
                    color: ExpenseSheetPalette.primaryText,
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 30,
              child: AnimatedSwitcher(
                duration:
                    (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: Tween<double>(begin: 0.85, end: 1.0).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: Text(
                  '$count',
                  key: ValueKey('share_cnt_$count'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: ExpenseSheetPalette.primaryText,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            Semantics(
              button: true,
              label: 'Increase shares',
              child: InkWell(
                key: plusKey,
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(10),
                ),
                onTap: onIncrement,
                child: const SizedBox(
                  width: 34,
                  height: 38,
                  child: Icon(
                    Icons.add_rounded,
                    size: 17,
                    color: ExpenseSheetPalette.primaryText,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

class _StatusSummaryRow extends StatelessWidget {
  const _StatusSummaryRow({
    required this.isValid,
    required this.title,
    this.subtitle,
    required this.trailing,
  });

  final bool isValid;
  final String title;
  final String? subtitle;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final accent = isValid
        ? ExpenseSheetPalette.mintSuccess
        : ExpenseSheetPalette.coralDebt;
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: accent.withValues(alpha: 0.14),
            border: Border.all(color: accent, width: 1.4),
          ),
          alignment: Alignment.center,
          child: Icon(
            isValid ? Icons.check_rounded : Icons.priority_high_rounded,
            size: 14,
            color: accent,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: isValid
                      ? ExpenseSheetPalette.mintSuccess
                      : ExpenseSheetPalette.primaryText,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: ExpenseSheetPalette.secondaryText,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          trailing,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            color: isValid
                ? ExpenseSheetPalette.primaryText
                : ExpenseSheetPalette.coralDebt,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: ExpenseSheetPalette.errorRed.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: ExpenseSheetPalette.errorRed.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 17,
                color: ExpenseSheetPalette.errorRed,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: ExpenseSheetPalette.errorRed,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}
