import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/budgeting/widgets/budget_progress_card.dart';
import 'package:udhar_book/features/budgeting/widgets/daily_burn_trend_chart.dart';
import 'package:udhar_book/features/budgeting/widgets/spending_donut_chart.dart';
import 'package:udhar_book/theme/app_animations.dart';
import 'package:udhar_book/theme/app_theme.dart';

Future<void> _loadPreviewFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    var any = false;
    for (final p in paths) {
      final f = File(p);
      if (f.existsSync()) {
        final b = await f.readAsBytes();
        loader.addFont(Future.value(ByteData.view(b.buffer)));
        any = true;
      }
    }
    if (any) await loader.load();
  }

  final manrope = ['assets/fonts/Manrope.ttf'];
  final segoe = [
    r'C:\Windows\Fonts\segoeuil.ttf',
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
  ];
  await load('Manrope', manrope);
  await load('Roboto', manrope.first.isNotEmpty && File(manrope.first).existsSync() ? manrope : segoe);
  await load('FlutterTest', segoe);
  final envFlutter = Platform.environment['FLUTTER_ROOT'];
  if (envFlutter != null && envFlutter.isNotEmpty) {
    await load('MaterialIcons', [
      '$envFlutter\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf',
    ]);
  }
}

void main() {
  final outDir = Platform.environment['MOTION_PREVIEW_FRAMES_DIR'];
  if (outDir == null || outDir.trim().isEmpty) {
    test('motion preview frame capture skipped (MOTION_PREVIEW_FRAMES_DIR unset)', () {});
    return;
  }

  testWidgets('render real Flutter motion preview sequence', (tester) async {
    await tester.runAsync(() async {
      await Directory(outDir).create(recursive: true);
      await _loadPreviewFonts();
    });

    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boundaryKey = GlobalKey();
    var frameIdx = 0;

    Future<void> captureFrame() async {
      final boundary = boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = boundary.toImageSync(pixelRatio: 2.0);
      final data = await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.png),
      );
      image.dispose();
      final name = 'frame_${frameIdx.toString().padLeft(4, '0')}.png';
      frameIdx++;
      await tester.runAsync(
        () => File('$outDir\\$name').writeAsBytes(data!.buffer.asUint8List(), flush: true),
      );
    }

    Future<void> recordFrames(int count, Duration step) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(step);
        await captureFrame();
      }
    }

    final sceneController = _PreviewSceneState();

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: _MotionPreviewApp(state: sceneController),
        ),
      ),
    );

    // 1. Dashboard entrance choreography + animated financial counters (~24 frames @ 40ms)
    await recordFrames(24, const Duration(milliseconds: 40));

    // 2. Balance privacy toggle ON -> OFF
    sceneController.setConcealed(true);
    await recordFrames(8, const Duration(milliseconds: 40));
    sceneController.setConcealed(false);
    await recordFrames(18, const Duration(milliseconds: 40));

    // 3. Interrupted balance update (Rs 124,500 -> Rs 89,250)
    sceneController.setBalance(8925050);
    await recordFrames(18, const Duration(milliseconds: 40));

    // 4. Liquid sliding selection indicator (Debts -> Bills -> Ledger -> Analytics)
    sceneController.setSection(1);
    await recordFrames(12, const Duration(milliseconds: 40));
    sceneController.setSection(2);
    await recordFrames(12, const Duration(milliseconds: 40));
    sceneController.setSection(3);
    await recordFrames(12, const Duration(milliseconds: 40));

    // 5. Analytics charts progressive reveal (Donut + Line + Budget progress bars)
    sceneController.setScene(1);
    await recordFrames(26, const Duration(milliseconds: 40));

    // 6. Transaction insertion & filter switch back on overview
    sceneController.setScene(0);
    sceneController.addRow();
    await recordFrames(18, const Duration(milliseconds: 40));

    // 7. Dialog scale + fade transition
    showAppDialog<void>(
      context: sceneController.dialogContext!,
      builder: (ctx) => AlertDialog(
        title: const Text('Motion Preview Dialog'),
        content: const Text('Smooth scale 0.97 -> 1.0 and fade entrance.'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
    await recordFrames(14, const Duration(milliseconds: 40));
    await tester.binding.handlePopRoute();
    await recordFrames(10, const Duration(milliseconds: 40));
  });
}

class _PreviewSceneState extends ChangeNotifier {
  int scene = 0;
  int section = 0;
  int balancePaisa = 12450075;
  bool concealed = false;
  int extraRows = 0;
  BuildContext? dialogContext;

  void setScene(int s) {
    scene = s;
    notifyListeners();
  }

