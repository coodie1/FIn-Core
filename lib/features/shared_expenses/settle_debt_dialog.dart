import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../presentation/shared_workspace/synchronized_money_text.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'shared_expense_calc_engine.dart';
import 'widgets/expense_sheet_palette.dart';
import 'widgets/liquid_segmented_control.dart';
import 'widgets/pkr_currency_input.dart';
import 'widgets/success_feedback.dart';

/// Stable keys for explicit targeting in settlement sheet tests.
abstract final class SettleDebtKeys {
  static const Key sheetRoot = Key('settle_debt_sheet');
  static const Key fullChip = Key('settle_debt_full_chip');
  static const Key partialChip = Key('settle_debt_partial_chip');
  static const Key amountField = Key('settle_debt_amount_field');
  static const Key paymentMethodRow = Key('settle_debt_method_row');
  static const Key noteField = Key('settle_debt_note_field');
  static const Key confirmButton = Key('settle_debt_confirm_btn');
  static const Key doneButton = Key('settle_debt_done_btn');
  static const Key successView = Key('settle_debt_success_view');
}

/// Helper utilities for debt settlement input parsing, formatting, and guarded persistence.
class SettleDebtDialogHelper {
  const SettleDebtDialogHelper._();

  static final RegExp _validRupeePattern = RegExp(
    r'^(?:[0-9]+(?:\.[0-9]{0,2})?|\.[0-9]{1,2})$',
  );

  /// Parses an ASCII decimal or integer rupee string into exact integer paisa
  /// without using floating-point arithmetic.
  static Money? parseRupeeInput(String text) {
    final clean = text.trim();
    if (!_validRupeePattern.hasMatch(clean)) return null;

    final parts = clean.split('.');
    final rupeeStr = parts[0];
    final rupees = rupeeStr.isEmpty ? 0 : int.tryParse(rupeeStr, radix: 10);
    if (rupees == null || rupees < 0) return null;

    int paisaFraction = 0;
    if (parts.length == 2 && parts[1].isNotEmpty) {
      final decStr = parts[1];
      final parsedDec = int.tryParse(decStr, radix: 10);
      if (parsedDec == null || parsedDec < 0) return null;
      paisaFraction = decStr.length == 1 ? parsedDec * 10 : parsedDec;
    }

    const maxWholeRupees = Money.maxPaisa ~/ 100;
    const maxRemainderPaisa = Money.maxPaisa % 100;
    if (rupees > maxWholeRupees) return null;
    if (rupees == maxWholeRupees && paisaFraction > maxRemainderPaisa) {
      return null;
    }

    return Money.fromPaisa(rupees * 100 + paisaFraction);
  }

  /// Formats an exact integer paisa amount as a decimal rupee string for input editing.
  static String formatPaisaForInput(int paisa) {
    final r = paisa ~/ 100;
    final p = (paisa % 100).abs();
    if (p == 0) {
      return r.toString();
    }
    return '$r.${p.toString().padLeft(2, '0')}';
  }

