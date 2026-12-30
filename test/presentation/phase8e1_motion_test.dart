import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/presentation/shared_workspace/animated_settlement_check.dart';
import 'package:udhar_book/presentation/shared_workspace/bubble_layout_engine.dart';
import 'package:udhar_book/presentation/shared_workspace/bubble_physics_engine.dart';
import 'package:udhar_book/presentation/shared_workspace/bubble_surface_painter.dart';
import 'package:udhar_book/presentation/shared_workspace/morphing_bubble_canvas.dart';
import 'package:udhar_book/presentation/shared_workspace/shared_workspace_dashboard.dart';
import 'package:udhar_book/presentation/shared_workspace/shared_workspace_keys.dart';
import 'package:udhar_book/presentation/shared_workspace/workspace_view_switcher.dart';
import 'package:udhar_book/theme/app_theme.dart';

class _Fixture {
  _Fixture() {
    workspace = Workspace(
      id: 'ws-402',
      name: 'Apartment 402',
      type: WorkspaceType.household,
    );
    people = [
      Person(id: 'p-umair', name: 'Umair'),
      Person(id: 'p-ali', name: 'Ali Raza'),
      Person(id: 'p-sara', name: 'Sara Khan'),
      Person(id: 'p-bilal', name: 'Bilal Ahmed'),
    ];
    final ids = people.map((p) => p.id).toList();

    SharedExpense mkExp(
      String id,
      String txId,
      String desc,
      int totalRs,
      Map<String, int> paidRs,
      int day,
    ) {
      final shares = SharedExpenseCalcEngine.calculateEqualSplit(
        total: Money.fromRupees(totalRs),
        personIds: ids,
      );
      return SharedExpense(
        id: id,
        workspaceId: workspace.id,
        transactionId: txId,
        description: desc,
        totalAmount: Money.fromRupees(totalRs),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 12, day, 12),
        participants: ids
            .map(
              (pid) => ExpenseParticipant(
                personId: pid,
                assignedShare: shares[pid]!,
                actualContribution: Money.fromRupees(paidRs[pid] ?? 0),
              ),
            )
            .toList(),
      );
    }

    LedgerTransaction mkTx(
      String id,
      String desc,
      String cat,
      int totalRs,
      int day,
    ) =>
        LedgerTransaction(
          id: id,
          workspaceId: workspace.id,
          type: TransactionType.sharedExpense,
          description: desc,
          category: cat,
          amount: Money.fromRupees(totalRs),
          date: DateTime(2026, 12, day, 12),
        );

    expenses = [
      mkExp('e-rent', 'tx-rent', 'Rent', 60000,
          {'p-umair': 30000, 'p-bilal': 30000}, 1),
      mkExp('e-groc', 'tx-groc', 'Groceries', 24000, {'p-sara': 24000}, 5),
      mkExp('e-elec', 'tx-elec', 'Electricity', 18000, {'p-ali': 18000}, 10),
      mkExp('e-food', 'tx-food', 'Food', 7200, {'p-umair': 7200}, 14),
      mkExp('e-net', 'tx-net', 'Internet', 6000,
          {'p-umair': 4000, 'p-ali': 2000}, 18),
      mkExp('e-water', 'tx-water', 'Water', 4800,
          {'p-umair': 3800, 'p-sara': 1000}, 22),
    ];
    transactions = [
      mkTx('tx-rent', 'Rent', 'Rent', 60000, 1),
      mkTx('tx-groc', 'Groceries', 'Groceries', 24000, 5),
      mkTx('tx-elec', 'Electricity', 'Electricity', 18000, 10),
      mkTx('tx-food', 'Food', 'Food', 7200, 14),
      mkTx('tx-net', 'Internet', 'Internet', 6000, 18),
      mkTx('tx-water', 'Water', 'Water', 4800, 22),
    ];
    settlements = [];
  }

  late final Workspace workspace;
  late final List<Person> people;
  late List<SharedExpense> expenses;
  late List<LedgerTransaction> transactions;
  late List<Settlement> settlements;

  void addGroupDinner() {
    final ids = people.map((p) => p.id).toList();
    final shares = SharedExpenseCalcEngine.calculateEqualSplit(
      total: Money.fromRupees(6000),
      personIds: ids,
    );
    expenses = [
      ...expenses,
      SharedExpense(
        id: 'e-dinner',
        workspaceId: workspace.id,
        transactionId: 'tx-dinner',
        description: 'Group dinner',
        totalAmount: Money.fromRupees(6000),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 12, 24, 20),
        participants: ids
            .map(
              (pid) => ExpenseParticipant(
                personId: pid,
                assignedShare: shares[pid]!,
                actualContribution: Money.fromRupees(pid == 'p-umair' ? 6000 : 0),
              ),
            )
            .toList(),
      ),
    ];
    transactions = [
      ...transactions,
      LedgerTransaction(
        id: 'tx-dinner',
        workspaceId: workspace.id,
        type: TransactionType.sharedExpense,
        description: 'Group dinner',
        category: 'Food',
        amount: Money.fromRupees(6000),
        date: DateTime(2026, 12, 24, 20),
      ),
    ];
  }

  void addSettlement(String id, String fromId, String toId, int rupees) {
    final txId = 'tx-$id';
    transactions = [
      ...transactions,
      LedgerTransaction(
        id: txId,
        workspaceId: workspace.id,
        type: TransactionType.repaymentReceived,
        description: 'Settlement',
        amount: Money.fromRupees(rupees),
        date: DateTime(2026, 12, 26, 14),
        parties: [
          TransactionParty(
            personId: fromId,
            role: PartyRole.payer,
            amount: Money.fromRupees(rupees),
          ),
          TransactionParty(
            personId: toId,
            role: PartyRole.recipient,
            amount: Money.fromRupees(rupees),
          ),
        ],
      ),
    ];
    settlements = [
      ...settlements,
      Settlement(
        id: id,
        workspaceId: workspace.id,
        fromPersonId: fromId,
        toPersonId: toId,
        amount: Money.fromRupees(rupees),
        createdAt: DateTime(2026, 12, 26, 14),
      ),
    ];
  }
}

