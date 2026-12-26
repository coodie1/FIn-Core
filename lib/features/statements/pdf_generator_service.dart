import 'dart:typed_data';
import 'package:flutter/material.dart' as material;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'statement_models.dart';

class PdfGeneratorService {
  static final _dateFormat = DateFormat('dd MMM yyyy');

  /// Generates the raw PDF bytes for a statement
  static Future<Uint8List> generatePdfBytes(StatementReportData data) async {
    final pdf = pw.Document();

    // Primary Colors
    const primaryTeal = PdfColor.fromInt(0xFF0F766E);
    const darkTeal = PdfColor.fromInt(0xFF0A2E28);
    const emerald = PdfColor.fromInt(0xFF10B981);
    const lightBg = PdfColor.fromInt(0xFFF8FAFC);
    const textDark = PdfColor.fromInt(0xFF1E293B);
    const textMuted = PdfColor.fromInt(0xFF64748B);
    const borderGray = PdfColor.fromInt(0xFFE2E8F0);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        header: (context) => _buildPdfHeader(data, primaryTeal, darkTeal, textMuted),
        footer: (context) => _buildPdfFooter(context, textMuted),
        build: (context) => [
          pw.SizedBox(height: 16),
          // KPI Summary Cards
          _buildKpiSummary(data, primaryTeal, emerald, lightBg, borderGray),
          pw.SizedBox(height: 20),

          // Transaction Table
          _buildTransactionTable(data, darkTeal, lightBg, borderGray, textDark, textMuted),
          if (data.scheduledObligations.isNotEmpty) ...[
            pw.SizedBox(height: 16),
            _buildScheduledObligationsSection(
              data,
              darkTeal,
              lightBg,
              borderGray,
              textDark,
              textMuted,
            ),
          ],
          pw.SizedBox(height: 20),

          // Payment details instructions (if provided)
          if (data.paymentDetails != null && data.paymentDetails!.hasDetails)
            _buildPaymentInstructions(data.paymentDetails!, darkTeal, emerald, lightBg, borderGray),
        ],
      ),
    );

    return pdf.save();
  }

  /// Opens the interactive print/download preview dialog
  static Future<void> previewOrPrintPdf(
    material.BuildContext context,
    StatementReportData data,
  ) async {
    await Printing.layoutPdf(
      onLayout: (format) => generatePdfBytes(data),
      name: '${data.title.replaceAll(' ', '_')}.pdf',
    );
  }

  static pw.Widget _buildPdfHeader(
    StatementReportData data,
    PdfColor primaryTeal,
    PdfColor darkTeal,
    PdfColor textMuted,
  ) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 12),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: PdfColor.fromInt(0xFFCBD5E1), width: 1)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                children: [
                  pw.Container(
                    width: 24,
                    height: 24,
                    decoration: pw.BoxDecoration(
                      color: primaryTeal,
                      borderRadius: pw.BorderRadius.circular(6),
                    ),
                    alignment: pw.Alignment.center,
                    child: pw.Text(
                      'U',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  pw.SizedBox(width: 8),
                  pw.Text(
                    'udharbook',
                    style: pw.TextStyle(
                      color: darkTeal,
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 18,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                'MONEY, CLEARLY. • OFFICIAL FINANCIAL STATEMENT',
                style: pw.TextStyle(
                  color: textMuted,
                  fontSize: 7,
                  fontWeight: pw.FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                data.title,
                style: pw.TextStyle(
                  color: darkTeal,
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'Period: ${_dateFormat.format(data.startDate)} – ${_dateFormat.format(data.endDate)}',
                style: pw.TextStyle(color: textMuted, fontSize: 8),
              ),
              pw.Text(
                'Generated on ${_dateFormat.format(data.generatedAt)}',
                style: pw.TextStyle(color: textMuted, fontSize: 8),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildKpiSummary(
    StatementReportData data,
    PdfColor primaryTeal,
    PdfColor emerald,
    PdfColor lightBg,
    PdfColor borderGray,
  ) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(12),
      decoration: pw.BoxDecoration(
        color: lightBg,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: borderGray),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
        children: [
          _buildKpiColumn('OPENING BALANCE', data.openingBalance.formatted, PdfColors.grey700),
          _buildKpiColumn('TOTAL GIVEN / DEBIT', data.totalDebit.formatted, primaryTeal),
          _buildKpiColumn('TOTAL REPAID / CREDIT', data.totalCredit.formatted, emerald),
          _buildKpiColumn(
            'NET CLOSING BALANCE',
            data.closingBalance.formatted,
            data.isReceivable
                ? primaryTeal
                : data.isPayable
                    ? const PdfColor.fromInt(0xFFD97706)
                    : emerald,
            isHighlight: true,
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildKpiColumn(
    String label,
    String value,
    PdfColor color, {
    bool isHighlight = false,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: 7,
            color: PdfColors.grey600,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: isHighlight ? 13 : 11,
            color: color,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ],
    );
  }

  static pw.Widget _buildTransactionTable(
    StatementReportData data,
    PdfColor darkTeal,
    PdfColor lightBg,
    PdfColor borderGray,
    PdfColor textDark,
    PdfColor textMuted,
  ) {
    if (data.items.isEmpty) {
      return pw.Container(
        padding: const pw.EdgeInsets.all(24),
        alignment: pw.Alignment.center,
        child: pw.Text(
          'No transactions recorded within this statement period.',
          style: pw.TextStyle(color: textMuted, fontSize: 10),
        ),
      );
    }

    final headers = ['Date', 'Description', 'Category', 'Debit (+)', 'Credit (-)', 'Balance'];

    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: data.items.map((item) {
        return [
          _dateFormat.format(item.date),
          item.description,
          item.category ?? 'General',
          item.isDebit ? item.amount.formatted : '-',
          !item.isDebit ? item.amount.formatted : '-',
          item.runningBalance.formatted,
        ];
      }).toList(),
      headerStyle: pw.TextStyle(
        color: PdfColors.white,
        fontSize: 8,
        fontWeight: pw.FontWeight.bold,
      ),
      headerDecoration: pw.BoxDecoration(color: darkTeal),
      cellStyle: pw.TextStyle(color: textDark, fontSize: 8),
      cellAlignment: pw.Alignment.centerLeft,
      cellAlignments: {
        3: pw.Alignment.centerRight,
        4: pw.Alignment.centerRight,
        5: pw.Alignment.centerRight,
      },
      rowDecoration: pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: borderGray, width: 0.5)),
      ),
      oddRowDecoration: pw.BoxDecoration(color: lightBg),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    );
  }

  static pw.Widget _buildScheduledObligationsSection(
    StatementReportData data,
    PdfColor darkTeal,
    PdfColor lightBg,
    PdfColor borderGray,
    PdfColor textDark,
    PdfColor textMuted,
  ) {
    final headers = ['Due Date', 'Bill', 'Category', 'Status', 'Total', 'Unpaid'];
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Scheduled Obligations (Informational — not included in recorded spending)',
          style: pw.TextStyle(
            color: darkTeal,
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 6),
        pw.TableHelper.fromTextArray(
          headers: headers,
          data: data.scheduledObligations.map((b) {
            final status = b.totalMembersCount == 0
                ? 'Scheduled'
                : '${b.paidMembersCount}/${b.totalMembersCount} marked paid';
            return [
              _dateFormat.format(b.dueDate),
              b.title,
              b.category,
              status,
              b.totalAmount.formatted,
              b.unpaidAmount.formatted,
            ];
          }).toList(),
          headerStyle: pw.TextStyle(
            color: PdfColors.white,
            fontSize: 7.5,
            fontWeight: pw.FontWeight.bold,
          ),
          headerDecoration: pw.BoxDecoration(color: darkTeal),
          cellStyle: pw.TextStyle(color: textDark, fontSize: 7.5),
          cellAlignments: {
            4: pw.Alignment.centerRight,
            5: pw.Alignment.centerRight,
          },
          rowDecoration: pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: borderGray, width: 0.5),
            ),
          ),
          oddRowDecoration: pw.BoxDecoration(color: lightBg),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          'Total unpaid scheduled obligations: ${data.scheduledObligationsTotal.formatted}',
          style: pw.TextStyle(color: textMuted, fontSize: 7.5),
        ),
      ],
    );
  }

  static pw.Widget _buildPaymentInstructions(
    PaymentDetails details,
    PdfColor darkTeal,
    PdfColor emerald,
    PdfColor lightBg,
    PdfColor borderGray,
  ) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(12),
      decoration: pw.BoxDecoration(
        color: lightBg,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: borderGray),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'PAYMENT & SETTLEMENT DETAILS',
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: darkTeal,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Row(
            children: [
              if (details.raastId != null && details.raastId!.isNotEmpty) ...[
                pw.Expanded(
                  child: pw.Text(
                    'Raast ID: ${details.raastId}',
                    style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                  ),
                ),
              ],
              if (details.bankName != null && details.accountNumber != null) ...[
                pw.Expanded(
                  child: pw.Text(
                    'Bank: ${details.bankName} • A/C: ${details.accountNumber}',
                    style: const pw.TextStyle(fontSize: 8),
                  ),
                ),
              ],
              if (details.accountTitle != null) ...[
                pw.Expanded(
                  child: pw.Text(
                    'Title: ${details.accountTitle}',
                    style: const pw.TextStyle(fontSize: 8),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildPdfFooter(pw.Context context, PdfColor textMuted) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(top: 8),
      decoration: const pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: PdfColor.fromInt(0xFFCBD5E1), width: 0.5)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'Udhar Book • Deterministic Integer Paisa Math (Hare-Niemeyer Algorithm)',
            style: pw.TextStyle(color: textMuted, fontSize: 7),
          ),
          pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: pw.TextStyle(color: textMuted, fontSize: 7),
          ),
        ],
      ),
    );
  }
}
