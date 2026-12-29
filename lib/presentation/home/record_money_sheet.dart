import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../features/nlp/draft_transaction.dart';
import '../../features/nlp/llm_gateway.dart';
import '../../features/nlp/rule_based_parser.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';

enum RecordMoneyMode { manual, quick }

/// Unified "Record money" modal bottom sheet combining:
/// - **Manual entry**: full transaction fields, direction/type, contact
///   creation inline (no dead end when contacts are empty), date, category,
///   notes, workspace, validation, and integer-paisa precision.
/// - **Quick entry**: natural-language parsing using the existing
///   [RuleBasedParser] and optional [ILlmGateway] proxy, with plain-language
///   wording (no AI/sparkle/chatbot branding) and mandatory draft review &
///   confirmation before saving.
Future<bool> showRecordMoneySheet(
  BuildContext context, {
  required List<Person> people,
  required List<Workspace> workspaces,
  required String activeWorkspaceName,
  RecordMoneyMode initialMode = RecordMoneyMode.manual,
  TransactionType initialType = TransactionType.debtGiven,
  String? initialDescription,
  String? initialQuickText,
  String? initialCategory,
  Future<void> Function(
    DraftTransaction draft,
    Money amount,
    NlpIntent intent,
    Person? person,
  )? onConfirmQuickDraft,
  VoidCallback? onSaved,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _RecordMoneySheetBody(
      people: people,
      workspaces: workspaces,
      activeWorkspaceName: activeWorkspaceName,
      initialMode: initialMode,
      initialType: initialType,
      initialDescription: initialDescription,
      initialQuickText: initialQuickText,
      initialCategory: initialCategory,
      onSaved: onSaved,
    ),
  );
  return result == true;
}

class _RecordMoneySheetBody extends StatefulWidget {
  const _RecordMoneySheetBody({
    required this.people,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.initialMode,
    required this.initialType,
    this.initialDescription,
    this.initialQuickText,
    this.initialCategory,
    this.onSaved,
  });

  final List<Person> people;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final RecordMoneyMode initialMode;
  final TransactionType initialType;
  final String? initialDescription;
  final String? initialQuickText;
  final String? initialCategory;
  final VoidCallback? onSaved;

  @override
  State<_RecordMoneySheetBody> createState() => _RecordMoneySheetBodyState();
}

class _RecordMoneySheetBodyState extends State<_RecordMoneySheetBody> {
  final _parser = RuleBasedParser();
  final _scrollController = ScrollController();
  final _draftKey = GlobalKey();

  // Mode
  late RecordMoneyMode _mode;

  // Contacts list (supports adding a person inline without closing the sheet)
  late List<Person> _people;

  // Manual entry controllers & state (preserved when switching tabs)
  late final TextEditingController _amountCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _notesCtrl;
  late final TextEditingController _categoryCtrl;
  late TransactionType _selectedType;
  String? _selectedPersonId;
  String? _selectedWorkspaceId;
  DateTime _selectedDate = DateTime.now();

  // Quick entry controllers & state (preserved when switching tabs)
  late final TextEditingController _quickCtrl;
  DraftTransaction? _draft;
  String? _draftPersonName;
  Money? _draftAmount;
  NlpIntent? _draftIntent;
  String? _quickError;
  bool _parsing = false;

  bool _saving = false;
  String? _manualError;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _people = List<Person>.from(widget.people);
    _selectedType = widget.initialType;
    _selectedPersonId = _people.isNotEmpty ? _people.first.id : null;
    _selectedWorkspaceId = widget.workspaces
        .where((w) => w.name == widget.activeWorkspaceName)
        .firstOrNull
        ?.id;
    _amountCtrl = TextEditingController();
    _descCtrl = TextEditingController(text: widget.initialDescription ?? '');
    _notesCtrl = TextEditingController();
    _categoryCtrl = TextEditingController(text: widget.initialCategory ?? '');
    _quickCtrl = TextEditingController(text: widget.initialQuickText ?? '');

    if (widget.initialQuickText != null &&
        widget.initialQuickText!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reviewQuickEntry();
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _amountCtrl.dispose();
    _descCtrl.dispose();
    _notesCtrl.dispose();
    _categoryCtrl.dispose();
    _quickCtrl.dispose();
    super.dispose();
  }

