import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/domain/entities.dart';
import '../../core/security/workspace_access_controller.dart';
import '../auth/auth_session_service.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import '../shared_expenses/shared_expense_models.dart';
import 'csv_export_service.dart';
import 'pdf_generator_service.dart';
import 'statement_builder_service.dart';
import 'statement_models.dart';
import 'whatsapp_statement_service.dart';

Future<void> showStatementExportDialog(
  BuildContext context, {
  Person? person,
  Workspace? workspace,
  required List<LedgerTransaction> transactions,
  List<SharedExpense> sharedExpenses = const [],
  List<RecurringBill> recurringBills = const [],
  WorkspaceAccessController? accessController,
  String? accountId,
}) async {
  WorkspaceAccessController? resolvedController = accessController;
  if (resolvedController == null) {
    try {
      resolvedController =
          Provider.of<WorkspaceAccessController>(context, listen: false);
    } on ProviderNotFoundException {
      resolvedController = null;
    }
  }
  String? resolvedAccountId = accountId;
  if (resolvedAccountId == null) {
    try {
      final auth = Provider.of<AuthSessionService>(context, listen: false);
      resolvedAccountId = auth.isAuthenticated ? auth.currentUser?.id : null;
    } on ProviderNotFoundException {
      resolvedAccountId = null;
    }
  }

  await showAppDialog(
    context: context,
    builder: (ctx) => _StatementExportDialogWidget(
      person: person,
      workspace: workspace,
      transactions: transactions,
      sharedExpenses: sharedExpenses,
      recurringBills: recurringBills,
      accessController: resolvedController,
      accountId: resolvedAccountId,
    ),
  );
}

class _StatementExportDialogWidget extends StatefulWidget {
  const _StatementExportDialogWidget({
    this.person,
    this.workspace,
    required this.transactions,
    required this.sharedExpenses,
    required this.recurringBills,
    this.accessController,
    this.accountId,
  });

  final Person? person;
  final Workspace? workspace;
  final List<LedgerTransaction> transactions;
  final List<SharedExpense> sharedExpenses;
  final List<RecurringBill> recurringBills;
  final WorkspaceAccessController? accessController;
  final String? accountId;

  @override
  State<_StatementExportDialogWidget> createState() =>
      _StatementExportDialogWidgetState();
}

