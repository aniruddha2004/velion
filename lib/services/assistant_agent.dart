import 'assistant_web_search.dart';
import 'velion_assistant.dart';

class AssistantToolPlan {
  const AssistantToolPlan(this.steps, {this.continueAfterRead = false});

  final List<AssistantRequest> steps;
  final bool continueAfterRead;
}

typedef AssistantToolExecutor = Future<AssistantReply> Function(
  List<AssistantRequest> steps,
  List<AssistantSource> sources,
  String? evidence,
);

class AssistantAgent {
  const AssistantAgent(this.execute);

  final AssistantToolExecutor execute;

  Future<({AssistantReply reply, bool searched})> run({
    required AssistantToolPlan initial,
    required List<AssistantSource> previousSources,
    required String? previousEvidence,
    required bool Function() cancelled,
    required Future<AssistantToolPlan> Function(AssistantReply observation)
        reconsider,
  }) async {
    var plan = initial;
    var sources = previousSources;
    var evidence = previousEvidence;
    var searched = false;
    AssistantReply? result;
    final completed = <String>{};

    // A tool call can request another decision after the model sees its result.
    for (var round = 0; round < 3 && !cancelled(); round++) {
      // A small local model can emit a bundle of searches and a dependent
      // write in one plan. Never guess result indexes or execute speculative
      // writes against stale/empty sources: perform one read, then let the
      // planner choose the next step from the actual observation.
      final readSteps = plan.steps.where(_isRead).toList();
      final hasWrite = plan.steps.any(_isWrite);
      if (readSteps.isNotEmpty && hasWrite) {
        plan = AssistantToolPlan([readSteps.first], continueAfterRead: true);
      }
      final distinct = plan.steps
          .where((step) => completed.add(
              '${step.intent.name}|${step.query}|${step.category}|${step.resultNumbers}'))
          .toList();
      if (distinct.isEmpty ||
          distinct.every((step) => step.intent == AssistantIntent.chat)) {
        break;
      }

      final observation = await execute(distinct, sources, evidence);
      if (cancelled()) break;
      final performedSearch = distinct.any((step) =>
          step.intent == AssistantIntent.web ||
          step.intent == AssistantIntent.news);
      if (performedSearch) {
        sources = observation.sources;
        searched = true;
        evidence = null;
      }
      evidence = observation.evidence ?? evidence;
      result = result == null
          ? observation
          : _merge(result, observation, searched, sources);

      // Do not let a follow-up save run after a search returned no results.
      if (performedSearch && sources.isEmpty && observation.evidence == null) {
        break;
      }

      // A staged change or a clarification is a user-facing stop point.
      if (!plan.continueAfterRead ||
          !distinct.any(_isRead) ||
          observation.action != null ||
          observation.needsCity ||
          round == 2) {
        break;
      }
      plan = await reconsider(observation);
    }

    if (result != null) return (reply: result, searched: searched);
    if (cancelled()) {
      return (reply: const AssistantReply('Stopped.'), searched: false);
    }
    return (
      reply: await execute(initial.steps, previousSources, previousEvidence),
      searched: false,
    );
  }

  bool _isRead(AssistantRequest step) => const {
        AssistantIntent.web,
        AssistantIntent.news,
        AssistantIntent.weather,
        AssistantIntent.library,
        AssistantIntent.articles,
        AssistantIntent.documents,
        AssistantIntent.categories,
        AssistantIntent.summarizeSources,
      }.contains(step.intent);

  bool _isWrite(AssistantRequest step) => const {
        AssistantIntent.createCategory,
        AssistantIntent.removeCategory,
        AssistantIntent.saveSources,
        AssistantIntent.moveArticle,
        AssistantIntent.archiveArticle,
        AssistantIntent.createGroup,
        AssistantIntent.moveDocument,
      }.contains(step.intent);

  AssistantReply _merge(
    AssistantReply prior,
    AssistantReply next,
    bool searched,
    List<AssistantSource> sources,
  ) =>
      AssistantReply(
        [prior.text, next.text].where((text) => text.isNotEmpty).join('\n\n'),
        sources: searched
            ? sources
            : [...prior.sources, ...next.sources].toSet().toList(),
        articles: [...prior.articles, ...next.articles].toSet().toList(),
        documents: [...prior.documents, ...next.documents].toSet().toList(),
        groups: [...prior.groups, ...next.groups].toSet().toList(),
        place: next.place ?? prior.place,
        evidence: next.evidence ?? prior.evidence,
        needsCity: next.needsCity,
        action: next.action,
        synthesize: next.action == null && next.synthesize,
      );
}
