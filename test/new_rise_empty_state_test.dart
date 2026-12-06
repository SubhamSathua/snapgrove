import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snapgrove/theme/app_theme.dart';
import 'package:snapgrove/views/widgets/new_rise_empty_state.dart';

void main() {
  testWidgets('NewRiseEmptyState renders New Rise art, message, and triggers onShown once', (tester) async {
    int shownCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: NewRiseEmptyState(
            onShown: () => shownCount++,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('All caught up!'), findsOneWidget);
    expect(find.textContaining('Fresh horizon ahead.'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(shownCount, equals(1));
  });
}