class _StatementExportDialogWidgetState
    extends State<_StatementExportDialogWidget> {
  int _selectedTab = 0; // 0: PDF, 1: WhatsApp, 2: CSV
  StatementPeriod _selectedPeriod = StatementPeriod.allTime;

  // Optional payment details
  final _raastController = TextEditingController(text: '0300-5551000');
  final _bankController = TextEditingController(text: 'Meezan Bank');
  final _accountController = TextEditingController(text: '010203040506');
  final _titleController = TextEditingController(text: 'Umair Khan');
  bool _showPaymentInputs = false;

  @override
  void initState() {
    super.initState();
    widget.accessController?.addListener(_onAccessChanged);
  }

  void _onAccessChanged() {
    if (mounted) setState(() {});
  }

  bool get _isExplicitWorkspaceRevoked =>
      widget.workspace != null &&
      widget.accessController != null &&
      widget.accessController!.isWorkspaceRestricted(
        widget.workspace!.id,
        accountId: widget.accountId,
      );

  bool _isAllowedWs(String? wsId) {
    if (wsId == null || widget.accessController == null) return true;
    return !widget.accessController!.isWorkspaceRestricted(
      wsId,
      accountId: widget.accountId,
    );
  }

  StatementReportData? _buildAuthorizedReportData() {
    if (_isExplicitWorkspaceRevoked) return null;
    final allowedTxs =
        widget.transactions.where((t) => _isAllowedWs(t.workspaceId)).toList();
    final allowedExpenses =
        widget.sharedExpenses.where((e) => _isAllowedWs(e.workspaceId)).toList();
    final allowedBills =
        widget.recurringBills.where((b) => _isAllowedWs(b.workspaceId)).toList();
    return _generateReportData(
      transactions: allowedTxs,
      sharedExpenses: allowedExpenses,
      recurringBills: allowedBills,
    );
  }

  Future<void> _guardExport(
    Future<void> Function(StatementReportData data) action,
  ) async {
    final authorized = _buildAuthorizedReportData();
    if (authorized == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Export blocked: access to this workspace has been revoked.',
            ),
          ),
        );
      }
      return;
    }
    await action(authorized);
  }

  @override
  void dispose() {
    widget.accessController?.removeListener(_onAccessChanged);
    _raastController.dispose();
    _bankController.dispose();
    _accountController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  StatementReportData _generateReportData({
    required List<LedgerTransaction> transactions,
    required List<SharedExpense> sharedExpenses,
    required List<RecurringBill> recurringBills,
  }) {
    final payment = PaymentDetails(
      raastId: _raastController.text.trim().isEmpty ? null : _raastController.text.trim(),
      bankName: _bankController.text.trim().isEmpty ? null : _bankController.text.trim(),
      accountNumber: _accountController.text.trim().isEmpty ? null : _accountController.text.trim(),
      accountTitle: _titleController.text.trim().isEmpty ? null : _titleController.text.trim(),
    );

    if (widget.person != null) {
      return StatementBuilderService.buildPersonStatement(
        person: widget.person!,
        allTransactions: transactions,
        period: _selectedPeriod,
        paymentDetails: payment,
      );
    } else if (widget.workspace != null) {
      return StatementBuilderService.buildWorkspaceStatement(
        workspace: widget.workspace!,
        allTransactions: transactions,
        sharedExpenses: sharedExpenses,
        recurringBills: recurringBills,
        period: _selectedPeriod,
        paymentDetails: payment,
      );
    } else {
      // Aggregate across all authorized passed records when no single workspace is selected.
      final ws = Workspace(name: 'General Ledger', type: WorkspaceType.personal);
      return StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: transactions,
        sharedExpenses: sharedExpenses,
        recurringBills: recurringBills,
        period: _selectedPeriod,
        paymentDetails: payment,
        filterByWorkspace: false,
      );
    }
  }

  String _generateWhatsAppText(StatementReportData reportData) {
    if (reportData.type == StatementType.workspaceSummary) {
      return WhatsAppStatementService.generateWorkspaceWhatsAppText(reportData);
    }
    return WhatsAppStatementService.generatePersonWhatsAppText(reportData);
  }

  @override
  Widget build(BuildContext context) {
    final reportData = _buildAuthorizedReportData();
    final recipientName = widget.person?.name ?? widget.workspace?.name ?? 'Ledger';

    if (reportData == null) {
      return Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Container(
          width: 480,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppTheme.elevatedSurface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppTheme.borderColor, width: 1.2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.lock_outline_rounded, color: AppTheme.amber, size: 22),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Workspace Access Revoked',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Your membership in this workspace has been revoked. Cached financial records are preserved in encrypted storage, and statement export is blocked.',
                style: TextStyle(fontSize: 13, color: AppTheme.mutedLight, height: 1.4),
              ),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.emerald,
                    foregroundColor: const Color(0xFF06101B),
                  ),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 580,
        constraints: const BoxConstraints(maxHeight: 740),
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
                      color: AppTheme.glassEmerald,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.brightEmerald.withValues(alpha: 0.3),
                      ),
                    ),
                    child: const Icon(
                      Icons.description_rounded,
                      color: AppTheme.brightEmerald,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Export Statement: $recipientName',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const Text(
                          'Branded PDF invoices, WhatsApp reminders, and CSV exports',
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
                  // Format Switcher Tabs
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Row(
                      children: [
                        _buildFormatTab(0, Icons.picture_as_pdf_rounded, 'PDF Statement'),
                        _buildFormatTab(1, Icons.chat_rounded, 'WhatsApp Summary'),
                        _buildFormatTab(2, Icons.table_chart_rounded, 'Excel / CSV'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Period Selection Chips
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'PERIOD:',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: AppTheme.mutedLight,
                        ),
                      ),
                      _buildPeriodChip(StatementPeriod.allTime, 'All Time'),
                      _buildPeriodChip(StatementPeriod.thisMonth, 'This Month'),
                      _buildPeriodChip(StatementPeriod.lastMonth, 'Last Month'),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Payment details expandable section
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: () => setState(() => _showPaymentInputs = !_showPaymentInputs),
                          child: Row(
                            children: [
                              const Icon(Icons.qr_code_rounded, size: 16, color: AppTheme.brightEmerald),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Payment & Settlement Details',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _showPaymentInputs ? 'Hide' : 'Edit Info',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.brightEmerald,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _showPaymentInputs
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 16,
                                color: AppTheme.brightEmerald,
                              ),
                            ],
                          ),
                        ),
                        if (_showPaymentInputs) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _raastController,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: InputDecoration(
                                    labelText: 'Raast ID / Phone',
                                    labelStyle: const TextStyle(color: AppTheme.mutedLight, fontSize: 11),
                                    filled: true,
                                    fillColor: AppTheme.darkTeal,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _bankController,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: InputDecoration(
                                    labelText: 'Bank Name',
                                    labelStyle: const TextStyle(color: AppTheme.mutedLight, fontSize: 11),
                                    filled: true,
                                    fillColor: AppTheme.darkTeal,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _accountController,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: InputDecoration(
                                    labelText: 'Account / IBAN Number',
                                    labelStyle: const TextStyle(color: AppTheme.mutedLight, fontSize: 11),
                                    filled: true,
                                    fillColor: AppTheme.darkTeal,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _titleController,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: InputDecoration(
                                    labelText: 'Account Title',
                                    labelStyle: const TextStyle(color: AppTheme.mutedLight, fontSize: 11),
                                    filled: true,
                                    fillColor: AppTheme.darkTeal,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Dynamic Live Preview
                  if (_selectedTab == 1) ...[
                    // WhatsApp Preview Card
                    const Text(
                      'WHATSAPP MESSAGE PREVIEW',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: AppTheme.mutedLight,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.inputBackground,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFF25D366).withValues(alpha: 0.3),
                        ),
                      ),
                      child: SelectableText(
                        _generateWhatsAppText(reportData),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          height: 1.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ] else if (_selectedTab == 0) ...[
                    // PDF Preview Summary
                    Container(
                      padding: const EdgeInsets.all(16),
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
                              const Icon(Icons.picture_as_pdf_rounded, size: 18, color: AppTheme.brightEmerald),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'A4 Official Statement Preview',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppTheme.glassEmerald,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${reportData.items.length} Entries',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.brightEmerald,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              _buildMetricItem('Debit (Given)', reportData.totalDebit.formatted, AppTheme.amber),
                              _buildMetricItem('Credit (Repaid)', reportData.totalCredit.formatted, AppTheme.brightEmerald),
                              _buildMetricItem(
                                'Net Balance',
                                reportData.closingBalance.formatted,
                                reportData.isReceivable
                                    ? AppTheme.brightEmerald
                                    : reportData.isPayable
                                        ? AppTheme.amber
                                        : Colors.white,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          const Divider(height: 1, color: AppTheme.borderColor),
                          const SizedBox(height: 10),
                          const Text(
                            'Generates a high-contrast, emerald-accented A4 PDF document with table of entries, opening balance, and payment coordinates.',
                            style: TextStyle(fontSize: 11, color: AppTheme.mutedLight, height: 1.3),
                          ),
                          if (reportData.scheduledObligations.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              'Scheduled obligations (not included in recorded spending): ${reportData.scheduledObligations.length} bill(s), ${reportData.scheduledObligationsTotal.formatted} unpaid.',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.amber,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ] else ...[
                    // CSV Preview
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceCard,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppTheme.borderColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.table_chart_rounded, size: 18, color: AppTheme.brightEmerald),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Spreadsheet CSV Preview',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Columns: Date, Description, Category, Type, Debit_Given_Rs, Credit_Received_Rs, Running_Balance_Rs, Payment_Method',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.brightEmerald,
                              fontFamily: 'monospace',
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Contains ${reportData.items.length} transaction rows. Ready to open in Microsoft Excel, Google Sheets, or Apple Numbers.',
                            style: const TextStyle(fontSize: 12, color: AppTheme.mutedLight),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Footer Actions
            const Divider(height: 1, color: AppTheme.borderColor),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                  ),
                  if (_selectedTab == 0)
                    AppScaleTap(
                      onTap: () => _guardExport(
                        (data) => PdfGeneratorService.previewOrPrintPdf(context, data),
                      ),
                      child: FilledButton.icon(
                        onPressed: () => _guardExport(
                          (data) => PdfGeneratorService.previewOrPrintPdf(context, data),
                        ),
                        icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                        label: const Text('Preview / Download PDF'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.emerald,
                          foregroundColor: const Color(0xFF06101B),
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    )
                  else if (_selectedTab == 1)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _guardExport(
                            (data) async => WhatsAppStatementService.copyToClipboard(
                              context,
                              _generateWhatsAppText(data),
                            ),
                          ),
                          icon: const Icon(Icons.copy_rounded, size: 14),
                          label: const Text('Copy Text'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: AppTheme.borderColor),
                          ),
                        ),
                        AppScaleTap(
                          onTap: () => _guardExport(
                            (data) => WhatsAppStatementService.sendViaWhatsApp(
                              context: context,
                              text: _generateWhatsAppText(data),
                              phoneNumber: widget.person?.phone,
                            ),
                          ),
                          child: FilledButton.icon(
                            onPressed: () => _guardExport(
                              (data) => WhatsAppStatementService.sendViaWhatsApp(
                                context: context,
                                text: _generateWhatsAppText(data),
                                phoneNumber: widget.person?.phone,
                              ),
                            ),
                            icon: const Icon(Icons.send_rounded, size: 16),
                            label: const Text('Send on WhatsApp'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF25D366),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),
                      ],
                    )
                  else
                    AppScaleTap(
                      onTap: () => _guardExport(
                        (data) async => CsvExportService.downloadCsv(data),
                      ),
                      child: FilledButton.icon(
                        onPressed: () => _guardExport(
                          (data) async => CsvExportService.downloadCsv(data),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Download .CSV File'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.emerald,
                          foregroundColor: const Color(0xFF06101B),
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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

  Widget _buildFormatTab(int index, IconData icon, String label) {
    final isSelected = _selectedTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedTab = index),
        child: AnimatedContainer(
          duration: AppMotion.shortDuration,
          curve: AppMotion.curveEnter,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppTheme.emerald : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: isSelected ? Colors.white : AppTheme.mutedLight),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected ? Colors.white : AppTheme.mutedLight,
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPeriodChip(StatementPeriod period, String label) {
    final isSelected = _selectedPeriod == period;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: AppTheme.emerald,
      backgroundColor: AppTheme.surfaceCard,
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : AppTheme.mutedLight,
        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        fontSize: 11,
      ),
      onSelected: (val) {
        if (val) setState(() => _selectedPeriod = period);
      },
    );
  }

  Widget _buildMetricItem(String title, String value, Color color) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 10, color: AppTheme.mutedLight)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }
}
