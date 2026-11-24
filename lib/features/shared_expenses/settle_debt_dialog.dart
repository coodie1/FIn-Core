import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'shared_expense_calc_engine.dart';

Future<void> showSettleDebtDialog(
  BuildContext context, {
  required SimplifiedDebtTransfer transfer,
  required String? workspaceId,
  required VoidCallback onSettled,
}) async {
  await showAppDialog(
    context: context,
    builder: (ctx) => _SettleDebtDialogWidget(
      transfer: transfer,
      workspaceId: workspaceId,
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
      text: (widget.transfer.amount.paisa / 100).round().toString(),
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    _referenceController.dispose();
    super.dispose();
  }

  Money get _enteredAmount {
    final raw = int.tryParse(_amountController.text.trim()) ?? 0;
    return Money.fromRupees(raw);
  }

  Future<void> _recordSettlement() async {
    final amount = _enteredAmount;
    if (amount.isZero || amount.isNegative) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid positive repayment amount.')),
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

    // 1. Record Settlement
    final settlement = Settlement(
      fromPersonId: widget.transfer.fromPersonId,
      toPersonId: widget.transfer.toPersonId,
      amount: amount,
    );
    await setRepo.save(settlement);

    // 2. Record Ledger Transaction
    await txRepo.save(
      LedgerTransaction(
        workspaceId: widget.workspaceId,
        type: TransactionType.repaymentReceived,
        description:
            'Group settlement: ${widget.transfer.fromPersonName} paid ${widget.transfer.toPersonName}',
        amount: amount,
        paymentMethod: _paymentMethod,
        notes: _referenceController.text.trim().isEmpty
            ? null
            : _referenceController.text.trim(),
        parties: [
          TransactionParty(
            personId: widget.transfer.fromPersonId,
            role: PartyRole.payer,
            amount: amount,
          ),
          TransactionParty(
            personId: widget.transfer.toPersonId,
            role: PartyRole.recipient,
            amount: amount,
          ),
        ],
        relatedTransactionId: settlement.id,
      ),
    );

    widget.onSettled();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 480,
        decoration: BoxDecoration(
          color: const Color(0xFF0C241F),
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
                        Column(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: AppTheme.amber.withValues(alpha: 0.2),
                              child: Text(
                                widget.transfer.fromPersonName[0],
                                style: const TextStyle(
                                  color: AppTheme.amber,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              widget.transfer.fromPersonName,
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
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            children: [
                              const Icon(
                                Icons.arrow_forward_rounded,
                                color: AppTheme.brightEmerald,
                                size: 22,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.transfer.amount.formatted,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.brightEmerald,
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Creditor
                        Column(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: AppTheme.glassEmerald,
                              child: Text(
                                widget.transfer.toPersonName[0],
                                style: const TextStyle(
                                  color: AppTheme.brightEmerald,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              widget.transfer.toPersonName,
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
                                    (widget.transfer.amount.paisa / 100)
                                        .round()
                                        .toString();
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('Partial Repayment'),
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
                      controller: _amountController,
                      keyboardType: TextInputType.number,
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
                        dropdownColor: const Color(0xFF0C241F),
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
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                  ),
                  const Spacer(),
                  AppScaleTap(
                    onTap: _recordSettlement,
                    child: FilledButton.icon(
                      onPressed: _recordSettlement,
                      icon: const Icon(Icons.check_circle_rounded, size: 16),
                      label: const Text('Confirm Settlement'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.emerald,
                        foregroundColor: Colors.white,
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
