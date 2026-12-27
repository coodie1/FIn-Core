import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/statements/statement_export_dialog.dart';

void main() {
  testWidgets(
      'StatementExportDialog renders without overflow on 360dp and 411dp with 1.3x text scale',
      (tester) async {
    final txs = [
      LedgerTransaction(
        workspaceId: 'ws-a',
        type: TransactionType.debtGiven,
        description: 'Loan 1',
        amount: Money.fromPaisa(500000),
        date: DateTime(2026, 12, 10),
      ),
      LedgerTransaction(
        workspaceId: 'ws-b',
        type: TransactionType.repaymentReceived,
        description: 'Repay 1',
        amount: Money.fromPaisa(200000),
        date: DateTime(2026, 12, 12),
      ),
    ];

    for (final width in [360.0, 411.0]) {
      tester.view.physicalSize = Size(width, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 840),
              textScaler: const TextScaler.linear(1.3),
            ),
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showStatementExportDialog(
                    context,
                    transactions: txs,
                  ),
                  child: const Text('Open Export'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Export'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('2 Entries'), findsOneWidget);

      await tester.tap(find.text('WhatsApp Summary'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Excel / CSV'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });
}