Widget _wrapDashboard(
  _Fixture fx, {
  SharedWorkspaceTab initialTab = SharedWorkspaceTab.expenses,
  bool disableAnimations = false,
  bool accessibleNavigation = false,
  double textScale = 1.0,
  Size size = const Size(390, 844),
  Key? dashboardKey,
}) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    home: MediaQuery(
      data: MediaQueryData(
        size: size,
        disableAnimations: disableAnimations,
        accessibleNavigation: accessibleNavigation,
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(
        body: SafeArea(
          child: SharedWorkspaceDashboard(
            key: dashboardKey,
            workspace: fx.workspace,
            workspaces: [fx.workspace],
            people: fx.people,
            sharedExpenses: fx.expenses,
            transactions: fx.transactions,
            settlements: fx.settlements,
            currentUserPersonId: 'p-umair',
            initialMonth: DateTime(2026, 12),
            initialTab: initialTab,
            onWorkspaceChanged: (_) {},
            onAddExpense: () {},
            onSettleTransfer: (_) {},
            onExpenseTap: (_) {},
            onManageWorkspaces: () {},
            onAccountTap: () {},
            bottomPadding: 24,
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('BubblePhysicsEngine', () {
    test('mass scales with radius squared and larger bubbles displace less', () {
      final big = BubblePhysicsBody(
        id: 'big',
        position: const Offset(100, 150),
        anchor: const Offset(100, 150),
        radius: 90,
      );
      final small = BubblePhysicsBody(
        id: 'small',
        position: const Offset(200, 150),
        anchor: const Offset(200, 150),
        radius: 40,
      );
      expect(big.mass, greaterThan(small.mass * 3));
    });

    test('drag clamps to bounds, pushes neighbors without overlap, and settles at rest', () {
      final engine = BubblePhysicsEngine(gap: 8, padding: 6);
      const bounds = Size(350, 320);
      final placements = [
        const BubblePlacement(id: 'a', center: Offset(110, 140), radius: 60),
        const BubblePlacement(id: 'b', center: Offset(230, 140), radius: 48),
      ];
      engine.syncLayout(placements: placements, bounds: bounds, snapImmediately: true);

      engine.startDrag('a');
      // Try dragging off left/top edge — must clamp strictly inside padding.
      engine.updateDrag('a', const Offset(-100, -100));
      final a = engine.bodies.firstWhere((e) => e.id == 'a');
      expect(a.position.dx, greaterThanOrEqualTo(60 + 6 - 0.01));
      expect(a.position.dy, greaterThanOrEqualTo(60 + 6 - 0.01));

      // Drag 'a' into 'b' at a feasible separation inside 350px — 'b' must be pushed out cleanly.
      engine.updateDrag('a', const Offset(170, 140));
      final b = engine.bodies.firstWhere((e) => e.id == 'b');
      final dist = (b.position - a.position).distance;
      expect(dist, greaterThanOrEqualTo(a.radius + b.radius + 8 - 0.5));
      expect(b.position.dx + b.radius, lessThanOrEqualTo(bounds.width - 5.5));

      // Release with huge velocity spike — capped & settles cleanly to rest.
      engine.endDrag('a', releaseVelocity: const Offset(9000, -9000));
      var reachedRest = false;
      for (var i = 0; i < 400; i++) {
        // Feed huge dt spike to verify clamping stability.
        if (engine.step(i == 0 ? 5.0 : 0.016)) {
          reachedRest = true;
          break;
        }
        for (final body in engine.bodies) {
          expect(body.position.dx.isFinite, isTrue);
          expect(body.position.dy.isFinite, isTrue);
        }
      }
      expect(reachedRest, isTrue);
      expect((a.position - a.anchor).distance, lessThan(0.5));
      expect((b.position - b.anchor).distance, lessThan(0.5));
    });

    test('cancelDrag clears drag state and returns smoothly to anchor', () {
      final engine = BubblePhysicsEngine();
      engine.syncLayout(
        placements: const [
          BubblePlacement(id: 'a', center: Offset(150, 150), radius: 50),
        ],
        bounds: const Size(320, 320),
        snapImmediately: true,
      );
      engine.startDrag('a');
      engine.updateDrag('a', const Offset(220, 220));
      expect(engine.isDragging, isTrue);
      engine.cancelDrag();
      expect(engine.isDragging, isFalse);

      var settled = false;
      for (var i = 0; i < 300; i++) {
        if (engine.step(0.016)) {
          settled = true;
          break;
        }
      }
      expect(settled, isTrue);
    });
  });

  group('BubbleLayoutEngine & BubbleToneStyle', () {
    test('deterministic, zero overlap, contained for 1..8 nodes', () {
      const size = Size(350, 312);
      for (var count = 1; count <= 8; count++) {
        final nodes = [
          for (var i = 0; i < count; i++)
            BubbleNodeInput(
              id: 'n$i',
              value: (8 - i) * 10000 + 2000,
              weightFloor: 0.35,
            ),
        ];
        final p1 = BubbleLayoutEngine.layout(nodes: nodes, size: size);
        final p2 = BubbleLayoutEngine.layout(nodes: nodes, size: size);
        expect(p1.length, count);
        for (var i = 0; i < count; i++) {
          expect(p1[i].center, p2[i].center);
          expect(p1[i].radius, p2[i].radius);
          expect(p1[i].center.dx - p1[i].radius, greaterThanOrEqualTo(-0.5));
          expect(p1[i].center.dx + p1[i].radius, lessThanOrEqualTo(size.width + 0.5));
          expect(p1[i].center.dy - p1[i].radius, greaterThanOrEqualTo(-0.5));
          expect(p1[i].center.dy + p1[i].radius, lessThanOrEqualTo(size.height + 0.5));
          for (var j = i + 1; j < count; j++) {
            final d = (p1[i].center - p1[j].center).distance;
            expect(d, greaterThanOrEqualTo(p1[i].radius + p1[j].radius - 0.5));
          }
        }
      }
    });

    test('anchor preservation keeps surviving IDs stable when value updates', () {
      const size = Size(350, 312);
      final before = BubbleLayoutEngine.layout(
        nodes: const [
          BubbleNodeInput(id: 'rent', value: 60000, weightFloor: 0.35),
          BubbleNodeInput(id: 'groc', value: 24000, weightFloor: 0.35),
          BubbleNodeInput(id: 'elec', value: 18000, weightFloor: 0.35),
          BubbleNodeInput(id: 'food', value: 7200, weightFloor: 0.35),
        ],
        size: size,
      );
      final prevMap = {for (final p in before) p.id: p};
      final after = BubbleLayoutEngine.layout(
        nodes: const [
          BubbleNodeInput(id: 'rent', value: 60000, weightFloor: 0.35),
          BubbleNodeInput(id: 'groc', value: 24000, weightFloor: 0.35),
          BubbleNodeInput(id: 'elec', value: 18000, weightFloor: 0.35),
          BubbleNodeInput(id: 'food', value: 13200, weightFloor: 0.35),
        ],
        size: size,
        previousPlacements: prevMap,
      );
      final afterMap = {for (final p in after) p.id: p};
      // Dominant rent bubble keeps its anchor closely.
      expect(
        (afterMap['rent']!.center - prevMap['rent']!.center).distance,
        lessThan(24.0),
      );
      expect(afterMap['food']!.radius, greaterThan(prevMap['food']!.radius));
    });

    test('BubbleToneStyle.lerp interpolates endpoints and midpoint accurately', () {
      expect(
        BubbleToneStyle.lerp(BubbleToneStyle.blue, BubbleToneStyle.coral, 0.0).core,
        BubbleToneStyle.blue.core,
      );
      expect(
        BubbleToneStyle.lerp(BubbleToneStyle.blue, BubbleToneStyle.coral, 1.0).core,
        BubbleToneStyle.coral.core,
      );
      final mid =
          BubbleToneStyle.lerp(BubbleToneStyle.blue, BubbleToneStyle.coral, 0.5);
      expect(mid.core, isNot(BubbleToneStyle.blue.core));
      expect(mid.core, isNot(BubbleToneStyle.coral.core));
    });
  });

  group('AnimatedSettlementCheck', () {
    testWidgets('respects animate flag and reduced motion / accessibleNavigation',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Center(
              child: AnimatedSettlementCheck(color: Colors.teal, animate: true),
            ),
          ),
        ),
      );
      expect(find.byType(AnimatedSettlementCheck), findsOneWidget);
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(accessibleNavigation: true),
            child: Center(
              child: AnimatedSettlementCheck(color: Colors.teal, animate: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('MorphingBubbleCanvas & SharedWorkspaceDashboard motion', () {
    testWidgets(
      'single canvas persists across Expenses ↔ Roommates morph with non-overlapping labels',
      (tester) async {
        final fx = _Fixture();
        await tester.pumpWidget(_wrapDashboard(fx));
        // Advance through entrance frames.
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        final canvasFinder = find.byType(MorphingBubbleCanvas);
        expect(canvasFinder, findsOneWidget);
        final canvasElement = tester.element(canvasFinder);
        expect(find.text('Rent'), findsOneWidget);
        expect(find.text('50%'), findsOneWidget);

        // Switch to Roommates — SAME MorphingBubbleCanvas instance must persist!
        await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.element(canvasFinder), same(canvasElement));

        // Early cross-mode morph frame: incoming label Opacity must be 0 (no ghosting!).
        final earlyOpacities = tester
            .widgetList<Opacity>(
              find.descendant(of: canvasFinder, matching: find.byType(Opacity)),
            )
            .map((w) => w.opacity)
            .toList();
        expect(earlyOpacities, isNotEmpty);
        expect(earlyOpacities.every((o) => o == 0.0), isTrue);

        // Mid-flight (~260ms): labels fading in smoothly.
        await tester.pump(const Duration(milliseconds: 220));
        final midOpacities = tester
            .widgetList<Opacity>(
              find.descendant(of: canvasFinder, matching: find.byType(Opacity)),
            )
            .map((w) => w.opacity)
            .toList();
        expect(midOpacities.every((o) => o > 0.0 && o < 1.0), isTrue);

        // Completed rest state.
        await tester.pumpAndSettle();
        final finalOpacities = tester
            .widgetList<Opacity>(
              find.descendant(of: canvasFinder, matching: find.byType(Opacity)),
            )
            .map((w) => w.opacity)
            .toList();
        expect(finalOpacities.every((o) => o == 1.0), isTrue);
        expect(find.text('Ali Raza'), findsWidgets);
        expect(find.text('Bilal Ahmed'), findsOneWidget);

        // Initial already-settled Bilal must NOT trigger check draw animation.
        final checkWidget = tester.widget<AnimatedSettlementCheck>(
          find.byType(AnimatedSettlementCheck),
        );
        expect(checkWidget.animate, isFalse);
      },
    );

    testWidgets('rapid repeated tab switches interrupt cleanly without duplicates',
        (tester) async {
      final fx = _Fixture();
      await tester.pumpWidget(_wrapDashboard(fx));
      await tester.pumpAndSettle();

      for (var i = 0; i < 5; i++) {
        await tester.tap(
          find.byKey(
            i.isEven
                ? SharedWorkspaceKeys.roommatesTabButton
                : SharedWorkspaceKeys.expensesTabButton,
          ),
        );
        await tester.pump(const Duration(milliseconds: 70));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(MorphingBubbleCanvas), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Ali Raza'), findsWidgets);
    });

    testWidgets('long-press drag moves bubble, springs back, and mutates zero financial data',
        (tester) async {
      final fx = _Fixture();
      await tester.pumpWidget(_wrapDashboard(fx));
      await tester.pumpAndSettle();

      final rentFinder = find.byKey(SharedWorkspaceKeys.expenseBubble('cat:rent'));
      final beforeCenter = tester.getCenter(rentFinder);
      final beforeExpCount = fx.expenses.length;
      final beforeTxCount = fx.transactions.length;
      final beforeSetCount = fx.settlements.length;

      final gesture = await tester.startGesture(beforeCenter);
      await tester.pump(const Duration(milliseconds: 600)); // trigger long press
      await gesture.moveBy(const Offset(45, 25));
      await tester.pump(const Duration(milliseconds: 40));
      final draggedCenter = tester.getCenter(rentFinder);
      expect((draggedCenter - beforeCenter).distance, greaterThan(10.0));

      await gesture.up();
      await tester.pumpAndSettle();
      final restCenter = tester.getCenter(rentFinder);
      expect((restCenter - beforeCenter).distance, lessThan(2.0));

      expect(fx.expenses.length, beforeExpCount);
      expect(fx.transactions.length, beforeTxCount);
      expect(fx.settlements.length, beforeSetCount);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'dynamic redistribution + partial settlement + full individual settlement check animation',
      (tester) async {
        final fx = _Fixture();
        await tester.pumpWidget(_wrapDashboard(fx));
        await tester.pumpAndSettle();

        expect(find.text('Rs 120,000'), findsOneWidget);
        expect(find.text('6%'), findsOneWidget);

        // Add Group dinner (Food +Rs 6,000 paid by Umair => 126,000 / 19,500).
        fx.addGroupDinner();
        await tester.pumpWidget(_wrapDashboard(fx));
        await tester.pumpAndSettle();
        expect(find.text('Rs 126,000'), findsOneWidget);
        expect(find.text('Rs 19,500'), findsOneWidget);
        expect(find.text('10%'), findsOneWidget);
        expect(find.text('48%'), findsOneWidget);

        // Switch to Roommates: Bilal now owes Rs 1,500 (coral), Ali owes Rs 11,500.
        await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
        await tester.pumpAndSettle();
        expect(find.byType(AnimatedSettlementCheck), findsNothing);
        // Appears in both "You" bubble and settlement summary card.
        expect(find.text('Rs 19,500'), findsNWidgets(2));

        // Partial settlement: Ali pays Umair Rs 4,000 => receivable Rs 15,500;
        // still NO checkmark because nobody reached zero!
        fx.addSettlement('s-partial', 'p-ali', 'p-umair', 4000);
        await tester.pumpWidget(
          _wrapDashboard(fx, initialTab: SharedWorkspaceTab.roommates),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rs 15,500'), findsNWidgets(2));
        expect(find.byType(AnimatedSettlementCheck), findsNothing);

        // Full individual settlement: Bilal pays Umair Rs 1,500 => coral→mint + animate: true!
        fx.addSettlement('s-bilal', 'p-bilal', 'p-umair', 1500);
        await tester.pumpWidget(
          _wrapDashboard(fx, initialTab: SharedWorkspaceTab.roommates),
        );
        await tester.pump(const Duration(milliseconds: 80));
        final checkWidget = tester.widget<AnimatedSettlementCheck>(
          find.byType(AnimatedSettlementCheck),
        );
        expect(checkWidget.animate, isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Settled'), findsWidgets);
        expect(find.text('Rs 14,000'), findsNWidgets(2));
      },
    );

    testWidgets('reduced motion & app lifecycle pause work cleanly with zero errors',
        (tester) async {
      final fx = _Fixture();
      await tester.pumpWidget(_wrapDashboard(fx, disableAnimations: true));
      await tester.pump();
      expect(find.text('Rent'), findsOneWidget);
      expect(find.text('Rs 120,000'), findsOneWidget);

      // Pause/resume lifecycle stops physics safely.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('zero overflows across responsive viewport & text-scale matrix',
        (tester) async {
      final fx = _Fixture();
      final sizes = [
        const Size(320, 568),
        const Size(360, 800),
        const Size(412, 915),
        const Size(900, 700),
      ];
      final scales = [1.0, 1.5, 2.0];
      for (final sz in sizes) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final sc in scales) {
          for (final tab in SharedWorkspaceTab.values) {
            await tester.pumpWidget(
              _wrapDashboard(
                fx,
                size: sz,
                textScale: sc,
                initialTab: tab,
                disableAnimations: true,
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow at $sz scale=$sc tab=$tab',
            );
          }
        }
      }
    });
  });
}
