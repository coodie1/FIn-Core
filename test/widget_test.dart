import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/theme/app_theme.dart';

void main() {
  testWidgets('AppTheme smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: Text('UdharBook Running'),
        ),
      ),
    );

    expect(find.text('UdharBook Running'), findsOneWidget);
  });
}
