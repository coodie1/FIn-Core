import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../features/nlp/draft_transaction.dart';
import '../../features/nlp/llm_gateway.dart';
import '../../features/nlp/multi_payer_split.dart';
import '../../features/nlp/rule_based_parser.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'shared_ui.dart';

enum RecordMoneyMode { manual, quick }

/// Stable widget keys for explicit, modal-scoped targeting in tests and QA.
abstract final class RecordMoneySheetKeys {
  static const Key manualAmountField = Key('record_money_manual_amount_field');
  static const Key manualDescField = Key('record_money_manual_desc_field');
  static const Key manualSaveButton = Key('record_money_manual_save_button');
  static const Key quickInputField = Key('record_money_quick_input_field');
  static const Key reviewEntryButton = Key('record_money_review_entry_button');
  static const Key confirmSaveButton = Key('record_money_confirm_save_button');
}

/// Unified "Record money" modal bottom sheet combining:
/// - **Manual entry**: streamlined fast-entry form (`Gave`/`Received` + other
///   types, large visual-focus amount input, searchable contact selector with
///   inline New contact, description, visible date & workspace context,
///   collapsible `More details`, and pinned Save button above keyboard).
/// - **Quick entry**: natural-language parsing using [RuleBasedParser] +
///   optional [ILlmGateway], explicit partial-name contact suggestions (never
///   silently binding ambiguous matches), single-transaction draft review, and
///   **full restored multi-payer split breakdown & persistence**.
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

  late RecordMoneyMode _mode;
  late List<Person> _people;

  // Manual entry state
  late final TextEditingController _amountCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _notesCtrl;
  late final TextEditingController _categoryCtrl;
  late TransactionType _selectedType;
  String? _selectedPersonId;
  String? _selectedWorkspaceId;
  DateTime _selectedDate = DateTime.now();
  bool _moreDetailsExpanded = false;

  // Quick entry state
  late final TextEditingController _quickCtrl;
  DraftTransaction? _draft;
  String? _draftPersonName;
  String? _explicitPersonId; // Set only when user confirms an existing contact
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

    if (widget.initialCategory != null &&
        widget.initialCategory!.trim().isNotEmpty) {
      _moreDetailsExpanded = true;
    }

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
        _explicitPersonId = null;
        _quickError =
            'Enter a short description, e.g. "Gave Ali Rs 5,000 for dinner".';
      });
      return;
    }

    final parsed = _parser.parse(text);
    final match = parsed.personName != null
        ? findContactSuggestions(parsed.personName!, _people)
        : (exactMatch: null, suggestions: const <Person>[]);

    setState(() {
      _quickError = null;
      _draft = parsed;
      _draftPersonName = parsed.personName;
      _explicitPersonId = match.exactMatch?.id;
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
        final sMatch = suggestion.personName != null
            ? findContactSuggestions(suggestion.personName!, _people)
            : (exactMatch: null, suggestions: const <Person>[]);
        setState(() {
          _draft = suggestion;
          _draftPersonName = suggestion.personName;
          _explicitPersonId = sMatch.exactMatch?.id;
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

  void _updateMultiSplit(MultiPayerSplit updated) {
    final current = _draft;
    if (current == null) return;
    setState(() {
      _draft = DraftTransaction(
        rawText: current.rawText,
        intent: current.intent,
        amount: updated.totalAmount,
        personName: current.personName,
        description: current.description,
        workspaceHint: current.workspaceHint,
        date: current.date,
        missingFields: current.missingFields,
        confidence: 0.95,
        multiPayerSplit: updated,
      );
    });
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
              final messenger = ScaffoldMessenger.of(context);
              try {
                await context.read<IPersonRepository>().save(person);
                if (dialogCtx.mounted) Navigator.pop(dialogCtx, person);
              } catch (e) {
                if (mounted) {
                  messenger.showSnackBar(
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
        _explicitPersonId = created.id;
        _quickError = null;
      });
    }
  }

  Future<void> _pickContactSearchable() async {
    final t = AppTheme.tokensOf(context);
    final searchCtrl = TextEditingController();
    final picked = await showModalBottomSheet<({String? personId, bool addNew})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (pickerCtx) => StatefulBuilder(
        builder: (ctx, setPicker) {
          final q = searchCtrl.text.trim().toLowerCase();
          final matches = _people
              .where((p) =>
                  q.isEmpty ||
                  p.name.toLowerCase().contains(q) ||
                  (p.phone ?? '').toLowerCase().contains(q))
              .toList();
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
              ),
              decoration: BoxDecoration(
                color: t.elevatedSurface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border.all(color: t.borderStandard),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Select contact',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: t.textPrimary,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => Navigator.pop(
                            pickerCtx,
                            (personId: null, addNew: true),
                          ),
                          icon: const Icon(Icons.add_rounded, size: 17),
                          label: const Text('New'),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TextField(
                      controller: searchCtrl,
                      onChanged: (_) => setPicker(() {}),
                      decoration: const InputDecoration(
                        hintText: 'Search contacts',
                        isDense: true,
                        prefixIcon: Icon(Icons.search_rounded, size: 19),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      children: [
                        ListTile(
                          leading: Icon(
                            Icons.person_off_outlined,
                            color: t.textMuted,
                            size: 20,
                          ),
                          title: Text(
                            'None / General',
                            style: TextStyle(color: t.textSecondary),
                          ),
                          trailing: _selectedPersonId == null
                              ? Icon(Icons.check_rounded, color: t.primaryBlue)
                              : null,
                          onTap: () => Navigator.pop(
                            pickerCtx,
                            (personId: null, addNew: false),
                          ),
                        ),
                        ...matches.map((p) {
                          final active = _selectedPersonId == p.id;
                          return ListTile(
                            leading: CircleAvatar(
                              radius: 17,
                              backgroundColor: t.inputBackground,
                              child: Text(
                                avatarInitials(p.name),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: t.lightBlue,
                                ),
                              ),
                            ),
                            title: Text(
                              p.name,
                              style: TextStyle(
                                color: t.textPrimary,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                            subtitle: p.phone != null && p.phone!.isNotEmpty
                                ? Text(
                                    p.phone!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: t.textMuted,
                                    ),
                                  )
                                : null,
                            trailing: active
                                ? Icon(
                                    Icons.check_rounded,
                                    color: t.primaryBlue,
                                  )
                                : null,
                            onTap: () => Navigator.pop(
                              pickerCtx,
                              (personId: p.id, addNew: false),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked == null || !mounted) return;
    if (picked.addNew) {
      await _addPersonInline();
    } else {
      setState(() => _selectedPersonId = picked.personId);
    }
  }

  Future<void> _saveManual() async {
    if (_saving) return;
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
    if (_saving) return;
    final d = _draft;
    if (d == null) return;
    if (d.multiPayerSplit != null) {
      final result = d.multiPayerSplit!.calculateSettlement();
      if (result != null) {
        await _saveMultiPayerSplit(result, d.multiPayerSplit!);
      }
      return;
    }

    final amount = _draftAmount ?? d.amount;
    final intent = _draftIntent ?? d.intent;
    if (amount == null || amount.paisa <= 0) {
      setState(() => _quickError = 'Enter or select an amount before saving.');
      return;
    }

    final matchedPerson = _explicitPersonId != null
        ? _people.where((p) => p.id == _explicitPersonId).firstOrNull
        : null;
    final needsPerson = intent == NlpIntent.gaveMoney ||
        intent == NlpIntent.gotMoney ||
        intent == NlpIntent.debtOwed ||
        intent == NlpIntent.rentCollection;

    if (needsPerson && matchedPerson == null) {
      final pName = (_draftPersonName ?? d.personName ?? '').trim();
      setState(() => _quickError = pName.isEmpty
          ? 'Choose a contact before saving.'
          : 'Confirm an existing contact or add "$pName" first.');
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
      TransactionType.debtReceived => PartyRole.payer,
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

  /// Restores full pre-8D.3 multi-payer split persistence:
  /// 1. Resolves or creates participant contacts.
  /// 2. Saves the authoritative [SharedExpense] with exact Largest Remainder shares.
  /// 3. Saves `debtGiven` [LedgerTransaction] records for every debtor owing You.
  Future<void> _saveMultiPayerSplit(
    MultiPayerSplitResult result,
    MultiPayerSplit split,
  ) async {
    final pRepo = context.read<IPersonRepository>();
    final tRepo = context.read<ITransactionRepository>();
    final expRepo = context.read<ISharedExpenseRepository>();

    final ws = widget.workspaces
            .where((w) => w.id == _selectedWorkspaceId)
            .firstOrNull ??
        widget.workspaces
            .where((w) => w.type == WorkspaceType.household)
            .firstOrNull ??
        widget.workspaces
            .where((w) => w.name == widget.activeWorkspaceName)
            .firstOrNull ??
        widget.workspaces.firstOrNull;

    setState(() {
      _saving = true;
      _quickError = null;
    });

    try {
      final participantMap = <String, Person>{};
      final unnamedPattern = RegExp(r'^Person \d+$');
      for (final p in result.participants.where((x) => !x.isSelf)) {
        final isUnnamedPlaceholder = unnamedPattern.hasMatch(p.name.trim());
        // Never silently merge unnamed placeholders (e.g. "Person 3") from
        // separate expenses onto an existing contact — keep each unresolved
        // placeholder isolated with its own persistent Person ID.
        Person? existing = isUnnamedPlaceholder
            ? null
            : _people
                .where((e) => e.name.toLowerCase() == p.name.toLowerCase())
                .firstOrNull;
        if (existing == null) {
          existing = Person(
            name: p.name,
            notes: isUnnamedPlaceholder
                ? 'Unnamed participant from "${split.title}"'
                : null,
          );
          await pRepo.save(existing);
          _people = [..._people, existing];
        }
        participantMap[p.name] = existing;
      }

      final participants = result.participants.map((p) {
        final personId = p.isSelf
            ? 'self-user'
            : (participantMap[p.name]?.id ?? 'unknown');
        return ExpenseParticipant(
          personId: personId,
          assignedShare: p.fairShare,
          actualContribution: p.amountPaid,
        );
      }).toList();

      final sharedExp = SharedExpense(
        workspaceId: ws?.id,
        description: split.title,
        totalAmount: split.totalAmount,
        splitMethod: SplitMethod.equal,
        participants: participants,
      );
      await expRepo.save(sharedExp);

      final debtors = <String>[];
      for (final p in result.participants.where((x) => !x.isSelf && x.owes)) {
        final person = participantMap[p.name]!;
        debtors.add(p.name);
        final tx = LedgerTransaction(
          workspaceId: ws?.id,
          type: TransactionType.debtGiven,
          description: '${split.title} share (paid ${p.amountPaid.formatted})',
          amount: p.absoluteDifference,
          parties: [
            TransactionParty(
              personId: person.id,
              role: PartyRole.recipient,
              amount: p.absoluteDifference,
            ),
          ],
        );
        await tRepo.save(tx);
      }

      if (!mounted) return;
      widget.onSaved?.call();
      final msg = debtors.isEmpty
          ? 'Shared ${split.title} saved.'
          : 'Shared ${split.title} saved. Balances recorded for ${debtors.join(', ')}.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _quickError = 'Could not save split: $e';
      });
    }
  }

  void _transferDraftToManual() {
    final d = _draft;
    if (d == null) return;
    final amount = d.multiPayerSplit?.totalAmount ?? _draftAmount ?? d.amount;
    if (amount != null && amount.paisa > 0) {
      _amountCtrl.text = (amount.paisa / 100).toStringAsFixed(
        amount.paisa % 100 == 0 ? 0 : 2,
      );
    }
    final descText = d.multiPayerSplit != null
        ? d.multiPayerSplit!.title
        : (d.description ?? d.rawText).trim();
    if (descText.isNotEmpty) {
      _descCtrl.text = descText;
    }
    if (d.multiPayerSplit != null) {
      _selectedType = TransactionType.sharedExpense;
      final summary = d.multiPayerSplit!.contributions.entries
          .map((e) => '${e.key}: ${e.value.formatted}')
          .join(', ');
      if (summary.isNotEmpty) {
        _notesCtrl.text = 'Split contributions — $summary';
        _moreDetailsExpanded = true;
      }
    } else {
      if (_explicitPersonId != null) {
        _selectedPersonId = _explicitPersonId;
      }
      _selectedType = switch (_draftIntent ?? d.intent) {
        NlpIntent.gotMoney => TransactionType.repaymentReceived,
        NlpIntent.debtOwed => TransactionType.debtReceived,
        NlpIntent.sharedExpense => TransactionType.sharedExpense,
        NlpIntent.rentCollection => TransactionType.rentPayment,
        NlpIntent.expense => TransactionType.expense,
        NlpIntent.gaveMoney || NlpIntent.ambiguous => TransactionType.debtGiven,
      };
    }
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

  String _formatDateLabel(DateTime d) {
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return 'Today';
    }
    return '${d.day}/${d.month}/${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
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
                padding: const EdgeInsets.fromLTRB(20, 2, 12, 8),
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
              // Mode toggle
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
              const SizedBox(height: 12),
              // Scrollable form body (avoid AnimatedSize with Duration.zero to prevent layout assertion)
              Flexible(
                child: Builder(
                  builder: (context) {
                    final body = SingleChildScrollView(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                      child: AnimatedStateSwitcher(
                        child: _mode == RecordMoneyMode.manual
                            ? _buildManualForm(t)
                            : _buildQuickForm(t),
                      ),
                    );
                    if (AppMotion.isReducedMotion(context)) {
                      return body;
                    }
                    return AnimatedSize(
                      duration: AppDurations.small,
                      curve: AppCurves.enter,
                      alignment: Alignment.topCenter,
                      child: body,
                    );
                  },
                ),
              ),
              // Persistent bottom action bar for Manual entry (pinned above keyboard)
              if (_mode == RecordMoneyMode.manual)
                Container(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    10,
                    20,
                    safeBottom > 0 ? safeBottom + 8 : 14,
                  ),
                  decoration: BoxDecoration(
                    color: t.elevatedSurface,
                    border: Border(
                      top: BorderSide(color: t.borderSubtle, width: 0.8),
                    ),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      key: RecordMoneySheetKeys.manualSaveButton,
                      onPressed: _saving ? null : _saveManual,
                      child: Text(
                        _saving ? 'Saving…' : 'Save entry',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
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
    final isGave = _selectedType == TransactionType.debtGiven;
    final isReceived = _selectedType == TransactionType.repaymentReceived;
    final selectedPerson = _selectedPersonId != null
        ? _people.where((p) => p.id == _selectedPersonId).firstOrNull
        : null;
    final selectedWsName = _selectedWorkspaceId != null
        ? widget.workspaces
                .where((w) => w.id == _selectedWorkspaceId)
                .firstOrNull
                ?.name ??
            'Default'
        : 'Default';

    final allTypes = [
      (TransactionType.debtGiven, 'Gave money'),
      (TransactionType.repaymentReceived, 'Received payment'),
      (TransactionType.debtReceived, 'Borrowed'),
      (TransactionType.repaymentGiven, 'Paid back'),
      (TransactionType.sharedExpense, 'Split bill'),
      (TransactionType.rentPayment, 'Rent payment'),
      (TransactionType.expense, 'Expense'),
      (TransactionType.income, 'Income'),
    ];

    return Column(
      key: const ValueKey('manual_entry_form'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Compact Gave / Received quick toggle + Other type link
        Row(
          children: [
            Expanded(
              child: _DirectionPill(
                label: 'Gave',
                icon: Icons.north_east_rounded,
                selected: isGave,
                accent: t.payable,
                onTap: () => setState(
                  () => _selectedType = TransactionType.debtGiven,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _DirectionPill(
                label: 'Received',
                icon: Icons.south_west_rounded,
                selected: isReceived,
                accent: t.receivable,
                onTap: () => setState(
                  () => _selectedType = TransactionType.repaymentReceived,
                ),
              ),
            ),
            const SizedBox(width: 8),
            PopupMenuButton<TransactionType>(
              tooltip: 'Other transaction types',
              color: t.elevatedSurface,
              onSelected: (type) => setState(() => _selectedType = type),
              itemBuilder: (_) => allTypes
                  .map(
                    (e) => PopupMenuItem(
                      value: e.$1,
                      child: Row(
                        children: [
                          Icon(
                            _selectedType == e.$1
                                ? Icons.check_rounded
                                : Icons.circle_outlined,
                            size: 15,
                            color: _selectedType == e.$1
                                ? t.primaryBlue
                                : t.textMuted,
                          ),
                          const SizedBox(width: 10),
                          Text(e.$2),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: (!isGave && !isReceived)
                      ? t.interactiveBlue.withValues(alpha: 0.16)
                      : t.inputBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: (!isGave && !isReceived)
                        ? t.primaryBlue.withValues(alpha: 0.45)
                        : t.borderSubtle,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      (!isGave && !isReceived)
                          ? TransactionActivityRow.friendlyType(_selectedType)
                          : 'More',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: (!isGave && !isReceived)
                            ? t.lightBlue
                            : t.textSecondary,
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: t.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Large visual-focus Amount input
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: t.inputBackground,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: t.borderStandard),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                'Rs',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w500,
                  color: t.textMuted,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: RecordMoneySheetKeys.manualAmountField,
                  controller: _amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w400,
                    letterSpacing: -0.8,
                    color: t.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  decoration: InputDecoration(
                    hintText: '0',
                    hintStyle: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w300,
                      color: t.textDisabled,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    filled: false,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Searchable Contact picker
        InkWell(
          onTap: _pickContactSearchable,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: t.inputBackground,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: t.borderSubtle),
            ),
            child: Row(
              children: [
                if (selectedPerson != null)
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: t.interactiveBlue.withValues(alpha: 0.16),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      avatarInitials(selectedPerson.name),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: t.lightBlue,
                      ),
                    ),
                  )
                else
                  Icon(
                    Icons.person_outline_rounded,
                    size: 20,
                    color: t.textMuted,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    selectedPerson?.name ??
                        (_people.isEmpty
                            ? 'Add or select contact'
                            : 'Select contact'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selectedPerson != null
                          ? FontWeight.w500
                          : FontWeight.w400,
                      color: selectedPerson != null
                          ? t.textPrimary
                          : t.textMuted,
                    ),
                  ),
                ),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: t.textMuted,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Description
        TextField(
          key: RecordMoneySheetKeys.manualDescField,
          controller: _descCtrl,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'What is this for? (e.g. Dinner, Rent)',
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),

        // Visible Date & Workspace context row + expandable More details
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _ContextChip(
              icon: Icons.calendar_today_outlined,
              label: _formatDateLabel(_selectedDate),
              onTap: _pickDate,
            ),
            _ContextChip(
              icon: Icons.layers_outlined,
              label: selectedWsName,
              onTap: () => setState(
                () => _moreDetailsExpanded = !_moreDetailsExpanded,
              ),
            ),
            _ContextChip(
              icon: _moreDetailsExpanded
                  ? Icons.expand_less_rounded
                  : Icons.tune_rounded,
              label: _moreDetailsExpanded ? 'Fewer details' : 'More details',
              onTap: () => setState(
                () => _moreDetailsExpanded = !_moreDetailsExpanded,
              ),
            ),
          ],
        ),

        // Collapsible optional details
        if (_moreDetailsExpanded) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _categoryCtrl,
            decoration: const InputDecoration(
              labelText: 'Category (optional)',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _notesCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Notes (optional)',
              isDense: true,
            ),
          ),
          if (widget.workspaces.isNotEmpty) ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              initialValue: _selectedWorkspaceId,
              dropdownColor: t.elevatedSurface,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Workspace',
                isDense: true,
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Default / General'),
                ),
                ...widget.workspaces.map(
                  (w) => DropdownMenuItem<String?>(
                    value: w.id,
                    child: Text(w.name, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _selectedWorkspaceId = v),
            ),
          ],
        ],

        if (_manualError != null) ...[
          const SizedBox(height: 10),
          Text(
            _manualError!,
            style: TextStyle(fontSize: 12, color: t.error),
          ),
        ],
      ],
    );
  }

  Widget _buildQuickForm(UdharThemeTokens t) {
    final d = _draft;

    return Column(
      key: const ValueKey('quick_entry_form'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: RecordMoneySheetKeys.quickInputField,
          controller: _quickCtrl,
          textInputAction: TextInputAction.done,
          minLines: 2,
          maxLines: 3,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _reviewQuickEntry(),
          decoration: InputDecoration(
            hintText: 'Gave Ali Rs 5,000 for dinner',
            helperText: _quickCtrl.text.trim().isEmpty
                ? 'e.g. Dinner 6000, I paid 4000, Ali paid 2000, 3 people'
                : null,
            helperMaxLines: 2,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton(
            key: RecordMoneySheetKeys.reviewEntryButton,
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
        if (d != null && d.multiPayerSplit != null) ...[
          const SizedBox(height: 16),
          _buildMultiPayerReviewCard(t, d.multiPayerSplit!),
        ] else if (d != null) ...[
          const SizedBox(height: 16),
          _buildSingleDraftReviewCard(t, d),
        ],
      ],
    );
  }

  Widget _buildSingleDraftReviewCard(
    UdharThemeTokens t,
    DraftTransaction d,
  ) {
    final effectiveAmount = _draftAmount ?? d.amount;
    final effectivePersonName =
        (_draftPersonName ?? d.personName ?? '').trim();
    final effectiveIntent = _draftIntent ?? d.intent;

    final matchInfo = effectivePersonName.isNotEmpty
        ? findContactSuggestions(effectivePersonName, _people)
        : (exactMatch: null, suggestions: const <Person>[]);

    final confirmedPerson = _explicitPersonId != null
        ? _people.where((p) => p.id == _explicitPersonId).firstOrNull
        : null;

    final needsPerson = effectiveIntent == NlpIntent.gaveMoney ||
        effectiveIntent == NlpIntent.gotMoney ||
        effectiveIntent == NlpIntent.debtOwed ||
        effectiveIntent == NlpIntent.rentCollection;

    final isReady = effectiveAmount != null &&
        effectiveAmount.paisa > 0 &&
        (!needsPerson || confirmedPerson != null);

    final wsLabel = _selectedWorkspaceId != null
        ? widget.workspaces
                .where((w) => w.id == _selectedWorkspaceId)
                .firstOrNull
                ?.name ??
            'Default'
        : 'Default';

    return Container(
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
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: t.primaryBlue,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _draftRow(
            t,
            'Description',
            (d.description?.trim().isNotEmpty == true)
                ? d.description!.trim()
                : d.rawText,
          ),
          const SizedBox(height: 8),
          _draftRow(
            t,
            'Contact',
            confirmedPerson?.name ??
                (effectivePersonName.isNotEmpty
                    ? (matchInfo.suggestions.isNotEmpty
                        ? 'Select match for "$effectivePersonName"'
                        : '$effectivePersonName (not in contacts)')
                    : 'Not specified'),
          ),
          const SizedBox(height: 8),
          _draftRow(t, 'Workspace', wsLabel),

          // Explicit partial-name contact suggestions (never silently auto-bound!)
          if (confirmedPerson == null &&
              effectivePersonName.isNotEmpty &&
              matchInfo.suggestions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Did you mean:',
              style: TextStyle(fontSize: 11.5, color: t.textSecondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ...matchInfo.suggestions.map(
                  (person) => ActionChip(
                    avatar: CircleAvatar(
                      radius: 10,
                      backgroundColor: t.inputBackground,
                      child: Text(
                        avatarInitials(person.name),
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          color: t.lightBlue,
                        ),
                      ),
                    ),
                    label: Text(
                      person.name,
                      style: const TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontSize: 12,
                      ),
                    ),
                    onPressed: () => setState(() {
                      _explicitPersonId = person.id;
                      _draftPersonName = person.name;
                      _quickError = null;
                    }),
                  ),
                ),
                ActionChip(
                  avatar: const Icon(Icons.person_add_alt_1_outlined, size: 15),
                  label: Text(
                    'Add "$effectivePersonName"',
                    style: const TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 12,
                    ),
                  ),
                  onPressed: () =>
                      _addPersonInline(suggestedName: effectivePersonName),
                ),
              ],
            ),
          ] else if (confirmedPerson == null &&
              effectivePersonName.isNotEmpty) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () =>
                  _addPersonInline(suggestedName: effectivePersonName),
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
              label: Text('Add "$effectivePersonName" to contacts'),
            ),
          ],

          const SizedBox(height: 12),
          // Responsive clean dropdown selector (no awkward orphaned Expense chip)
          DropdownButtonFormField<NlpIntent>(
            initialValue: [
              NlpIntent.gaveMoney,
              NlpIntent.gotMoney,
              NlpIntent.debtOwed,
              NlpIntent.rentCollection,
              NlpIntent.sharedExpense,
              NlpIntent.expense,
            ].contains(effectiveIntent)
                ? effectiveIntent
                : NlpIntent.gaveMoney,
            dropdownColor: t.elevatedSurface,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Transaction type',
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(
                value: NlpIntent.gaveMoney,
                child: Text('Gave money'),
              ),
              DropdownMenuItem(
                value: NlpIntent.gotMoney,
                child: Text('Received payment'),
              ),
              DropdownMenuItem(
                value: NlpIntent.debtOwed,
                child: Text('Borrowed'),
              ),
              DropdownMenuItem(
                value: NlpIntent.rentCollection,
                child: Text('Rent payment'),
              ),
              DropdownMenuItem(
                value: NlpIntent.sharedExpense,
                child: Text('Split bill'),
              ),
              DropdownMenuItem(
                value: NlpIntent.expense,
                child: Text('Personal expense'),
              ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _draftIntent = v);
            },
          ),
          const SizedBox(height: 14),
          _buildDraftActions(isReady: isReady),
        ],
      ),
    );
  }

  /// Restored multi-payer split breakdown card with exact integer-paisa
  /// Largest Remainder shares, participant count controls, gap assignment,
  /// and transfer instructions.
  Widget _buildMultiPayerReviewCard(
    UdharThemeTokens t,
    MultiPayerSplit split,
  ) {
    final result = split.calculateSettlement();
    final remainingGap = split.remainingUnaccounted;

    return Container(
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Split breakdown · ${split.title}',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                    Text(
                      'Total paid: ${split.totalPaid.formatted} of ${split.totalAmount.formatted}',
                      style: TextStyle(fontSize: 12, color: t.textMuted),
                    ),
                  ],
                ),
              ),
              Text(
                split.totalAmount.formatted,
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

          // Contributions summary
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: split.contributions.entries.map((e) {
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: t.inputBackground,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${e.key}: ${e.value.formatted}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: e.key == 'You' ? t.lightBlue : t.textPrimary,
                  ),
                ),
              );
            }).toList(),
          ),

          if (remainingGap.paisa > 0) ...[
            const SizedBox(height: 10),
            Text(
              'Unaccounted: ${remainingGap.formatted} — assign who covered it:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: t.warning,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ActionChip(
                  label: Text(
                    'You (+${remainingGap.formatted})',
                    style: const TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 11.5,
                    ),
                  ),
                  onPressed: () {
                    final next = Map<String, Money>.from(split.contributions);
                    next['You'] = (next['You'] ?? Money.fromPaisa(0)) +
                        remainingGap;
                    _updateMultiSplit(split.copyWith(contributions: next));
                  },
                ),
                ...split.contributions.keys
                    .where((k) => k != 'You')
                    .take(3)
                    .map(
                      (name) => ActionChip(
                        label: Text(
                          '$name (+${remainingGap.formatted})',
                          style: const TextStyle(
                            fontFamily: AppTheme.fontFamily,
                            fontSize: 11.5,
                          ),
                        ),
                        onPressed: () {
                          final next =
                              Map<String, Money>.from(split.contributions);
                          next[name] = (next[name] ?? Money.fromPaisa(0)) +
                              remainingGap;
                          _updateMultiSplit(
                            split.copyWith(contributions: next),
                          );
                        },
                      ),
                    ),
              ],
            ),
          ],

          const SizedBox(height: 12),
          Text(
            'People sharing',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [2, 3, 4, 5, 6].map((count) {
              return ChoiceChip(
                label: Text(
                  '$count',
                  style: const TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontSize: 12,
                  ),
                ),
                selected: split.participantCount == count,
                showCheckmark: false,
                onSelected: (selected) {
                  if (selected) {
                    _updateMultiSplit(split.copyWith(participantCount: count));
                  }
                },
              );
            }).toList(),
          ),

          if (result != null) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: t.borderSubtle),
            const SizedBox(height: 12),
            ...result.participants.map(
              (p) {
                final isPlaceholder =
                    RegExp(r'^Person \d+$').hasMatch(p.name.trim());
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          isPlaceholder
                              ? '${p.name} (unnamed)'
                              : p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: isPlaceholder ? t.warning : t.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        'Share ${p.fairShare.formatted}',
                        style: TextStyle(fontSize: 11.5, color: t.textMuted),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        p.isSettled
                            ? 'Even'
                            : '${p.isOwed ? '+' : '−'}${p.absoluteDifference.formatted}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: p.isOwed
                              ? t.receivable
                              : p.owes
                                  ? t.payable
                                  : t.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (result.transferInstructions.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...result.transferInstructions.map(
                (line) => Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    '• $line',
                    style: TextStyle(fontSize: 12, color: t.lightBlue),
                  ),
                ),
              ),
            ],
          ],

          const SizedBox(height: 14),
          _buildDraftActions(isReady: result != null),
        ],
      ),
    );
  }

  Widget _buildDraftActions({required bool isReady}) {
    return LayoutBuilder(
      builder: (context, btnConstraints) {
        final stackButtons = btnConstraints.maxWidth < 290;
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
          key: RecordMoneySheetKeys.confirmSaveButton,
          onPressed: isReady && !_saving ? _saveQuickDraft : null,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(_saving ? 'Saving…' : 'Confirm & save', maxLines: 1),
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
    );
  }

  Widget _draftRow(UdharThemeTokens t, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 84,
          child: Text(label, style: TextStyle(fontSize: 12, color: t.textMuted)),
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

class _DirectionPill extends StatelessWidget {
  const _DirectionPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.16) : t.inputBackground,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accent.withValues(alpha: 0.5) : t.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: selected ? accent : t.textMuted),
            const SizedBox(width: 5),
            Flexible(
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
          ],
        ),
      ),
    );
  }
}

class _ContextChip extends StatelessWidget {
  const _ContextChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: t.inputBackground,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: t.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: t.textMuted),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: t.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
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
        height: 38,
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
