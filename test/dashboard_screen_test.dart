import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_news_assistant/providers/doc_provider.dart';
import 'package:personal_news_assistant/providers/news_provider.dart';
import 'package:personal_news_assistant/screens/dashboard_screen.dart';

void main() {
  testWidgets('Dashboard fits a narrow screen with large text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var discoverOpened = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          articlesProvider.overrideWith((ref) async => []),
          articleCountProvider.overrideWith((ref) async => 5),
          docDocumentCountProvider.overrideWith((ref) async => 1),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
            ),
            child: child!,
          ),
          home: DashboardScreen(onDiscover: () => discoverOpened = true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('VELION'), findsOneWidget);
    await tester.ensureVisible(find.text('Explore Velion'));
    await tester.tap(find.text('Explore Velion'));
    expect(discoverOpened, isTrue);

    await tester.ensureVisible(find.text('Documents'));
    expect(find.text('5 items'), findsOneWidget);
    expect(find.text('1 item'), findsOneWidget);
    await tester.ensureVisible(find.text('Save your first article'));
    expect(find.text('Recently saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
