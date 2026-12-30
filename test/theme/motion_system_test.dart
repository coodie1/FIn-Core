import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/theme/app_animations.dart';
import 'package:udhar_book/theme/app_theme.dart';

Widget _wrap(Widget child, {bool disableAnimations = false}) {
  return MaterialApp(
    theme: AppTheme.darkTheme,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  group('AnimatedMoneyText', () {
    testWidgets('reaches exact final value for positive, zero, negative, and large PKR', (tester) async {
      for (final amount in [
        Money.fromPaisa(0),
        Money.fromPaisa(125075),
        Money.fromPaisa(-480025),
        Money.fromPaisa(9876543210),
      ]) {
        await tester.pumpWidget(_wrap(AnimatedMoneyText(money: amount)));
        await tester.pumpAndSettle();
        expect(find.text(amount.formatted), findsOneWidget);
      }
    });

    testWidgets('handles interrupted balance update smoothly from current mid-flight value', (tester) async {
      await tester.pumpWidget(
        _wrap(AnimatedMoneyText(money: Money.fromPaisa(100000))),
      );
      await tester.pump(const Duration(milliseconds: 250));
      final midText = tester.widget<Text>(find.byType(Text)).data!;
      expect(midText, isNot(equals(Money.fromPaisa(0).formatted)));
      expect(midText, isNot(equals(Money.fromPaisa(100000).formatted)));

      // Interrupt mid-flight with a newer balance.
      await tester.pumpWidget(
        _wrap(AnimatedMoneyText(money: Money.fromPaisa(200000))),
      );
      await tester.pump(const Duration(milliseconds: 16));
      final afterInterrupt = tester.widget<Text>(find.byType(Text)).data!;
      expect(afterInterrupt, isNot(equals(Money.fromPaisa(0).formatted)));

      await tester.pumpAndSettle();
      expect(find.text(Money.fromPaisa(200000).formatted), findsOneWidget);
    });

    testWidgets('immediately conceals value when privacy mode is enabled', (tester) async {
      final semHandle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(
          AnimatedMoneyText(
            money: Money.fromPaisa(5000000),
            concealed: true,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('••••'), findsOneWidget);
      expect(find.textContaining('50,000'), findsNothing);
      expect(find.bySemanticsLabel('Amount hidden'), findsOneWidget);
      semHandle.dispose();
    });

    testWidgets('exposes final authoritative value to Semantics during animation', (tester) async {
      final semHandle = tester.ensureSemantics();
      final target = Money.fromPaisa(750000);
      await tester.pumpWidget(_wrap(AnimatedMoneyText(money: target)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.bySemanticsLabel(target.formatted), findsOneWidget);
      semHandle.dispose();
    });

    testWidgets('displays final value immediately when reduced motion is enabled', (tester) async {
      final target = Money.fromPaisa(345600);
      await tester.pumpWidget(
        _wrap(AnimatedMoneyText(money: target), disableAnimations: true),
      );
      await tester.pump();
      expect(find.text(target.formatted), findsOneWidget);
    });
  });

  group('StaggeredEntrance & disposal safety', () {
    testWidgets('does not restart animation on unrelated parent rebuilds', (tester) async {
      var counter = 0;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => _wrap(
            Column(
              children: [
                TextButton(
                  onPressed: () => setState(() => counter++),
                  child: Text('rebuild-$counter'),
                ),
                const StaggeredEntrance(
                  key: ValueKey('stable-card'),
                  child: Text('Dashboard Card'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final settledOpacity = tester
          .widgetList<Opacity>(find.byType(Opacity))
          .first
          .opacity;
      expect(settledOpacity, 1.0);

      await tester.tap(find.text('rebuild-0'));
      await tester.pump();
      final afterRebuildOpacity = tester
          .widgetList<Opacity>(find.byType(Opacity))
          .first
          .opacity;
      expect(afterRebuildOpacity, 1.0);
    });

    testWidgets('disposes cleanly mid-flight without ticker leaks', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Column(
            children: [
              const StaggeredEntrance(child: Text('Card')),
              AnimatedChartReveal(builder: (_, p) => Text('$p')),
              AnimatedMoneyText(money: Money.fromPaisa(99000)),
              const AnimatedSelectionIndicator(
                selectedIndex: 0,
                itemCount: 3,
                pillColor: AppTheme.interactiveBlue,
                children: [Text('A'), Text('B'), Text('C')],
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpWidget(_wrap(const SizedBox.shrink()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Navigation, charts & PressableScale', () {
    testWidgets('AnimatedSelectionIndicator handles rapid reversals cleanly', (tester) async {
      for (final idx in [0, 3, 1, 2, 0]) {
        await tester.pumpWidget(
          _wrap(
            SizedBox(
              width: 320,
              height: 44,
              child: AnimatedSelectionIndicator(
                selectedIndex: idx,
                itemCount: 4,
                pillColor: AppTheme.interactiveBlue,
                children: const [
                  Center(child: Text('Debts')),
                  Center(child: Text('Bills')),
                  Center(child: Text('Ledger')),
                  Center(child: Text('Analytics')),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('PremiumPageTransition switches rapidly without blank frame or overflow', (tester) async {
      for (final idx in [0, 1, 2, 3, 0]) {
        await tester.pumpWidget(
          _wrap(
            PremiumPageTransition(
              selectedIndex: idx,
              child: Text('Tab-$idx'),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(find.text('Tab-0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AnimatedChartReveal reports 1.0 immediately under reduced motion', (tester) async {
      double seen = -1;
      await tester.pumpWidget(
        _wrap(
          AnimatedChartReveal(
            builder: (_, progress) {
              seen = progress;
              return Text('$progress');
            },
          ),
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(seen, 1.0);
    });

    testWidgets('PressableScale responds to press and handles cancellation cleanly', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          PressableScale(
            onTap: () => tapped = true,
            child: const SizedBox(width: 120, height: 48, child: Text('Pay')),
          ),
        ),
      );
      final gesture = await tester.startGesture(tester.getCenter(find.text('Pay')));
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tapped, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}

