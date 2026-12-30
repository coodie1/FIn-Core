import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'shared_expense_calc_engine.dart';

/// Stable keys for explicit targeting in settlement dialog tests.
abstract final class SettleDebtKeys {
  static const Key fullChip = Key('settle_debt_full_chip');
  static const Key partialChip = Key('settle_debt_partial_chip');
  static const Key amountField = Key('settle_debt_amount_field');
  static const Key confirmButton = Key('settle_debt_confirm_btn');
}

/// Helper utilities for debt settlement input parsing, formatting, and guarded persistence.
class SettleDebtDialogHelper {
  const SettleDebtDialogHelper._();

  static final RegExp _validRupeePattern = RegExp(
    r'^(?:[0-9]+(?:\.[0-9]{0,2})?|\.[0-9]{1,2})$',
  );

  /// Parses an ASCII decimal or integer rupee string into exact integer paisa
  /// without using floating-point arithmetic.
  ///
  /// Intentionally supported formats (after trimming outer whitespace):
  /// - Integer rupees: `"100"`, `"01"`, `"0"`
  /// - Decimal rupees with 1 or 2 fractional digits: `"33.33"`, `"0.33"`, `"100.5"`, `"100.50"`, `"01.50"`
  /// - Leading-dot decimals with 1 or 2 digits: `".50"`, `".5"`
  /// - Trailing-dot whole rupees with at least one rupee digit: `"1."`
  ///
  /// Returns `null` if [text] is empty, lone `"."`, prefixed with `+`/`-`,
  /// hexadecimal (`0x...`), contains internal whitespace or non-ASCII digits,
  /// has more than 2 decimal digits, is malformed, or exceeds [Money.maxPaisa].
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

    // Overflow-safe bounds check prior to integer multiplication.
    const maxWholeRupees = Money.maxPaisa ~/ 100;
    const maxRemainderPaisa = Money.maxPaisa % 100;
    if (rupees > maxWholeRupees) return null;
    if (rupees == maxWholeRupees && paisaFraction > maxRemainderPaisa) {
      return null;
    }

    return Money.fromPaisa(rupees * 100 + paisaFraction);
  }

  /// Formats an exact integer paisa amount as a decimal rupee string for input editing.
  /// e.g. 3333 -> "33.33", 3300 -> "33", 33 -> "0.33", 5 -> "0.05".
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

  await showAppDialog(
    context: context,
    builder: (ctx) => _SettleDebtDialogWidget(
      transfer: transfer,
      workspaceId: wsId,
      onSettled: onSettled,
    ),
  );
}

class _SettleDebtDialogWidget extends StatefulWidget {
  const _SettleDebtDialogWidget({
    required this.transfer,
    required this.workspaceId,
    required this.onSettled,
  });

  final SimplifiedDebtTransfer transfer;
  final String? workspaceId;
  final VoidCallback onSettled;

  @override
  State<_SettleDebtDialogWidget> createState() => _SettleDebtDialogWidgetState();
}

class _SettleDebtDialogWidgetState extends State<_SettleDebtDialogWidget> {
  late final TextEditingController _amountController;
  final _referenceController = TextEditingController(text: 'Paid via Raast');
  PaymentMethod _paymentMethod = PaymentMethod.bankTransfer;
  bool _isFullAmount = true;

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(
      text: SettleDebtDialogHelper.formatPaisaForInput(
          widget.transfer.amount.paisa),
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    _referenceController.dispose();
    super.dispose();
  }

  Money? get _enteredAmount {
    if (_isFullAmount) {
      return widget.transfer.amount;
    }
    return SettleDebtDialogHelper.parseRupeeInput(_amountController.text);
  }

  bool _isSubmitting = false;