  void _revealDraft() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _draftKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: AppDurations.small,
          curve: AppCurves.enter,
          alignment: 0.1,
        );
      }
    });
  }

  Future<void> _reviewQuickEntry() async {
    final text = _quickCtrl.text.trim();
    if (text.isEmpty) {
      setState(() {
        _draft = null;
        _quickError = 'Enter a short description, e.g. "Gave Ali Rs 5,000 for dinner".';
      });
      return;
    }

    final parsed = _parser.parse(text);
    setState(() {
      _quickError = null;
      _draft = parsed;
      _draftPersonName = parsed.personName;
      _draftAmount = parsed.amount;
      _draftIntent = parsed.intent;
    });
    _revealDraft();

    if (parsed.confidence >= 0.6 || !mounted) return;
    setState(() => _parsing = true);
    try {
      final gateway = context.read<ILlmGateway>();
      final suggestion = await gateway.parseComplexPrompt(
        text,
        activeWorkspaceId: _selectedWorkspaceId,
      );
      if (!mounted || _quickCtrl.text.trim() != text) return;
      if (suggestion != null) {
        setState(() {
          _draft = suggestion;
          _draftPersonName = suggestion.personName;
          _draftAmount = suggestion.amount;
          _draftIntent = suggestion.intent;
        });
        _revealDraft();
      }
    } catch (_) {
      // Keep the deterministic local draft visible if remote parsing is offline.
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _addPersonInline({String? suggestedName}) async {
    final nameCtrl = TextEditingController(text: suggestedName ?? '');
    final created = await showAppDialog<Person>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('New contact'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Name',
            hintText: 'e.g. Ali Raza',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final clean = nameCtrl.text.trim();
              if (clean.isEmpty) return;
              final person = Person(name: clean);
              try {
                final messenger = ScaffoldMessenger.of(context);
                await context.read<IPersonRepository>().save(person);
                if (dialogCtx.mounted) Navigator.pop(dialogCtx, person);
                if (!dialogCtx.mounted) return;
                messenger.clearSnackBars();
              } catch (e) {
                if (dialogCtx.mounted) {
                  ScaffoldMessenger.of(dialogCtx).showSnackBar(
                    SnackBar(content: Text('Could not add contact: $e')),
                  );
                }
              }
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (created != null && mounted) {
      setState(() {
        _people = [..._people, created];
        _selectedPersonId = created.id;
        _draftPersonName = created.name;
      });
    }
  }

  Future<void> _saveManual() async {
    final amount = Money.tryParsePkr(_amountCtrl.text.trim());
    final desc = _descCtrl.text.trim();
    if (amount == null || amount.paisa <= 0) {
      setState(() => _manualError = 'Enter a valid positive PKR amount.');
      return;
    }
    if (desc.isEmpty) {
      setState(() => _manualError = 'Enter a short description or purpose.');
      return;
    }

    final needsPerson = _selectedType == TransactionType.debtGiven ||
        _selectedType == TransactionType.debtReceived ||
        _selectedType == TransactionType.repaymentGiven ||
        _selectedType == TransactionType.repaymentReceived;
    if (needsPerson && _selectedPersonId == null) {
      setState(() => _manualError = 'Select or add a contact for this entry.');
      return;
    }

    setState(() {
      _manualError = null;
      _saving = true;
    });

    final partyRole = switch (_selectedType) {
      TransactionType.debtGiven => PartyRole.recipient,
      TransactionType.repaymentGiven => PartyRole.recipient,
      TransactionType.repaymentReceived => PartyRole.payer,
      TransactionType.debtReceived => PartyRole.payer,
      TransactionType.rentPayment => PartyRole.payer,
      _ => PartyRole.participant,
    };

    final tx = LedgerTransaction(
      workspaceId: _selectedWorkspaceId,
      type: _selectedType,
      description: desc,
      amount: amount,
      date: _selectedDate,
      category: _categoryCtrl.text.trim().isEmpty
          ? null
          : _categoryCtrl.text.trim(),
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      parties: _selectedPersonId != null
          ? [
              TransactionParty(
                personId: _selectedPersonId!,
                role: partyRole,
                amount: amount,
              ),
            ]
          : const [],
    );

    try {
      await context.read<ITransactionRepository>().save(tx);
      if (!mounted) return;
      widget.onSaved?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved: $desc (${amount.formatted})')),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _manualError = 'Could not save entry: $e';
      });
    }
  }

  Future<void> _saveQuickDraft() async {
    final d = _draft;
    final amount = _draftAmount ?? d?.amount;
    final intent = _draftIntent ?? d?.intent ?? NlpIntent.ambiguous;
    final personName = (_draftPersonName ?? d?.personName ?? '').trim();
    if (d == null || amount == null || amount.paisa <= 0) {
      setState(() => _quickError = 'Enter or select an amount before saving.');
      return;
    }

    final matchedPerson = personName.isEmpty
        ? null
        : _people
            .where((p) => p.name.toLowerCase() == personName.toLowerCase())
            .firstOrNull;

    final needsPerson = intent == NlpIntent.gaveMoney ||
        intent == NlpIntent.gotMoney ||
        intent == NlpIntent.rentCollection;

    if (needsPerson && matchedPerson == null) {
      setState(() => _quickError = personName.isEmpty
          ? 'Choose a contact before saving.'
          : 'Add "$personName" to contacts or pick an existing contact.');
      return;
    }

    setState(() {
      _quickError = null;
      _saving = true;
    });

    final txType = switch (intent) {
      NlpIntent.gaveMoney => TransactionType.debtGiven,
      NlpIntent.gotMoney => TransactionType.repaymentReceived,
      NlpIntent.debtOwed => TransactionType.debtReceived,
      NlpIntent.sharedExpense => TransactionType.sharedExpense,
      NlpIntent.rentCollection => TransactionType.rentPayment,
      NlpIntent.expense => TransactionType.expense,
      NlpIntent.ambiguous => TransactionType.debtGiven,
    };
    final partyRole = switch (txType) {
      TransactionType.debtGiven => PartyRole.recipient,
      TransactionType.repaymentReceived => PartyRole.payer,
      TransactionType.rentPayment => PartyRole.payer,
      _ => PartyRole.participant,
    };
    final desc = (d.description?.trim().isNotEmpty == true)
        ? d.description!.trim()
        : d.rawText.trim();

    final tx = LedgerTransaction(
      workspaceId: _selectedWorkspaceId,
      type: txType,
      description: desc,
      amount: amount,
      date: d.date ?? DateTime.now(),
      parties: matchedPerson != null
          ? [
              TransactionParty(
                personId: matchedPerson.id,
                role: partyRole,
                amount: amount,
              ),
            ]
          : const [],
    );

    try {
      await context.read<ITransactionRepository>().save(tx);
      if (!mounted) return;
      widget.onSaved?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved: $desc (${amount.formatted})')),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _quickError = 'Could not save entry: $e';
      });
    }
  }

  void _transferDraftToManual() {
    final d = _draft;
    if (d == null) return;
    final amount = _draftAmount ?? d.amount;
    if (amount != null && amount.paisa > 0) {
      _amountCtrl.text = (amount.paisa / 100).toStringAsFixed(
        amount.paisa % 100 == 0 ? 0 : 2,
      );
    }
    if ((d.description ?? d.rawText).trim().isNotEmpty) {
      _descCtrl.text = (d.description ?? d.rawText).trim();
    }
    final personName = (_draftPersonName ?? d.personName ?? '').trim();
    final matched = personName.isEmpty
        ? null
        : _people
            .where((p) => p.name.toLowerCase() == personName.toLowerCase())
            .firstOrNull;
    if (matched != null) {
      _selectedPersonId = matched.id;
    }
    _selectedType = switch (_draftIntent ?? d.intent) {
      NlpIntent.gotMoney => TransactionType.repaymentReceived,
      NlpIntent.debtOwed => TransactionType.debtReceived,
      NlpIntent.sharedExpense => TransactionType.sharedExpense,
      NlpIntent.rentCollection => TransactionType.rentPayment,
      NlpIntent.expense => TransactionType.expense,
      NlpIntent.gaveMoney || NlpIntent.ambiguous => TransactionType.debtGiven,
    };
    setState(() => _mode = RecordMoneyMode.manual);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2015),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: BoxDecoration(
            color: t.elevatedSurface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: t.borderStandard, width: 0.9),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag handle
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Record money',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.3,
                          color: t.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context, false),
                      tooltip: 'Close',
                      icon: Icon(Icons.close_rounded, color: t.textSecondary),
                    ),
                  ],
                ),
              ),
              // Segmented toggle: Manual entry | Quick entry
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration: BoxDecoration(
                    color: t.inputBackground,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: t.borderSubtle, width: 0.8),
                  ),
                  child: AnimatedSelectionIndicator(
                    selectedIndex: _mode == RecordMoneyMode.manual ? 0 : 1,
                    itemCount: 2,
                    pillColor: t.interactiveBlue.withValues(alpha: 0.20),
                    borderColor: t.primaryBlue.withValues(alpha: 0.40),
                    borderRadius: 10,
                    padding: const EdgeInsets.all(4),
                    children: [
                      _ModeTabButton(
                        label: 'Manual entry',
                        selected: _mode == RecordMoneyMode.manual,
                        onTap: () =>
                            setState(() => _mode = RecordMoneyMode.manual),
                      ),
                      _ModeTabButton(
                        label: 'Quick entry',
                        selected: _mode == RecordMoneyMode.quick,
                        onTap: () =>
                            setState(() => _mode = RecordMoneyMode.quick),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // Scrollable body
              Flexible(
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  child: AnimatedStateSwitcher(
                    child: _mode == RecordMoneyMode.manual
                        ? _buildManualForm(t)
                        : _buildQuickForm(t),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildManualForm(UdharThemeTokens t) {
    final typeOptions = [
      (TransactionType.debtGiven, 'Gave money'),
      (TransactionType.repaymentReceived, 'Received payment'),
      (TransactionType.debtReceived, 'Borrowed'),
      (TransactionType.repaymentGiven, 'Paid back'),
      (TransactionType.sharedExpense, 'Split bill'),
      (TransactionType.rentPayment, 'Rent payment'),
      (TransactionType.expense, 'Expense'),
      (TransactionType.income, 'Income'),
    ];
    final dateLabel =
        '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}';

    return Column(
      key: const ValueKey('manual_entry_form'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Type',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<TransactionType>(
          initialValue: _selectedType,
          dropdownColor: t.elevatedSurface,
          isExpanded: true,
          items: typeOptions
              .map(
                (entry) => DropdownMenuItem(
                  value: entry.$1,
                  child: Text(
                    entry.$2,
                    style: TextStyle(fontSize: 14, color: t.textPrimary),
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _selectedType = v);
          },
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                'Contact',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: t.textSecondary,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => _addPersonInline(),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('New contact', style: TextStyle(fontSize: 12)),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        DropdownButtonFormField<String?>(
          initialValue: _people.any((p) => p.id == _selectedPersonId)
              ? _selectedPersonId
              : null,
          dropdownColor: t.elevatedSurface,
          isExpanded: true,
          hint: Text(
            _people.isEmpty
                ? 'Add a contact first or select none'
                : 'Select contact',
            style: TextStyle(fontSize: 13, color: t.textMuted),
          ),
          items: [
            DropdownMenuItem<String?>(
              value: null,
              child: Text(
                'None / General',
                style: TextStyle(fontSize: 14, color: t.textSecondary),
              ),
            ),
            ..._people.map(
              (p) => DropdownMenuItem<String?>(
                value: p.id,
                child: Text(
                  p.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: t.textPrimary),
                ),
              ),
            ),
          ],
          onChanged: (v) => setState(() => _selectedPersonId = v),
        ),
        const SizedBox(height: 14),
        Text(
          'Amount (PKR)',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w500,
            color: t.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          decoration: const InputDecoration(
            prefixText: 'Rs ',
            hintText: '5,000',
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Description',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _descCtrl,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'e.g. Dinner, Rent advance, Grocery split',
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Date',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: t.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: t.inputBackground,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: t.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 16,
                            color: t.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              dateLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: t.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Category',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: t.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _categoryCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Optional',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Notes',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _notesCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Optional reference or details',
          ),
        ),
        if (widget.workspaces.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            'Workspace',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String?>(
            initialValue: _selectedWorkspaceId,
            dropdownColor: t.elevatedSurface,
            isExpanded: true,
            items: [
              DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  'Default / General',
                  style: TextStyle(fontSize: 14, color: t.textSecondary),
                ),
              ),
              ...widget.workspaces.map(
                (w) => DropdownMenuItem<String?>(
                  value: w.id,
                  child: Text(
                    w.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: t.textPrimary),
                  ),
                ),
              ),
            ],
            onChanged: (v) => setState(() => _selectedWorkspaceId = v),
          ),
        ],
        if (_manualError != null) ...[
          const SizedBox(height: 12),
          Text(
            _manualError!,
            style: TextStyle(fontSize: 12, color: t.error),
          ),
        ],
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton(
            onPressed: _saving ? null : _saveManual,
            child: Text(
              _saving ? 'Saving…' : 'Save entry',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickForm(UdharThemeTokens t) {
    final d = _draft;
    final effectiveAmount = _draftAmount ?? d?.amount;
    final effectivePersonName = (_draftPersonName ?? d?.personName ?? '').trim();
    final effectiveIntent = _draftIntent ?? d?.intent ?? NlpIntent.ambiguous;
    final matchedPerson = effectivePersonName.isEmpty
        ? null
        : _people
            .where((p) =>
                p.name.toLowerCase() == effectivePersonName.toLowerCase())
            .firstOrNull;
    final isReady = effectiveAmount != null &&
        effectiveAmount.paisa > 0 &&
        (effectiveIntent == NlpIntent.sharedExpense ||
            effectiveIntent == NlpIntent.expense ||
            matchedPerson != null);

    return Column(
      key: const ValueKey('quick_entry_form'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Describe the transaction in plain words, then review before saving.',
          style: TextStyle(fontSize: 13, color: t.textSecondary, height: 1.4),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _quickCtrl,
          textInputAction: TextInputAction.done,
          minLines: 2,
          maxLines: 3,
          onSubmitted: (_) => _reviewQuickEntry(),
          decoration: const InputDecoration(
            hintText: 'Gave Ali Rs 5,000 for dinner',
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton(
            onPressed: _parsing ? null : _reviewQuickEntry,
            child: Text(
              _parsing ? 'Reviewing…' : 'Review entry',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (_quickError != null) ...[
          const SizedBox(height: 10),
          Text(
            _quickError!,
            style: TextStyle(fontSize: 12, color: t.error),
          ),
        ],
        if (d != null) ...[
          const SizedBox(height: 18),
          Container(
            key: _draftKey,
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: t.cardBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: t.borderStandard, width: 0.9),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Review draft',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary,
                        ),
                      ),
                    ),
                    if (effectiveAmount != null)
                      Text(
                        effectiveAmount.formatted,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: t.primaryBlue,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _draftInfoRow(
                  t,
                  'Description',
                  (d.description?.trim().isNotEmpty == true)
                      ? d.description!.trim()
                      : d.rawText,
                ),
                const SizedBox(height: 8),
                _draftInfoRow(
                  t,
                  'Type',
                  switch (effectiveIntent) {
                    NlpIntent.gaveMoney => 'Gave money',
                    NlpIntent.gotMoney => 'Received payment',
                    NlpIntent.debtOwed => 'Borrowed',
                    NlpIntent.sharedExpense => 'Split bill',
                    NlpIntent.rentCollection => 'Rent payment',
                    NlpIntent.expense => 'Expense',
                    NlpIntent.ambiguous => 'Select type',
                  },
                ),
                const SizedBox(height: 8),
                _draftInfoRow(
                  t,
                  'Contact',
                  matchedPerson?.name ??
                      (effectivePersonName.isNotEmpty
                          ? '$effectivePersonName (not in contacts)'
                          : 'Not specified'),
                ),
                if (effectivePersonName.isNotEmpty && matchedPerson == null) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () =>
                        _addPersonInline(suggestedName: effectivePersonName),
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
                    label: Text('Add "$effectivePersonName" to contacts'),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    NlpIntent.gaveMoney,
                    NlpIntent.gotMoney,
                    NlpIntent.rentCollection,
                    NlpIntent.sharedExpense,
                    NlpIntent.expense,
                  ].map((intent) {
                    final selected = effectiveIntent == intent;
                    final label = switch (intent) {
                      NlpIntent.gaveMoney => 'Gave',
                      NlpIntent.gotMoney => 'Received',
                      NlpIntent.rentCollection => 'Rent',
                      NlpIntent.sharedExpense => 'Split',
                      _ => 'Expense',
                    };
                    return ChoiceChip(
                      label: Text(
                        label,
                        style: const TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          fontSize: 12,
                        ),
                      ),
                      selected: selected,
                      onSelected: (_) =>
                          setState(() => _draftIntent = intent),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, btnConstraints) {
                    final stackButtons = btnConstraints.maxWidth < 310;
                    final editBtn = OutlinedButton(
                      onPressed: _transferDraftToManual,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Edit manually', maxLines: 1),
                      ),
                    );
                    final saveBtn = FilledButton(
                      onPressed: isReady && !_saving ? _saveQuickDraft : null,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _saving ? 'Saving…' : 'Confirm & save',
                          maxLines: 1,
                        ),
                      ),
                    );
                    if (stackButtons) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          saveBtn,
                          const SizedBox(height: 8),
                          editBtn,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: editBtn),
                        const SizedBox(width: 10),
                        Expanded(child: saveBtn),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _draftInfoRow(UdharThemeTokens t, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 84,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: t.textMuted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: t.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? t.textPrimary : t.textSecondary,
          ),
        ),
      ),
    );
  }
}
