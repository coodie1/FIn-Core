import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'statement_models.dart';

class WhatsAppStatementService {
  static final _dateFormat = DateFormat('dd MMM');

  /// Generates clean, polite, and formatted WhatsApp statement text
  static String generatePersonWhatsAppText(StatementReportData data) {
    final buffer = StringBuffer();
    final personName = data.targetPerson?.name ?? 'Friend';

    buffer.writeln('Assalam-o-Alaikum *$personName*,');
    buffer.writeln();
    buffer.writeln('Here is your account statement from *Udhar Book*:');
    buffer.writeln('📅 *Period:* ${DateFormat('dd MMM yyyy').format(data.startDate)} – ${DateFormat('dd MMM yyyy').format(data.endDate)}');
    buffer.writeln('──────────────────────');

    if (data.items.isEmpty) {
      buffer.writeln('• No transactions recorded in this period.');
    } else {
      buffer.writeln('📋 *Transactions:*');
      for (final item in data.items.take(8)) {
        final symbol = item.isDebit ? '🔺' : '🔻';
        final tag = item.isDebit ? 'Gave' : 'Repaid';
        buffer.writeln('$symbol ${_dateFormat.format(item.date)}: ${item.description} — *${item.amount.formatted}* ($tag)');
      }
      if (data.items.length > 8) {
        buffer.writeln('• _...and ${data.items.length - 8} more transactions_');
      }
    }

    buffer.writeln('──────────────────────');
    if (data.isReceivable) {
      buffer.writeln('💰 *Net Outstanding: ${data.closingBalance.formatted}* (Owed to me)');
    } else if (data.isPayable) {
      buffer.writeln('💰 *Net Balance: ${data.closingBalance.formatted}* (I owe you)');
    } else {
      buffer.writeln('✓ *All settled up! Net Balance: Rs 0*');
    }

    // Payment details
    if (data.paymentDetails != null && data.paymentDetails!.hasDetails) {
      buffer.writeln();
      buffer.writeln('📲 *Payment Details:*');
      final p = data.paymentDetails!;
      if (p.raastId != null && p.raastId!.isNotEmpty) {
        buffer.writeln('• Raast ID: *${p.raastId}*');
      }
      if (p.bankName != null && p.accountNumber != null) {
        buffer.writeln('• Bank: ${p.bankName} (A/C: ${p.accountNumber})');
      }
      if (p.accountTitle != null && p.accountTitle!.isNotEmpty) {
        buffer.writeln('• Title: ${p.accountTitle}');
      }
      if (p.jazzCashNumber != null && p.jazzCashNumber!.isNotEmpty) {
        buffer.writeln('• JazzCash: ${p.jazzCashNumber}');
      }
      if (p.easyPaisaNumber != null && p.easyPaisaNumber!.isNotEmpty) {
        buffer.writeln('• EasyPaisa: ${p.easyPaisaNumber}');
      }
    }

    buffer.writeln();
    buffer.writeln('_Generated via Udhar Book • Money, Clearly._');
    return buffer.toString();
  }

  /// Generates a monthly flat / group summary statement
  static String generateWorkspaceWhatsAppText(StatementReportData data) {
    final buffer = StringBuffer();
    final wsName = data.targetWorkspace?.name ?? 'Flatmates';

    buffer.writeln('📢 *$wsName — Monthly Expense Statement*');
    buffer.writeln('📅 *Period:* ${DateFormat('dd MMM yyyy').format(data.startDate)} – ${DateFormat('dd MMM yyyy').format(data.endDate)}');
    buffer.writeln('──────────────────────');

    buffer.writeln('💵 *Total Group Spending: ${data.totalDebit.formatted}*');
    buffer.writeln('🤝 *Total Repayments Recorded: ${data.totalCredit.formatted}*');
    buffer.writeln();

    if (data.items.isNotEmpty) {
      buffer.writeln('📋 *Recorded Expenses:*');
      for (final item in data.items.take(6)) {
        buffer.writeln('• ${_dateFormat.format(item.date)}: ${item.description} — *${item.amount.formatted}*');
      }
    }

    if (data.scheduledObligations.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('🗓️ *Scheduled Obligations (not included in spending):*');
      for (final b in data.scheduledObligations.take(6)) {
        buffer.writeln(
          '• ${_dateFormat.format(b.dueDate)}: ${b.title} — ${b.unpaidAmount.formatted} unpaid of ${b.totalAmount.formatted}',
        );
      }
    }

    buffer.writeln('──────────────────────');
    buffer.writeln('Please review your individual shares in Udhar Book.');
    buffer.writeln('_Generated via Udhar Book • Money, Clearly._');
    return buffer.toString();
  }

  /// Dispatches the statement via WhatsApp app or Web
  static Future<void> sendViaWhatsApp({
    required BuildContext context,
    required String text,
    String? phoneNumber,
  }) async {
    String cleanPhone = '';
    if (phoneNumber != null) {
      cleanPhone = phoneNumber.replaceAll(RegExp(r'[^0-9+]'), '');
      if (cleanPhone.startsWith('03')) {
        cleanPhone = '92${cleanPhone.substring(1)}';
      } else if (cleanPhone.startsWith('+')) {
        cleanPhone = cleanPhone.substring(1);
      }
    }

    final encodedText = Uri.encodeComponent(text);
    final String urlStr = cleanPhone.isNotEmpty
        ? 'https://wa.me/$cleanPhone?text=$encodedText'
        : 'https://wa.me/?text=$encodedText';

    final uri = Uri.parse(urlStr);
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        await Clipboard.setData(ClipboardData(text: text));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not open WhatsApp. Statement copied to clipboard!'),
            ),
          );
        }
      }
    } catch (e) {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Statement copied to clipboard!'),
          ),
        );
      }
    }
  }

  /// Copies statement text to system clipboard
  static Future<void> copyToClipboard(
    BuildContext context,
    String text,
  ) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Statement message copied to clipboard!'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }
}
