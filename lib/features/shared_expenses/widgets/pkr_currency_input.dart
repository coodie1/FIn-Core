import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../core/domain/money.dart';
import '../settle_debt_dialog.dart';
import 'expense_sheet_palette.dart';

/// Robust PKR currency [TextInputFormatter] using exact integer-paisa rules:
///
/// - Adds live en-US thousands separators (`6000` -> `6,000`).
/// - Preserves trailing decimal edits (`125.` -> `125.`, `125.5` -> `125.5`).
/// - Keeps up to 2 decimal places (exact paisa precision).
/// - Rejects negative signs, letters, double dots, and overflow > [Money.maxPaisa].
/// - Maintains stable cursor position across comma insertions & backspaces.
class PkrCurrencyInputFormatter extends TextInputFormatter {
  const PkrCurrencyInputFormatter();

  static final NumberFormat _wholeFmt = NumberFormat('#,##0', 'en_US');

  /// Formats a raw integer paisa value for editable field initialization
  /// (e.g. `600000` -> `'6,000'`, `1250050` -> `'12,500.50'`).
  static String formatPaisa(int paisa) {
    if (paisa == 0) return '';
    final abs = paisa.abs();
    final whole = abs ~/ 100;
    final cents = abs % 100;
    final wholeStr = _wholeFmt.format(whole);
    if (cents == 0) return wholeStr;
    return '$wholeStr.${cents.toString().padLeft(2, '0')}';
  }

