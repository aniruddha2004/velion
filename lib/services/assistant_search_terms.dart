import 'dart:convert';

import 'assistant_agent.dart';
import 'velion_assistant.dart';

const savedSearchInstruction = '''
Extract search terms for a LOCAL saved-item search. Return JSON with one query
string. Include only the subject or exact filename. Do not include request
verbs, ownership, or words about saved articles or documents. If the user
requests all items without a subject, query is empty. Preserve names exactly.
Use conversation context only to resolve a reference in the current request.
''';

const savedSearchSchema =
    '{"type":"object","properties":{"query":{"type":"string"}},"required":["query"],"additionalProperties":false}';

typedef SearchTermsGenerator = Future<String> Function();

bool needsSavedSearchTerms(AssistantToolPlan plan) =>
    plan.steps.any((step) => const {
          AssistantIntent.library,
          AssistantIntent.articles,
          AssistantIntent.documents
        }.contains(step.intent));

Future<AssistantToolPlan?> refineSavedSearch(
    AssistantToolPlan plan, SearchTermsGenerator generate) async {
  if (!needsSavedSearchTerms(plan)) return plan;
  final Object? result;
  try {
    result = jsonDecode(await generate());
  } on FormatException {
    return null;
  }
  if (result is! Map || result['query'] is! String) return null;
  final query = (result['query'] as String).trim();
  if (query.length > 400) return null;
  return AssistantToolPlan([
    for (final step in plan.steps)
      if (const {
        AssistantIntent.library,
        AssistantIntent.articles,
        AssistantIntent.documents
      }.contains(step.intent))
        (
          intent: step.intent,
          query: query,
          category: step.category,
          resultNumbers: step.resultNumbers
        )
      else
        step,
  ], continueAfterRead: plan.continueAfterRead);
}
