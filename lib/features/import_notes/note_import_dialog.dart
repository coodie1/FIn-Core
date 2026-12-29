import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'image_picker.dart';
import 'note_import_models.dart';
import 'note_parser_engine.dart';
import 'screenshot_ocr_service.dart';

Future<void> showNoteImportDialog(
  BuildContext context, {
  required List<Person> people,
  required List<Workspace> workspaces,
  required String activeWorkspaceName,
  required VoidCallback onImportSuccess,
}) async {
  await showAppDialog(
    context: context,
    builder: (ctx) => _NoteImportDialogWidget(
      people: people,
      workspaces: workspaces,
      activeWorkspaceName: activeWorkspaceName,
      onImportSuccess: onImportSuccess,
    ),
  );
}

class _NoteImportDialogWidget extends StatefulWidget {
  const _NoteImportDialogWidget({
    required this.people,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.onImportSuccess,
  });

  final List<Person> people;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final VoidCallback onImportSuccess;

  @override
  State<_NoteImportDialogWidget> createState() =>
      _NoteImportDialogWidgetState();
}

class _NoteImportDialogWidgetState extends State<_NoteImportDialogWidget>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _textController = TextEditingController();
  final _parser = NoteParserEngine();
  final _ocrService = ScreenshotOcrService();

  List<ImportedNoteItem>? _extractedItems;
  bool _isScanning = false;
  String? _sourceLabel;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _parseText(String text, {String source = 'Pasted Notes'}) {
    if (text.trim().isEmpty) return;
    setState(() {
      _sourceLabel = source;
      _extractedItems = _parser.parseNotesText(
        text,
        existingPeople: widget.people,
      );
    });
  }

  Future<void> _scanUploadedScreenshot() async {
    setState(() => _isScanning = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await _ocrService.pickAndScanScreenshot();
      if (!mounted) return;
      if (result != null) {
        _textController.text = result.extractedText;
        _parseText(result.extractedText,
            source: 'Screenshot (${result.filename ?? 'Uploaded'})');
      }
    } on OcrUnavailableException catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Could not read text from the selected screenshot. Please paste your notes manually.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  Future<void> _commitImport() async {
    final itemsToImport =
        _extractedItems?.where((item) => item.isSelected && item.isResolved).toList() ??
            [];

    if (itemsToImport.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select and resolve at least one valid record to import.'),
        ),
      );
      return;
    }

    final personRepo = context.read<IPersonRepository>();
    final txRepo = context.read<ITransactionRepository>();
    final wsRepo = context.read<IWorkspaceRepository>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final workspaces = await wsRepo.getAll();
      final activeWsId = workspaces
          .where((w) => w.name == widget.activeWorkspaceName)
          .firstOrNull
          ?.id;

      // Cache updated contacts list
      final allPeople = List<Person>.from(await personRepo.getAll());
      int importedCount = 0;

      for (final item in itemsToImport) {
        Person? targetPerson;

        if (item.personName != null && item.personName!.trim().isNotEmpty) {
          final existing = allPeople.where((p) {
            if (item.matchedPersonId != null && p.id == item.matchedPersonId) {
              return true;
            }
            return p.name.trim().toLowerCase() ==
                item.personName!.trim().toLowerCase();
          }).firstOrNull;

          if (existing != null) {
            targetPerson = existing;
          } else {
            // Auto-create newly extracted contact
            targetPerson = Person(name: item.personName!.trim());
            await personRepo.save(targetPerson);
            allPeople.add(targetPerson);
          }
        }

        final transaction = LedgerTransaction(
          workspaceId: activeWsId,
          type: item.toTransactionType(),
          description: item.description.isNotEmpty
              ? item.description
              : (item.rawLine.isNotEmpty ? item.rawLine : 'Imported Note Entry'),
          amount: item.amount ?? Money.fromRupees(100),
          date: item.date ?? DateTime.now(),
          category: item.category,
          parties: targetPerson != null
              ? [
                  TransactionParty(
                    personId: targetPerson.id,
                    role: item.direction == ImportedItemDirection.received
                        ? PartyRole.payer
                        : PartyRole.participant,
                    amount: item.amount,
                  ),
                ]
              : const [],
        );

        await txRepo.save(transaction);
        importedCount++;
      }

      if (!mounted) return;
      navigator.pop();
      widget.onImportSuccess();

      messenger.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded,
                  color: AppTheme.brightEmerald, size: 18),
              const SizedBox(width: 10),
              Text(
                  'Successfully imported $importedCount records from $_sourceLabel!'),
            ],
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Failed to import records: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
        decoration: BoxDecoration(
          color: AppTheme.darkTeal,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppTheme.borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.55),
              blurRadius: 32,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            const Divider(height: 1, color: AppTheme.borderColor),
            Expanded(
              child: _extractedItems == null
                  ? _buildInputView()
                  : _buildReviewView(),
            ),
            const Divider(height: 1, color: AppTheme.borderColor),
            _buildFooterActions(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 16, 14),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppTheme.glassEmerald,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppTheme.emerald.withValues(alpha: 0.4),
              ),
            ),
            child: const Icon(
              Icons.document_scanner_rounded,
              color: AppTheme.brightEmerald,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Import from Keep & Notes',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Extract people, amounts, and debts with 1-tap clarification',
                  style: TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: AppTheme.mutedLight, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _buildInputView() {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.borderColor),
          ),
          child: TabBar(
            controller: _tabController,
            dividerColor: Colors.transparent,
            indicator: BoxDecoration(
              color: AppTheme.glassEmerald,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.brightEmerald.withValues(alpha: 0.5),
              ),
            ),
            labelColor: Colors.white,
            unselectedLabelColor: AppTheme.mutedLight,
            labelStyle:
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            tabs: const [
              Tab(
                icon: Icon(Icons.paste_rounded, size: 16),
                text: 'Paste Note Text',
              ),
              Tab(
                icon: Icon(Icons.image_search_rounded, size: 16),
                text: 'Scan Screenshot',
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildPasteTextView(),
              _buildScreenshotView(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPasteTextView() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kDebugMode) ...[
            Row(
              children: [
                const Text(
                  'Quick Sample Presets:',
                  style: TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                ),
                const Spacer(),
                ActionChip(
                  avatar: const Icon(Icons.note_alt_outlined,
                      size: 13, color: AppTheme.amber),
                  label: const Text('Google Keep Sample',
                      style: TextStyle(fontSize: 10, color: Colors.white)),
                  backgroundColor: AppTheme.surfaceCard,
                  side: const BorderSide(color: AppTheme.borderColor),
                  onPressed: () {
                    _textController.text = ScreenshotOcrService.sampleGoogleKeepText.trim();
                    _parseText(_textController.text, source: 'Google Keep');
                  },
                ),
                const SizedBox(width: 8),
                ActionChip(
                  avatar: const Icon(Icons.apple, size: 14, color: Colors.white),
                  label: const Text('Apple Notes Sample',
                      style: TextStyle(fontSize: 10, color: Colors.white)),
                  backgroundColor: AppTheme.surfaceCard,
                  side: const BorderSide(color: AppTheme.borderColor),
                  onPressed: () {
                    _textController.text = ScreenshotOcrService.sampleAppleNotesText.trim();
                    _parseText(_textController.text, source: 'Apple Notes');
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.borderColor),
              ),
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: _textController,
                maxLines: null,
                expands: true,
                style: const TextStyle(
                  fontSize: 13,
                  color: Colors.white,
                  fontFamily: 'monospace',
                  height: 1.4,
                ),
                decoration: const InputDecoration(
                  hintText:
                      'Paste your note here from Google Keep or Apple Notes…\n\nExamples:\n• Ali 5000 lunch\n• Bilal returned 3000\n• Kamran rent 25000\n• Usama 10001\n• Waqas: 1500 fuel\n• Owes me: Hamza 4k',
                  hintStyle: TextStyle(
                    fontSize: 12,
                    color: AppTheme.mutedLight,
                    fontFamily: 'sans-serif',
                  ),
                  border: InputBorder.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          AppScaleTap(
            onTap: () => _parseText(_textController.text),
            child: FilledButton.icon(
              onPressed: () => _parseText(_textController.text),
              icon: const Icon(Icons.auto_awesome_rounded, size: 16),
              label: const Text('Extract & Analyze Records'),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.emerald,
                foregroundColor: const Color(0xFF06101B),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildScreenshotView() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.glassEmerald,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppTheme.emerald.withValues(alpha: 0.3),
              ),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline_rounded,
                    color: AppTheme.brightEmerald, size: 18),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Upload a screenshot of your Google Keep note, Apple Note, or WhatsApp ledger. Our engine will read the items and extract amounts and contacts.',
                    style: TextStyle(
                        fontSize: 11, height: 1.4, color: AppTheme.mutedLight),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: AppTheme.darkTeal,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppTheme.borderColor),
                      ),
                      child: Icon(
                        _isScanning
                            ? Icons.hourglass_top_rounded
                            : Icons.add_photo_alternate_outlined,
                        size: 28,
                        color: AppTheme.brightEmerald,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _isScanning
                          ? 'Scanning screenshot via OCR engine…'
                          : 'Select Screenshot Image',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isImagePickerSupported
                          ? 'Supports PNG, JPG, and WebP screenshots'
                          : 'Screenshot upload is unavailable on this platform. Paste notes text in the Paste tab.',
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                    ),
                    const SizedBox(height: 18),
                    if (isImagePickerSupported)
                      AppScaleTap(
                        onTap: _isScanning ? () {} : _scanUploadedScreenshot,
                        child: FilledButton.icon(
                          onPressed:
                              _isScanning ? null : _scanUploadedScreenshot,
                          icon: const Icon(Icons.upload_file_rounded, size: 16),
                          label: const Text('Browse Screenshot File'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.emerald,
                            foregroundColor: const Color(0xFF06101B),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (kDebugMode) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Or test with demo screenshot:',
                    style: TextStyle(fontSize: 11, color: AppTheme.mutedLight)),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.preview_rounded, size: 14),
                  label: const Text('Google Keep Note OCR',
                      style: TextStyle(fontSize: 11)),
                  onPressed: () {
                    _parseText(ScreenshotOcrService.sampleGoogleKeepText.trim(),
                        source: 'Google Keep Screenshot');
                  },
                ),
                TextButton.icon(
                  icon: const Icon(Icons.preview_rounded, size: 14),
                  label: const Text('Apple Note OCR',
                      style: TextStyle(fontSize: 11)),
                  onPressed: () {
                    _parseText(ScreenshotOcrService.sampleAppleNotesText.trim(),
                        source: 'Apple Notes Screenshot');
                  },
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildReviewView() {
    final items = _extractedItems ?? [];
    final readyCount =
        items.where((item) => item.isSelected && item.isResolved).length;
    final needsChoiceCount = items
        .where((item) => item.isSelected && !item.isResolved)
        .length;

    return Column(
      children: [
        // Top status banner
        Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          color: AppTheme.surfaceCard,
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.glassEmerald,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppTheme.brightEmerald.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  '${items.length} Extracted',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.brightEmerald,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.emerald.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$readyCount Ready',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              if (needsChoiceCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.amber.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.amber.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    '$needsChoiceCount Needs Choice',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.amber,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              TextButton(
                onPressed: () {
                  setState(() => _extractedItems = null);
                },
                child: const Text('Back to Input',
                    style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ),
        // Scrollable item cards
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, idx) {
              return _buildItemCard(items[idx], idx);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildItemCard(ImportedNoteItem item, int index) {
    final isResolved = item.isResolved;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: !item.isSelected
              ? AppTheme.borderColor.withValues(alpha: 0.4)
              : (isResolved
                  ? AppTheme.emerald.withValues(alpha: 0.4)
                  : AppTheme.amber.withValues(alpha: 0.5)),
          width: isResolved ? 1.0 : 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                value: item.isSelected,
                activeColor: AppTheme.emerald,
                onChanged: (val) {
                  setState(() => item.isSelected = val ?? false);
                },
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.rawLine,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: item.isSelected ? Colors.white : AppTheme.mutedLight,
                        decoration: item.isSelected ? null : TextDecoration.lineThrough,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (item.personName != null) ...[
                          Icon(
                            item.matchedPersonId != null
                                ? Icons.verified_user_rounded
                                : Icons.person_outline_rounded,
                            size: 13,
                            color: item.matchedPersonId != null
                                ? AppTheme.brightEmerald
                                : AppTheme.mutedLight,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            item.personName!,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.brightEmerald,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (item.category != null) ...[
                          Text(
                            '• ${item.category}',
                            style: const TextStyle(
                                fontSize: 10, color: AppTheme.mutedLight),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (item.amount != null) ...[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: item.direction == ImportedItemDirection.received
                        ? AppTheme.emerald.withValues(alpha: 0.15)
                        : (item.direction == ImportedItemDirection.gave
                            ? AppTheme.amber.withValues(alpha: 0.15)
                            : AppTheme.surfaceCardLight),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: item.direction == ImportedItemDirection.received
                          ? AppTheme.brightEmerald.withValues(alpha: 0.3)
                          : (item.direction == ImportedItemDirection.gave
                              ? AppTheme.amber.withValues(alpha: 0.3)
                              : AppTheme.borderColor),
                    ),
                  ),
                  child: Text(
                    item.amount!.formatted,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: item.direction == ImportedItemDirection.received
                          ? AppTheme.brightEmerald
                          : (item.direction == ImportedItemDirection.gave
                              ? AppTheme.amber
                              : Colors.white),
                    ),
                  ),
                ),
              ],
            ],
          ),

          // Ambiguity resolution menus (designed so the user has to write LESS)
          if (item.isSelected) ...[
            // 1. Amount ambiguity / typo prompt (e.g. 10001)
            if (item.alternativeAmounts.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.amber.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.amber.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.help_outline_rounded,
                            size: 13, color: AppTheme.amber),
                        const SizedBox(width: 6),
                        Text(
                          item.ambiguityQuestion ?? 'Verify amount:',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.amber,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: item.alternativeAmounts.map((altAmount) {
                        final isChosen = item.amount?.paisa == altAmount.paisa;
                        return ChoiceChip(
                          label: Text(
                            altAmount.formatted,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight:
                                  isChosen ? FontWeight.w800 : FontWeight.w500,
                              color: isChosen ? Colors.white : AppTheme.mutedLight,
                            ),
                          ),
                          selected: isChosen,
                          selectedColor: AppTheme.amber,
                          backgroundColor: AppTheme.surfaceCard,
                          side: BorderSide(
                            color: isChosen
                                ? AppTheme.amber
                                : AppTheme.borderColor,
                          ),
                          onSelected: (_) {
                            setState(() {
                              item.amount = altAmount;
                            });
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ],

            // 2. Direction ambiguity prompt (Gave vs Received vs Expense)
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: item.direction == ImportedItemDirection.ambiguous
                    ? AppTheme.darkTeal.withValues(alpha: 0.8)
                    : AppTheme.surfaceCardLight.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: item.direction == ImportedItemDirection.ambiguous
                      ? AppTheme.amber.withValues(alpha: 0.3)
                      : AppTheme.borderColor,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        item.direction == ImportedItemDirection.ambiguous
                            ? Icons.error_outline_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 13,
                        color: item.direction == ImportedItemDirection.ambiguous
                            ? AppTheme.amber
                            : AppTheme.brightEmerald,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        item.direction == ImportedItemDirection.ambiguous
                            ? 'Who owes whom? Tap to clarify:'
                            : 'Direction resolved:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: item.direction == ImportedItemDirection.ambiguous
                              ? AppTheme.amber
                              : AppTheme.brightEmerald,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        AppScaleTap(
                          onTap: () {
                            setState(() => item.direction =
                                ImportedItemDirection.gave);
                          },
                          pressedScale: 0.94,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: item.direction == ImportedItemDirection.gave
                                  ? AppTheme.amber
                                  : AppTheme.surfaceCard,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: item.direction == ImportedItemDirection.gave
                                    ? AppTheme.amber
                                    : AppTheme.borderColor,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 13,
                                  color: item.direction ==
                                          ImportedItemDirection.gave
                                      ? Colors.white
                                      : AppTheme.amber,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  item.personName != null
                                      ? 'I Gave (${item.personName} owes me)'
                                      : 'I Gave (Owes me)',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: item.direction ==
                                            ImportedItemDirection.gave
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: item.direction ==
                                            ImportedItemDirection.gave
                                        ? Colors.white
                                        : AppTheme.mutedLight,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppScaleTap(
                          onTap: () {
                            setState(() => item.direction =
                                ImportedItemDirection.received);
                          },
                          pressedScale: 0.94,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: item.direction ==
                                      ImportedItemDirection.received
                                  ? AppTheme.emerald
                                  : AppTheme.surfaceCard,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: item.direction ==
                                        ImportedItemDirection.received
                                    ? AppTheme.brightEmerald
                                    : AppTheme.borderColor,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.arrow_downward_rounded,
                                  size: 13,
                                  color: item.direction ==
                                          ImportedItemDirection.received
                                      ? Colors.white
                                      : AppTheme.brightEmerald,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  item.personName != null
                                      ? 'I Received (Repayment from ${item.personName})'
                                      : 'I Received (Repayment)',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: item.direction ==
                                            ImportedItemDirection.received
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: item.direction ==
                                            ImportedItemDirection.received
                                        ? Colors.white
                                        : AppTheme.mutedLight,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppScaleTap(
                          onTap: () {
                            setState(() => item.direction =
                                ImportedItemDirection.expense);
                          },
                          pressedScale: 0.94,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: item.direction ==
                                      ImportedItemDirection.expense
                                  ? AppTheme.darkTeal
                                  : AppTheme.surfaceCard,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: item.direction ==
                                        ImportedItemDirection.expense
                                    ? AppTheme.brightEmerald
                                    : AppTheme.borderColor,
                              ),
                            ),
                            child: Text(
                              'General Expense',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: item.direction ==
                                        ImportedItemDirection.expense
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: item.direction ==
                                        ImportedItemDirection.expense
                                    ? Colors.white
                                    : AppTheme.mutedLight,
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
          ],
        ],
      ),
    );
  }

  Widget _buildFooterActions() {
    final items = _extractedItems;
    final readyCount =
        items?.where((item) => item.isSelected && item.isResolved).length ?? 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      child: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          const Spacer(),
          if (items != null) ...[
            AppScaleTap(
              onTap: readyCount > 0 ? _commitImport : () {},
              child: FilledButton.icon(
                onPressed: readyCount > 0 ? _commitImport : null,
                icon: const Icon(Icons.check_rounded, size: 16),
                label: Text(
                  readyCount > 0
                      ? 'Import $readyCount Record${readyCount > 1 ? 's' : ''}'
                      : 'Resolve Items to Import',
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: const Color(0xFF06101B),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