  /// Records a group debt settlement and companion ledger transaction.
  ///
  /// Enforces workspace-ID and amount bounds independently of UI state so
  /// unscoped or invalid settlements cannot be persisted.
  static Future<({Settlement settlement, LedgerTransaction transaction})>
      recordGroupSettlement({
    required ITransactionRepository transactionRepository,
    required ISettlementRepository settlementRepository,
    required SimplifiedDebtTransfer transfer,
    required Money amount,
    required String? workspaceId,
    required PaymentMethod paymentMethod,
    String? notes,
  }) async {
    final wsId = workspaceId?.trim();
    if (wsId == null || wsId.isEmpty) {
      throw ArgumentError(
        'A valid non-empty workspaceId is required to record a group settlement.',
      );
    }
    if (amount.isZero || amount.isNegative) {
      throw ArgumentError('Settlement amount must be positive.');
    }
    if (amount.paisa > transfer.amount.paisa) {
      throw ArgumentError(
        'Repayment cannot exceed outstanding balance (${transfer.amount.formatted}).',
      );
    }

    final settlement = Settlement(
      workspaceId: wsId,
      fromPersonId: transfer.fromPersonId,
      toPersonId: transfer.toPersonId,
      amount: amount,
    );
    final trimmedNotes = notes?.trim();
    final transaction = LedgerTransaction(
      workspaceId: wsId,
      type: TransactionType.repaymentReceived,
      description:
          'Group settlement: ${transfer.fromPersonName} paid ${transfer.toPersonName}',
      amount: amount,
      paymentMethod: paymentMethod,
      notes: trimmedNotes == null || trimmedNotes.isEmpty ? null : trimmedNotes,
      parties: [
        TransactionParty(
          personId: transfer.fromPersonId,
          role: PartyRole.payer,
          amount: amount,
        ),
        TransactionParty(
          personId: transfer.toPersonId,
          role: PartyRole.recipient,
          amount: amount,
        ),
      ],
      relatedTransactionId: settlement.id,
    );

    await settlementRepository.save(settlement);
    try {
      await transactionRepository.save(transaction);
    } catch (_) {
      await settlementRepository.delete(settlement.id);
      rethrow;
    }

    return (settlement: settlement, transaction: transaction);
  }
}

Future<void> showSettleDebtDialog(
  BuildContext context, {
  required SimplifiedDebtTransfer transfer,
  required String? workspaceId,
  required VoidCallback onSettled,
  String? currentUserPersonId,
  Money? userCurrentNet,
}) async {
  final wsId = workspaceId?.trim();
  if (wsId == null || wsId.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Please select a valid workspace before recording a group settlement.',
        ),
      ),
    );
    return;
  }

  final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    sheetAnimationStyle: reduce
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: Duration(milliseconds: 360),
            reverseDuration: Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
    builder: (ctx) => _SettleDebtSheet(
      transfer: transfer,
      workspaceId: wsId,
      onSettled: onSettled,
      currentUserPersonId: currentUserPersonId,
      userCurrentNet: userCurrentNet,
    ),
  );
}

class _SettleDebtSheet extends StatefulWidget {
  const _SettleDebtSheet({
    required this.transfer,
    required this.workspaceId,
    required this.onSettled,
    this.currentUserPersonId,
    this.userCurrentNet,
  });

  final SimplifiedDebtTransfer transfer;
  final String workspaceId;
  final VoidCallback onSettled;
  final String? currentUserPersonId;
  final Money? userCurrentNet;

  @override
  State<_SettleDebtSheet> createState() => _SettleDebtSheetState();
}