  void setSection(int s) {
    section = s;
    notifyListeners();
  }

  void setBalance(int p) {
    balancePaisa = p;
    notifyListeners();
  }

  void setConcealed(bool v) {
    concealed = v;
    notifyListeners();
  }

  void addRow() {
    extraRows++;
    notifyListeners();
  }
}

class _MotionPreviewApp extends StatelessWidget {
  final _PreviewSceneState state;
  const _MotionPreviewApp({required this.state});

  @override
  Widget build(BuildContext context) {
    state.dialogContext = context;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: AppTheme.backgroundPrimary,
          body: SafeArea(
            child: PremiumPageTransition(
              selectedIndex: state.scene,
              child: state.scene == 0
                  ? _buildDashboardPreview()
                  : _buildChartsPreview(),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDashboardPreview() {
    final rows = [
      ('Dinner — Ali will return', '-Rs 4,500', AppTheme.payable),
      ('Ahmed paid back', '+Rs 8,000', AppTheme.receivable),
      ('October rent — Sara', '+Rs 35,000', AppTheme.receivable),
      if (state.extraRows > 0)
        ('New Grocery Split', '-Rs 2,450', AppTheme.payable),
    ];

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StaggeredEntrance(
            index: 0,
            child: Text(
              'UdharBook Motion Preview',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 14),
          AnimatedSection(
            index: 1,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: AppTheme.heroGradient,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppTheme.borderStandard),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Net Balance',
                    style: TextStyle(color: AppTheme.softHighlight, fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  AnimatedMoneyText(
                    money: Money.fromPaisa(state.balancePaisa),
                    concealed: state.concealed,
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 34,
                      fontWeight: FontWeight.w300,
                      letterSpacing: -1.0,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: AnimatedMoneyText(
                          money: Money.fromPaisa(4850000),
                          prefix: '+ ',
                          concealed: state.concealed,
                          style: const TextStyle(
                            color: AppTheme.receivable,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Expanded(
                        child: AnimatedMoneyText(
                          money: Money.fromPaisa(1925000),
                          prefix: '− ',
                          concealed: state.concealed,
                          style: const TextStyle(
                            color: AppTheme.payable,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: AppTheme.cardBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: AnimatedSelectionIndicator(
              selectedIndex: state.section,
              itemCount: 4,
              pillColor: AppTheme.interactiveBlue.withValues(alpha: 0.25),
              borderColor: AppTheme.interactiveBlue.withValues(alpha: 0.5),
              borderRadius: 12,
              children: const [
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Center(child: Text('Debts', style: TextStyle(fontSize: 12))),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Center(child: Text('Bills', style: TextStyle(fontSize: 12))),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Center(child: Text('Ledger', style: TextStyle(fontSize: 12))),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Center(child: Text('Charts', style: TextStyle(fontSize: 12))),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          for (var i = 0; i < rows.length; i++)
            AnimatedListEntry(
              index: i,
              baseDelay: const Duration(milliseconds: 280),
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: AppTheme.solidCard(radius: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(rows[i].$1, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13)),
                    Text(rows[i].$2, style: TextStyle(color: rows[i].$3, fontSize: 13, fontWeight: FontWeight.w500)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChartsPreview() {
    final points = List.generate(
      14,
      (i) => DailySpendPoint(
        day: i + 1,
        amount: Money.fromPaisa((i + 1) * 80000),
        cumulativeAmount: Money.fromPaisa(((i + 1) * (i + 2) ~/ 2) * 80000),
      ),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Analytics Motion Preview',
          style: TextStyle(color: AppTheme.textPrimary, fontSize: 20, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 14),
        SpendingDonutChart(
          categorySpending: {
            'Rent': Money.fromPaisa(3500000),
            'Groceries': Money.fromPaisa(1250000),
            'Utilities': Money.fromPaisa(820000),
            'Dining': Money.fromPaisa(480000),
          },
          totalSpent: Money.fromPaisa(6050000),
        ),
        const SizedBox(height: 14),
        DailyBurnTrendChart(
          dailyTrends: points,
          totalBudget: Money.fromPaisa(9000000),
          month: 12,
          year: 2026,
        ),
        const SizedBox(height: 14),
        BudgetProgressCard(
          utilization: BudgetUtilization(
            budget: CategoryBudget(
              id: 'b-1',
              category: 'Groceries',
              limitAmount: Money.fromPaisa(2000000),
              month: 12,
              year: 2026,
            ),
            spentAmount: Money.fromPaisa(1250000),
          ),
          onEdit: () {},
        ),
      ],
    );
  }
}
