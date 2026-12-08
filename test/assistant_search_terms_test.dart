import 'package:flutter_test/flutter_test.dart';
import 'package:personal_news_assistant/services/assistant_agent.dart';
import 'package:personal_news_assistant/services/assistant_search_terms.dart';
import 'package:personal_news_assistant/services/velion_assistant.dart';

void main() {
  final localPlan = AssistantToolPlan([
    (
      intent: AssistantIntent.articles,
      query: 'my saved articles about AI',
      category: null,
      resultNumbers: null
    ),
  ], continueAfterRead: true);

  test('uses model-extracted subject without changing the selected tool',
      () async {
    final refined =
        await refineSavedSearch(localPlan, () async => '{"query":"AI"}');
    expect(refined!.steps.single.query, 'AI');
    expect(refined.steps.single.intent, AssistantIntent.articles);
    expect(refined.continueAfterRead, isTrue);
  });

  test('unfiltered and non-English queries remain valid', () async {
    for (final query in ['', 'বিজ্ঞান', '予算.pdf']) {
      final refined =
          await refineSavedSearch(localPlan, () async => '{"query":"$query"}');
      expect(refined!.steps.single.query, query);
    }
  });

  test('invalid model output stops refinement rather than reusing bad terms',
      () async {
    for (final output in ['not JSON', '{"query":23}', '{}']) {
      expect(await refineSavedSearch(localPlan, () async => output), isNull);
    }
  });

  test('web plans do not invoke local-search extraction', () async {
    final webPlan = AssistantToolPlan([
      (
        intent: AssistantIntent.web,
        query: 'ocean events',
        category: null,
        resultNumbers: null
      ),
    ]);
    expect(
        await refineSavedSearch(
            webPlan, () async => throw StateError('called')),
        same(webPlan));
  });
}