class _SettleDebtSheetState extends State<_SettleDebtSheet>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _amountCtrl;
  final TextEditingController _noteCtrl = TextEditingController();
  final FocusNode _amountFocus = FocusNode();
  late final SharedFinancialTimeline _remainingTimeline;

  PaymentMethod _paymentMethod = PaymentMethod.bankTransfer;
  bool _isFullAmount = true;
  bool _isSubmitting = false;
  bool _seededTimeline = false;
  String? _inlineError;
  int _shakeTrigger = 0;

  // Populated strictly after authoritative persistence succeeds.
  Money? _recordedAmount;

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(
      text: PkrCurrencyInputFormatter.formatPaisa(widget.transfer.amount.paisa),
    );
    _remainingTimeline = SharedFinancialTimeline(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_seededTimeline) {
      _seededTimeline = true;
      _syncRemainingTimeline();
    }
  }

  @override
  void dispose() {
    _remainingTimeline.dispose();
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  Money? get _enteredAmount {
    if (_isFullAmount) return widget.transfer.amount;
    return PkrCurrencyInputFormatter.parseFormatted(_amountCtrl.text);
  }

  int get _remainingPaisa {
    final amt = _enteredAmount?.paisa ?? 0;
    return (widget.transfer.amount.paisa - amt)
        .clamp(0, widget.transfer.amount.paisa);
  }

  void _syncRemainingTimeline() {
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    _remainingTimeline.updateTargets(
      {'settle:remaining': _remainingPaisa},
      reduceMotion: reduce,
    );
  }

  String _nameFor(String id, String fallback) {
    if (widget.currentUserPersonId != null &&
        id == widget.currentUserPersonId) {
      return 'You';
    }
    return fallback;
  }

  String _paymentLabel(PaymentMethod m) => switch (m) {
        PaymentMethod.bankTransfer => 'Bank transfer / Raast',
        PaymentMethod.cash => 'Cash',
        PaymentMethod.mobileWallet => 'Mobile wallet (JazzCash / EasyPaisa)',
        PaymentMethod.card => 'Card',
        PaymentMethod.cheque => 'Cheque',
        PaymentMethod.other => 'Other',
        PaymentMethod.unknown => 'Other',
      };

  Future<void> _pickPaymentMethod() async {
    const methods = [
      PaymentMethod.bankTransfer,
      PaymentMethod.cash,
      PaymentMethod.mobileWallet,
      PaymentMethod.other,
    ];
    final chosen = await showModalBottomSheet<PaymentMethod>(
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
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF3E444D),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Payment method',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: ExpenseSheetPalette.primaryText,
                ),
              ),
              const SizedBox(height: 10),
              for (final m in methods)
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(
                    switch (m) {
                      PaymentMethod.bankTransfer => Icons.account_balance_outlined,
                      PaymentMethod.cash => Icons.payments_outlined,
                      PaymentMethod.mobileWallet => Icons.phone_android_rounded,
                      _ => Icons.more_horiz_rounded,
                    },
                    color: m == _paymentMethod
                        ? ExpenseSheetPalette.primaryAction
                        : ExpenseSheetPalette.secondaryText,
                  ),
                  title: Text(
                    _paymentLabel(m),
                    style: const TextStyle(
                      fontSize: 14.5,
                      color: ExpenseSheetPalette.primaryText,
                    ),
                  ),
                  trailing: m == _paymentMethod
                      ? const Icon(
                          Icons.check_rounded,
                          color: ExpenseSheetPalette.primaryAction,
                        )
                      : null,
                  onTap: () => Navigator.of(ctx).pop(m),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _paymentMethod = chosen);
    }
  }

  String? get _validationError {
    if (widget.workspaceId.trim().isEmpty) {
      return 'Select a valid workspace before settling.';
    }
    if (widget.transfer.fromPersonId.trim().isEmpty ||
        widget.transfer.toPersonId.trim().isEmpty ||
        widget.transfer.fromPersonId == widget.transfer.toPersonId) {
      return 'Settlement payment direction is invalid.';
    }
    if (widget.transfer.amount.paisa <= 0) {
      return 'This balance is already settled.';
    }
    final amount = _enteredAmount;
    if (amount == null || amount.isZero || amount.isNegative) {
      return 'Enter a valid positive repayment amount.';
    }
    if (amount.paisa > widget.transfer.amount.paisa) {
      return 'Repayment cannot exceed ${widget.transfer.amount.formatted}.';
    }
    return null;
  }

  Future<void> _recordSettlement() async {
    if (_isSubmitting) return;
    final err = _validationError;
    if (err != null) {
      setState(() {
        _inlineError = err;
        _shakeTrigger++;
      });
      return;
    }
    final amount = _enteredAmount!;

    final txRepo = context.read<ITransactionRepository>();
    final setRepo = context.read<ISettlementRepository>();

    setState(() {
      _isSubmitting = true;
      _inlineError = null;
    });

    try {
      await SettleDebtDialogHelper.recordGroupSettlement(
        transactionRepository: txRepo,
        settlementRepository: setRepo,
        transfer: widget.transfer,
        amount: amount,
        workspaceId: widget.workspaceId,
        paymentMethod: _paymentMethod,
        notes: _noteCtrl.text,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _inlineError = 'Could not record settlement: $e';
        _shakeTrigger++;
      });
      return;
    }

    // Notify dashboard to update underlying state cleanly.
    widget.onSettled();
    HapticFeedback.mediumImpact();

    if (mounted) {
      setState(() {
        _isSubmitting = false;
        _recordedAmount = amount;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.88;
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        key: SettleDebtKeys.sheetRoot,
        constraints: BoxConstraints(maxHeight: maxH, maxWidth: 520),
        decoration: BoxDecoration(
          color: ExpenseSheetPalette.sheetBackground,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border.all(color: ExpenseSheetPalette.subtleBorder),
        ),
        child: SafeArea(
          top: false,
          child: reduce
              ? (_recordedAmount != null ? _buildSuccessView() : _buildFormView())
              : AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: AppCurves.liquid,
                  switchOutCurve: AppCurves.exit,
                  child: _recordedAmount != null
                      ? KeyedSubtree(
                          key: const ValueKey('settle_success'),
                          child: _buildSuccessView(),
                        )
                      : KeyedSubtree(
                          key: const ValueKey('settle_form'),
                          child: _buildFormView(),
                        ),
                ),
        ),
      ),
    );
  }

  Widget _buildFormView() {
    final fromName = _nameFor(
      widget.transfer.fromPersonId,
      widget.transfer.fromPersonName,
    );
    final toName = _nameFor(
      widget.transfer.toPersonId,
      widget.transfer.toPersonName,
    );
    final remainingMoney = Money.fromPaisa(_remainingPaisa);
    final liveError = _validationError;
    final visibleError = _inlineError ?? (!_isFullAmount ? liveError : null);
    final canConfirm = liveError == null && !_isSubmitting;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 8, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF3E444D),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Record settlement',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                        color: ExpenseSheetPalette.primaryText,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: ExpenseSheetPalette.secondaryText,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Transfer summary panel (Reference C)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  decoration: BoxDecoration(
                    color: ExpenseSheetPalette.secondarySurface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: ExpenseSheetPalette.selectedBorder.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Row(
                    children: [
                      _avatarCircle(fromName),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          fromName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: ExpenseSheetPalette.primaryText,
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 16,
                          color: ExpenseSheetPalette.secondaryText,
                        ),
                      ),
                      _avatarCircle(toName),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          toName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: ExpenseSheetPalette.primaryText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Outstanding',
                            style: TextStyle(
                              fontSize: 11,
                              color: ExpenseSheetPalette.secondaryText,
                            ),
                          ),
                          Text(
                            widget.transfer.amount.formatted,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: ExpenseSheetPalette.coralDebt,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Full | Partial liquid segmented control
                LiquidSegmentedControl<bool>(
                  height: 46,
                  selectedValue: _isFullAmount,
                  activeFill: ExpenseSheetPalette.primaryAction,
                  activeBorder: ExpenseSheetPalette.primaryAction,
                  activeTextColor: ExpenseSheetPalette.primaryActionInk,
                  onChanged: (full) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _isFullAmount = full;
                      if (full) {
                        _amountCtrl.text = PkrCurrencyInputFormatter.formatPaisa(
                          widget.transfer.amount.paisa,
                        );
                      }
                      _inlineError = null;
                      _syncRemainingTimeline();
                    });
                  },
                  segments: const [
                    LiquidSegment(
                      key: SettleDebtKeys.fullChip,
                      value: true,
                      label: 'Full',
                    ),
                    LiquidSegment(
                      key: SettleDebtKeys.partialChip,
                      value: false,
                      label: 'Partial',
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                const Text(
                  'Repayment amount',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ExpenseSheetPalette.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 6),
                ValidationShake(
                  triggerCount: _inlineError != null ? _shakeTrigger : 0,
                  child: Container(
                    height: 54,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: ExpenseSheetPalette.secondarySurface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _isFullAmount
                            ? ExpenseSheetPalette.standardBorder
                            : ExpenseSheetPalette.selectedBorder,
                        width: 1.1,
                      ),
                    ),
                    alignment: Alignment.centerLeft,
                    child: _isFullAmount
                        ? Text(
                            widget.transfer.amount.formatted,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: ExpenseSheetPalette.primaryText,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          )
                        : TextField(
                            key: SettleDebtKeys.amountField,
                            controller: _amountCtrl,
                            focusNode: _amountFocus,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: const [PkrCurrencyInputFormatter()],
                            cursorColor: ExpenseSheetPalette.primaryAction,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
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
                              prefixText: 'Rs ',
                              prefixStyle: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                color: ExpenseSheetPalette.primaryText,
                              ),
                              hintText: '0',
                              hintStyle: TextStyle(
                                color: ExpenseSheetPalette.mutedText,
                              ),
                            ),
                            onChanged: (_) {
                              setState(() {
                                _inlineError = null;
                                _syncRemainingTimeline();
                              });
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 10),

                // Synchronized remaining balance row
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Remaining balance',
                        style: TextStyle(
                          fontSize: 13,
                          color: ExpenseSheetPalette.secondaryText,
                        ),
                      ),
                    ),
                    if (!_isFullAmount &&
                        _enteredAmount != null &&
                        _enteredAmount!.paisa > widget.transfer.amount.paisa)
                      Text(
                        'Exceeds by ${Money.fromPaisa(_enteredAmount!.paisa - widget.transfer.amount.paisa).formatted}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: ExpenseSheetPalette.coralDebt,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      )
                    else
                      SynchronizedMoneyText(
                        timeline: _remainingTimeline,
                        balanceKey: 'settle:remaining',
                        target: remainingMoney,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: liveError != null
                              ? ExpenseSheetPalette.secondaryText
                              : remainingMoney.isZero
                                  ? ExpenseSheetPalette.mintSuccess
                                  : ExpenseSheetPalette.primaryText,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),

                // Payment method selector row
                InkWell(
                  key: SettleDebtKeys.paymentMethodRow,
                  onTap: _pickPaymentMethod,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: ExpenseSheetPalette.secondarySurface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: ExpenseSheetPalette.standardBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.account_balance_outlined,
                          size: 20,
                          color: ExpenseSheetPalette.secondaryText,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Payment method',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ExpenseSheetPalette.secondaryText,
                                ),
                              ),
                              Text(
                                _paymentLabel(_paymentMethod),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: ExpenseSheetPalette.primaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: ExpenseSheetPalette.secondaryText,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Optional note field (clean empty default — zero hardcoded Raast string!)
                Container(
                  decoration: BoxDecoration(
                    color: ExpenseSheetPalette.secondarySurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ExpenseSheetPalette.standardBorder,
                    ),
                  ),
                  child: TextField(
                    key: SettleDebtKeys.noteField,
                    controller: _noteCtrl,
                    style: const TextStyle(
                      fontSize: 14,
                      color: ExpenseSheetPalette.primaryText,
                    ),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(
                        Icons.sticky_note_2_outlined,
                        size: 19,
                        color: ExpenseSheetPalette.secondaryText,
                      ),
                      hintText: 'Add a note (optional)',
                      hintStyle: TextStyle(
                        color: ExpenseSheetPalette.mutedText,
                        fontSize: 13.5,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                    ),
                  ),
                ),

                AnimatedSize(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  child: visibleError != null
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Semantics(
                            liveRegion: true,
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  size: 16,
                                  color: ExpenseSheetPalette.coralDebt,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    visibleError,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: ExpenseSheetPalette.coralDebt,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
        Container(
          decoration: const BoxDecoration(
            color: ExpenseSheetPalette.sheetBackground,
            border: Border(
              top: BorderSide(color: ExpenseSheetPalette.subtleBorder, width: 1),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
          child: Semantics(
            enabled: canConfirm,
            button: true,
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                key: SettleDebtKeys.confirmButton,
                onPressed: canConfirm ? _recordSettlement : null,
                style: FilledButton.styleFrom(
                  backgroundColor: ExpenseSheetPalette.primaryAction,
                  foregroundColor: ExpenseSheetPalette.primaryActionInk,
                  disabledBackgroundColor:
                      ExpenseSheetPalette.disabledActionFill,
                  disabledForegroundColor:
                      ExpenseSheetPalette.disabledActionText,
                  side: !canConfirm && !_isSubmitting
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
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: ExpenseSheetPalette.disabledActionText,
                        ),
                      )
                    : const Text('Confirm settlement'),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSuccessView() {
    final recorded = _recordedAmount!;
    final fromName = _nameFor(
      widget.transfer.fromPersonId,
      widget.transfer.fromPersonName,
    );
    final toName = _nameFor(
      widget.transfer.toPersonId,
      widget.transfer.toPersonName,
    );
    final remaining = Money.fromPaisa(
      (widget.transfer.amount.paisa - recorded.paisa)
          .clamp(0, widget.transfer.amount.paisa),
    );
    final isFromSelf = widget.currentUserPersonId != null &&
        widget.transfer.fromPersonId == widget.currentUserPersonId;
    final isToSelf = widget.currentUserPersonId != null &&
        widget.transfer.toPersonId == widget.currentUserPersonId;

    final String subtitle = '$fromName paid ${toName == 'You' ? 'you' : toName}';
    final String remainingLabel = isToSelf
        ? '$fromName still owes you'
        : isFromSelf
            ? 'You still owe $toName'
            : 'Remaining balance';

    Money? updatedTotal;
    String? totalLabel;
    if (widget.userCurrentNet != null && (isToSelf || isFromSelf)) {
      final before = widget.userCurrentNet!.paisa;
      final after = isToSelf ? before - recorded.paisa : before + recorded.paisa;
      updatedTotal = Money.fromPaisa(after.abs());
      totalLabel = after >= 0 ? 'Total to receive' : 'Total to pay';
    }

    return Padding(
      key: SettleDebtKeys.successView,
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFF3E444D),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const AnimatedSuccessRingCheck(size: 76),
          const SizedBox(height: 12),
          const Text(
            'Settlement recorded',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: ExpenseSheetPalette.primaryText,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            recorded.formatted,
            style: const TextStyle(
              fontSize: 38,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.0,
              color: ExpenseSheetPalette.primaryText,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 14.5,
              color: ExpenseSheetPalette.secondaryText,
            ),
          ),
          const SizedBox(height: 22),
          const Divider(height: 1, color: ExpenseSheetPalette.subtleBorder),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  remainingLabel,
                  style: const TextStyle(
                    fontSize: 14,
                    color: ExpenseSheetPalette.secondaryText,
                  ),
                ),
              ),
              Text(
                remaining.isZero ? 'Settled' : remaining.formatted,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: remaining.isZero
                      ? ExpenseSheetPalette.mintSuccess
                      : ExpenseSheetPalette.primaryText,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (updatedTotal != null && totalLabel != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    totalLabel,
                    style: const TextStyle(
                      fontSize: 14,
                      color: ExpenseSheetPalette.secondaryText,
                    ),
                  ),
                ),
                Text(
                  updatedTotal.formatted,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: ExpenseSheetPalette.primaryText,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 54,
            child: FilledButton(
              key: SettleDebtKeys.doneButton,
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(
                backgroundColor: ExpenseSheetPalette.primaryAction,
                foregroundColor: ExpenseSheetPalette.primaryActionInk,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                textStyle: const TextStyle(
                  fontFamily: AppTheme.fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('Done'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatarCircle(String name) => Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: ExpenseSheetPalette.selectedPill,
          border: Border.all(
            color: ExpenseSheetPalette.selectedBorder,
          ),
        ),
        child: Text(
          expenseInitials(name),
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: ExpenseSheetPalette.primaryText,
          ),
        ),
      );
}