  Future<void> _recordSettlement() async {
    if (_isSubmitting) return;
    final wsId = widget.workspaceId?.trim();
    if (wsId == null || wsId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'A valid workspace is required to record a group settlement.',
          ),
        ),
      );
      return;
    }

    final amount = _enteredAmount;
    if (amount == null || amount.isZero || amount.isNegative) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter a valid positive repayment amount (e.g. 33.33).',
          ),
        ),
      );
      return;
    }

    if (amount.paisa > widget.transfer.amount.paisa) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Repayment cannot exceed outstanding balance (${widget.transfer.amount.formatted}).',
          ),
        ),
      );
      return;
    }

    final txRepo = context.read<ITransactionRepository>();
    final setRepo = context.read<ISettlementRepository>();
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _isSubmitting = true);
    try {
      await SettleDebtDialogHelper.recordGroupSettlement(
        transactionRepository: txRepo,
        settlementRepository: setRepo,
        transfer: widget.transfer,
        amount: amount,
        workspaceId: wsId,
        paymentMethod: _paymentMethod,
        notes: _referenceController.text,
      );

      widget.onSettled();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      messenger.showSnackBar(
        SnackBar(content: Text('Could not record settlement: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 480,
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
          mainAxisSize: MainAxisSize.min,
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
                      color: AppTheme.glassEmerald,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.brightEmerald.withValues(alpha: 0.3),
                      ),
                    ),
                    child: const Icon(
                      Icons.handshake_rounded,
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
                          'Record Debt Settlement',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'Settle group debt with full or partial repayment',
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

            // Main Details
            Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Transfer participants card
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceCard,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Payer
                        Expanded(
                          child: Column(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: AppTheme.amber.withValues(alpha: 0.2),
                                child: Text(
                                  widget.transfer.fromPersonName.trim().isEmpty
                                      ? '?'
                                      : widget.transfer.fromPersonName.trim()[0].toUpperCase(),
                                  style: const TextStyle(
                                    color: AppTheme.amber,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                widget.transfer.fromPersonName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              const Text(
                                'PAYS',
                                style: TextStyle(
                                  color: AppTheme.amber,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Column(
                            children: [
                              const Icon(
                                Icons.arrow_forward_rounded,
                                color: AppTheme.brightEmerald,
                                size: 22,
                              ),
                              const SizedBox(height: 4),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  widget.transfer.amount.formatted,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.brightEmerald,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Creditor
                        Expanded(
                          child: Column(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: AppTheme.glassEmerald,
                                child: Text(
                                  widget.transfer.toPersonName.trim().isEmpty
                                      ? '?'
                                      : widget.transfer.toPersonName.trim()[0].toUpperCase(),
                                  style: const TextStyle(
                                    color: AppTheme.brightEmerald,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                widget.transfer.toPersonName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              const Text(
                                'RECEIVES',
                                style: TextStyle(
                                  color: AppTheme.brightEmerald,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Amount choice: Full or Partial
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: Text('Full (${widget.transfer.amount.formatted})'),
                          selected: _isFullAmount,
                          selectedColor: AppTheme.emerald,
                          backgroundColor: AppTheme.surfaceCard,
                          labelStyle: TextStyle(
                            color: _isFullAmount ? Colors.white : AppTheme.mutedLight,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                          onSelected: (val) {
                            if (val) {
                              setState(() {
                                _isFullAmount = true;
                                _amountController.text =
                                    SettleDebtDialogHelper.formatPaisaForInput(
                                        widget.transfer.amount.paisa);
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ChoiceChip(
                          key: SettleDebtKeys.partialChip,
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Partial Repayment', maxLines: 1),
                          ),
                          selected: !_isFullAmount,
                          selectedColor: AppTheme.emerald,
                          backgroundColor: AppTheme.surfaceCard,
                          labelStyle: TextStyle(
                            color: !_isFullAmount ? Colors.white : AppTheme.mutedLight,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                          onSelected: (val) {
                            if (val) {
                              setState(() => _isFullAmount = false);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  if (!_isFullAmount) ...[
                    TextField(
                      key: SettleDebtKeys.amountField,
                      controller: _amountController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Repayment Amount',
                        labelStyle: const TextStyle(color: AppTheme.brightEmerald),
                        prefixText: 'Rs ',
                        prefixStyle: const TextStyle(
                          color: AppTheme.brightEmerald,
                          fontWeight: FontWeight.w800,
                        ),
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Payment Method
                  const Text(
                    'PAYMENT METHOD',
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
                      child: DropdownButton<PaymentMethod>(
                        value: _paymentMethod,
                        isExpanded: true,
                        dropdownColor: AppTheme.elevatedSurface,
                        items: const [
                          DropdownMenuItem(
                            value: PaymentMethod.bankTransfer,
                            child: Text('Bank Transfer / Raast',
                                style: TextStyle(color: Colors.white, fontSize: 13)),
                          ),
                          DropdownMenuItem(
                            value: PaymentMethod.cash,
                            child: Text('Cash',
                                style: TextStyle(color: Colors.white, fontSize: 13)),
                          ),
                          DropdownMenuItem(
                            value: PaymentMethod.mobileWallet,
                            child: Text('Mobile Wallet (JazzCash / EasyPaisa)',
                                style: TextStyle(color: Colors.white, fontSize: 13)),
                          ),
                          DropdownMenuItem(
                            value: PaymentMethod.other,
                            child: Text('Other',
                                style: TextStyle(color: Colors.white, fontSize: 13)),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _paymentMethod = v);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Reference note
                  TextField(
                    controller: _referenceController,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Reference Note (optional)',
                      labelStyle: const TextStyle(color: AppTheme.mutedLight),
                      filled: true,
                      fillColor: AppTheme.surfaceCard,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      key: SettleDebtKeys.confirmButton,
                      onPressed: _isSubmitting ? null : _recordSettlement,
                      icon: const Icon(Icons.check_circle_rounded, size: 16),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _isSubmitting ? 'Saving…' : 'Confirm Settlement',
                          maxLines: 1,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.emerald,
                        foregroundColor: const Color(0xFF06101B),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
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
