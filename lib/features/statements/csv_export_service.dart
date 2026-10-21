import 'dart:convert';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'statement_models.dart';

class CsvExportService {
  static final _dateFormat = DateFormat('yyyy-MM-dd');

  /// Converts statement data to CSV string
  static String generateCsvString(StatementReportData data) {
    final buffer = StringBuffer();

    // CSV Headers
    buffer.writeln('Date,Description,Category,Type,Debit_Given_Rs,Credit_Received_Rs,Running_Balance_Rs,Payment_Method');

    for (final item in data.items) {
      final dateStr = _dateFormat.format(item.date);
      final desc = _escapeCsv(item.description);
      final category = _escapeCsv(item.category ?? 'General');
      final type = item.type?.name ?? (item.isDebit ? 'debtGiven' : 'repaymentReceived');
      final debit = item.isDebit ? (item.amount.paisa / 100).toStringAsFixed(2) : '0.00';
      final credit = !item.isDebit ? (item.amount.paisa / 100).toStringAsFixed(2) : '0.00';
      final balance = (item.runningBalance.paisa / 100).toStringAsFixed(2);
      final method = item.paymentMethod?.name ?? '';

      buffer.writeln('$dateStr,$desc,$category,$type,$debit,$credit,$balance,$method');
    }

    return buffer.toString();
  }

  /// Exports the CSV file to the user's browser or device
  static Future<void> downloadCsv(StatementReportData data) async {
    final csvContent = generateCsvString(data);
    final bytes = utf8.encode(csvContent);
    final fileName = '${data.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.csv';

    await Printing.sharePdf(
      bytes: bytes,
      filename: fileName,
    );
  }

  static String _escapeCsv(String field) {
    if (field.contains(',') || field.contains('"') || field.contains('\n')) {
      return '"${field.replaceAll('"', '""')}"';
    }
    return field;
  }
}