  /// Parses formatted PKR text (with optional commas) into exact integer paisa.
  /// Returns `null` for empty, invalid, negative, or overflowing values.
  static Money? parseFormatted(String text) {
    final stripped = text.replaceAll(',', '').trim();
    if (stripped.isEmpty) return null;
    return SettleDebtDialogHelper.parseRupeeInput(stripped);
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final rawText = newValue.text;
    if (rawText.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    // Track how many significant characters (digits or '.') stood before the cursor.
    final rawCursor = newValue.selection.extentOffset.clamp(0, rawText.length);
    var sigBeforeCursor = 0;
    for (var i = 0; i < rawCursor; i++) {
      final ch = rawText[i];
      if (_isDigitOrDot(ch)) sigBeforeCursor++;
    }

    // Strip commas and invalid characters; allow only digits and first decimal dot.
    final cleanedBuf = StringBuffer();
    var seenDot = false;
    var fracLen = 0;
    for (var i = 0; i < rawText.length; i++) {
      final ch = rawText[i];
      if (ch == ',') continue;
      if (ch == '.') {
        if (seenDot) {
          if (i < rawCursor) sigBeforeCursor--;
          continue;
        }
        seenDot = true;
        cleanedBuf.write('.');
      } else if (_isAsciiDigit(ch)) {
        if (seenDot) {
          if (fracLen >= 2) {
            if (i < rawCursor) sigBeforeCursor--;
            continue;
          }
          fracLen++;
        }
        cleanedBuf.write(ch);
      } else {
        // Reject negative signs / non-numeric paste cleanly.
        return oldValue;
      }
    }

    var cleaned = cleanedBuf.toString();
    if (cleaned.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    // Normalize leading dot ".5" -> "0.5".
    if (cleaned.startsWith('.')) {
      cleaned = '0$cleaned';
      sigBeforeCursor += 1;
    }

    final parts = cleaned.split('.');
    var wholeStr = parts[0];
    final hasDot = parts.length > 1;
    final fracStr = hasDot ? parts[1] : '';

    // Strip redundant leading zeros (keep single "0").
    if (wholeStr.length > 1) {
      final trimmedZeros = wholeStr.replaceFirst(RegExp(r'^0+'), '');
      final removed = wholeStr.length - (trimmedZeros.isEmpty ? 1 : trimmedZeros.length);
      wholeStr = trimmedZeros.isEmpty ? '0' : trimmedZeros;
      sigBeforeCursor = (sigBeforeCursor - removed).clamp(0, wholeStr.length + (hasDot ? 1 + fracStr.length : 0));
    }

    // Overflow guard against Money.maxPaisa before formatting.
    const maxWhole = Money.maxPaisa ~/ 100;
    final parsedWhole = int.tryParse(wholeStr);
    if (parsedWhole == null || parsedWhole > maxWhole) {
      return oldValue;
    }
    if (parsedWhole == maxWhole && fracStr.isNotEmpty) {
      final paddedFrac = int.tryParse(fracStr.padRight(2, '0')) ?? 0;
      if (paddedFrac > Money.maxPaisa % 100) {
        return oldValue;
      }
    }

    final formattedWhole = _wholeFmt.format(parsedWhole);
    final formatted = hasDot ? '$formattedWhole.$fracStr' : formattedWhole;

    // Map significant-character cursor back into the comma-formatted string.
    var newCursor = 0;
    var seen = 0;
    if (sigBeforeCursor == 0) {
      newCursor = 0;
    } else {
      for (var i = 0; i < formatted.length; i++) {
        newCursor = i + 1;
        if (_isDigitOrDot(formatted[i])) {
          seen++;
          if (seen >= sigBeforeCursor) break;
        }
      }
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(
        offset: newCursor.clamp(0, formatted.length),
      ),
    );
  }

  static bool _isAsciiDigit(String ch) =>
      ch.length == 1 && ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39;

  static bool _isDigitOrDot(String ch) => ch == '.' || _isAsciiDigit(ch);
}

/// Prominent midnight-blue gradient amount panel matching Reference A & B.
class ExpenseAmountPanel extends StatefulWidget {
  const ExpenseAmountPanel({
    super.key,
    required this.controller,
    required this.fieldKey,
    this.focusNode,
    this.subtitle,
    this.onChanged,
    this.hasError = false,
  });

  final TextEditingController controller;
  final Key fieldKey;
  final FocusNode? focusNode;
  final String? subtitle;
  final ValueChanged<String>? onChanged;
  final bool hasError;

  @override
  State<ExpenseAmountPanel> createState() => _ExpenseAmountPanelState();
}

class _ExpenseAmountPanelState extends State<ExpenseAmountPanel> {
  late FocusNode _focusNode;
  bool _ownsFocus = false;
  bool _focused = false;
  bool _wasValid = false;

  @override
  void initState() {
    super.initState();
    if (widget.focusNode != null) {
      _focusNode = widget.focusNode!;
    } else {
      _focusNode = FocusNode();
      _ownsFocus = true;
    }
    _focused = _focusNode.hasFocus;
    _focusNode.addListener(_onFocusChange);
    _wasValid = (PkrCurrencyInputFormatter.parseFormatted(widget.controller.text)?.paisa ?? 0) > 0;
  }

  void _onFocusChange() {
    if (mounted && _focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    if (_ownsFocus) _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    final isValid =
        (PkrCurrencyInputFormatter.parseFormatted(widget.controller.text)?.paisa ?? 0) > 0;
    final justValid = isValid && !_wasValid;
    _wasValid = isValid;

    final borderColor = widget.hasError
        ? ExpenseSheetPalette.errorRed.withValues(alpha: 0.72)
        : _focused
            ? ExpenseSheetPalette.primaryAction.withValues(alpha: 0.65)
            : ExpenseSheetPalette.selectedBorder.withValues(alpha: 0.72);

    return GestureDetector(
      onTap: () => _focusNode.requestFocus(),
      child: AnimatedContainer(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          gradient: ExpenseSheetPalette.amountPanelGradient,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: borderColor,
            width: _focused || widget.hasError ? 1.3 : 1.0,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: justValid && !reduce ? 1.02 : 1.0,
              duration: reduce ? Duration.zero : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    const Text(
                      'Rs ',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                        color: ExpenseSheetPalette.primaryText,
                        letterSpacing: -0.6,
                      ),
                    ),
                    IntrinsicWidth(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 32),
                        child: TextField(
                          key: widget.fieldKey,
                          controller: widget.controller,
                          focusNode: _focusNode,
                          textAlign: TextAlign.left,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: const [PkrCurrencyInputFormatter()],
                          cursorColor: ExpenseSheetPalette.primaryAction,
                          style: const TextStyle(
                            fontSize: 31,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.9,
                            color: ExpenseSheetPalette.primaryText,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            contentPadding: EdgeInsets.symmetric(vertical: 1),
                            hintText: '0',
                            hintStyle: TextStyle(
                              fontSize: 31,
                              fontWeight: FontWeight.w700,
                              color: Color(0x66F4F7FB),
                            ),
                          ),
                          onChanged: (v) {
                            widget.onChanged?.call(v);
                            setState(() {});
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.subtitle != null && widget.subtitle!.trim().isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                widget.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: ExpenseSheetPalette.secondaryText,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Read-only gradient summary amount header for Who Paid / Split Expense subviews.
class ReadOnlyAmountHeader extends StatelessWidget {
  const ReadOnlyAmountHeader({
    super.key,
    required this.amount,
    this.subtitle,
  });

  final Money amount;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        gradient: ExpenseSheetPalette.amountPanelGradient,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ExpenseSheetPalette.selectedBorder.withValues(alpha: 0.72),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount.formatted,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.8,
                color: ExpenseSheetPalette.primaryText,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                color: ExpenseSheetPalette.secondaryText,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
