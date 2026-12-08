import 'package:intl/intl.dart';

import '../models/doc_document.dart';
import '../models/doc_group.dart';
import '../models/news_article.dart';
import 'assistant_web_search.dart';
import 'doc_repository.dart';
import 'news_repository.dart';
import 'settings_service.dart';

enum AssistantIntent {
  chat,
  appHelp,
  time,
  weather,
  summarizeSources,
  web,
  news,
  library,
  articles,
  documents,
  categories,
  createCategory,
  removeCategory,
  saveSources,
  moveArticle,
  archiveArticle,
  createGroup,
  moveDocument,
}

typedef AssistantRequest = ({
  AssistantIntent intent,
  String query,
  String? category,
  List<int>? resultNumbers,
});

class AssistantAction {
  const AssistantAction(this.label, this.detail, this.run);

  final String label;
  final String detail;
  final Future<String> Function() run;
}

class AssistantReply {
  const AssistantReply(
    this.text, {
    this.sources = const [],
    this.articles = const [],
    this.documents = const [],
    this.groups = const [],
    this.action,
    this.synthesize = false,
    this.needsCity = false,
    this.evidence,
    this.place,
  });

  final String text;
  final List<AssistantSource> sources;
  final List<NewsArticle> articles;
  final List<DocDocument> documents;
  final List<DocGroup> groups;
  final AssistantAction? action;
  final bool synthesize;
  final bool needsCity;
  final String? evidence;
  final String? place;
}

class VelionAssistant {
  VelionAssistant(this.news, this.docs, this.settings, this.web);

  final NewsRepository news;
  final DocRepository docs;
  final SettingsService settings;
  final AssistantWebSearch web;

  static const appGuide = '''
Discover opens News, Documents and Chat. Settings → AI mode switches between
bundled Qwen and Gemini with your API key. Settings → Web search configures Brave.
News: use the folder dropdown to filter, the folder-plus button to manage
categories, the archive button to see archived articles, and + to add a link.
Choose Velion News in Android's share sheet to pick a category for a shared link.
Documents: open Discover → Documents, create a group with the + button, then
open the group and tap the upload-file button to choose a PDF or other file
from the system file picker. Search for groups or files in Documents.
Choose Velion Docs when sharing a file from another app.
In Chat you can search for articles, documents or groups, look up sources, and
review proposed saves or changes before they are applied.
''';

  Future<AssistantReply> runPlan(
    List<AssistantRequest> plan, {
    List<AssistantSource> previousSources = const [],
    bool Function()? cancelled,
    String? previousEvidence,
  }) async {
    if (plan.isEmpty) return const AssistantReply('Which steps should I take?');
    var sources = previousSources;
    var searchedInPlan = false;
    final replies = <AssistantReply>[];
    for (var i = 0; i < plan.length; i++) {
      if (cancelled?.call() == true) return const AssistantReply('Stopped.');
      final step = plan[i];
      final next = i + 1 < plan.length ? plan[i + 1] : null;
      if (step.intent == AssistantIntent.createCategory &&
          next?.intent == AssistantIntent.saveSources) {
        final category = _name(step.query);
        final destination = next!.category;
        if (category.isEmpty ||
            (destination != null &&
                destination.toLowerCase() != category.toLowerCase())) {
          return const AssistantReply(
              'Name the new category and which results to save in it.');
        }
        replies.add(next.query.isNotEmpty
            ? _prepareSave(next.query, sources,
                categoryName: next.category ?? category, newCategory: category)
            : _saveNumbered(
                (
                  intent: next.intent,
                  query: '',
                  category: next.category ?? category,
                  resultNumbers: next.resultNumbers,
                ),
                sources,
                createCategory: true,
              ));
        i++;
        continue;
      }
      final reply = await run(step,
          previousSources: sources, previousEvidence: previousEvidence);
      if (step.intent == AssistantIntent.web ||
          step.intent == AssistantIntent.news) {
        sources = searchedInPlan
            ? uniqueAssistantSources([...sources, ...reply.sources])
            : reply.sources;
        searchedInPlan = true;
      }
      replies.add(reply);
      final pendingWrite = plan.skip(i + 1).any((request) =>
          request.intent == AssistantIntent.createCategory ||
          request.intent == AssistantIntent.saveSources);
      if ((step.intent == AssistantIntent.web ||
              step.intent == AssistantIntent.news) &&
          reply.sources.isEmpty &&
          pendingWrite) {
        break;
      }
    }
    if (replies.length == 1) return replies.single;
    final actions = replies
        .map((reply) => reply.action)
        .whereType<AssistantAction>()
        .toList();
    return AssistantReply(
      replies
          .map((reply) => reply.text)
          .where((text) => text.isNotEmpty)
          .join('\n\n'),
      sources: uniqueAssistantSources(
        replies.expand((reply) => reply.sources),
      ),
      articles: replies.expand((reply) => reply.articles).toList(),
      documents: replies.expand((reply) => reply.documents).toList(),
      groups: replies.expand((reply) => reply.groups).toList(),
      needsCity: replies.any((reply) => reply.needsCity),
      evidence:
          replies.map((reply) => reply.evidence).whereType<String>().lastOrNull,
      synthesize: actions.isEmpty && replies.any((reply) => reply.synthesize),
      action: actions.isEmpty
          ? null
          : actions.length == 1
              ? actions.single
              : AssistantAction(
                  'Review ${actions.length} changes',
                  actions.map((action) => action.detail).join('\n\n'),
                  () async {
                    final outcomes = <String>[];
                    for (final action in actions) {
                      try {
                        outcomes.add(await action.run());
                      } catch (_) {
                        outcomes.add(
                            'Stopped at “${action.label}”. Check the earlier results before retrying.');
                        break;
                      }
                    }
                    return outcomes.join('\n\n');
                  },
                ),
    );
  }

  Future<AssistantReply> run(
    AssistantRequest request, {
    List<AssistantSource> previousSources = const [],
    String? previousEvidence,
  }) async {
    final query = _name(request.query);
    switch (request.intent) {
      case AssistantIntent.summarizeSources:
        if (previousEvidence != null) {
          return AssistantReply(previousEvidence,
              evidence: previousEvidence, synthesize: true);
        }
        if (previousSources.isEmpty) {
          return const AssistantReply(
              'Search for sources first, or tell me what you want summarized.');
        }
        return AssistantReply('Summary of the previous results.',
            sources: previousSources, synthesize: true);
      case AssistantIntent.weather:
        if (query.isEmpty) {
          return const AssistantReply('Which city should I check?',
              needsCity: true);
        }
        try {
          final result = await web.forecast(query);
          return AssistantReply(
              result?.text ??
                  'I couldn’t find “$query”. Which city and country should I check?',
              needsCity: result == null,
              evidence: result?.text,
              place: result?.place);
        } catch (_) {
          return const AssistantReply(
              'I couldn’t reach the weather service. Check your connection and try again.');
        }
      case AssistantIntent.chat:
        return const AssistantReply('', synthesize: true);
      case AssistantIntent.appHelp:
        return const AssistantReply(appGuide);
      case AssistantIntent.time:
        final now = DateTime.now();
        return AssistantReply(
          'It’s ${DateFormat.jm().format(now)} on '
          '${DateFormat.yMMMMEEEEd().format(now)} '
          '(${now.timeZoneName}, from this device).',
        );
      case AssistantIntent.web:
      case AssistantIntent.news:
        return search(query, newsOnly: request.intent == AssistantIntent.news);
      case AssistantIntent.library:
      case AssistantIntent.articles:
      case AssistantIntent.documents:
        return _find(query, request.intent);
      case AssistantIntent.categories:
        return AssistantReply(
          'News categories: ${news.categories.map(_categoryLabel).join(', ')}.',
        );
      case AssistantIntent.createCategory:
        if (query.isEmpty) {
          return const AssistantReply('What should the category be called?');
        }
        return AssistantReply('Review this category before adding it.',
            action: AssistantAction(
              'Create category',
              'Create “$query” in News.',
              () async {
                await news.createCategory(query);
                return 'Created “$query” in News.';
              },
            ));
      case AssistantIntent.removeCategory:
        final category = _category(query);
        if (category == null || category == NewsRepository.generalCategory) {
          return const AssistantReply(
              'Choose an existing custom category. General is the default category.');
        }
        return AssistantReply('Review this category change.',
            action: AssistantAction(
              'Remove category',
              'Remove “$category” and move its articles to General.',
              () async {
                await news.removeCategory(category);
                return 'Removed “$category”. Its articles are now in General.';
              },
            ));
      case AssistantIntent.saveSources:
        if (request.query.isNotEmpty) {
          return _prepareSave(request.query, previousSources,
              categoryName: request.category);
        }
        if (request.category != null) {
          return _saveNumbered(request, previousSources);
        }
        return const AssistantReply(
            'Choose links to save or provide a public article URL.');
      case AssistantIntent.moveArticle:
        return _prepareArticleChange(query,
            move: true, destination: request.category);
      case AssistantIntent.archiveArticle:
        return _prepareArticleChange(query, move: false);
      case AssistantIntent.createGroup:
        if (query.isEmpty) {
          return const AssistantReply(
              'What should the document group be called?');
        }
        return AssistantReply('Review this group before adding it.',
            action: AssistantAction(
              'Create group',
              'Create “$query” in Documents.',
              () async {
                await docs.createGroup(name: query);
                return 'Created document group “$query”.';
              },
            ));
      case AssistantIntent.moveDocument:
        return _prepareDocumentMove(query, request.category);
    }
  }

  Future<AssistantReply> search(String query, {required bool newsOnly}) async {
    final term = query.trim();
    if (term.isEmpty) {
      return const AssistantReply('What would you like to search for?');
    }
    try {
      final key = await settings.getSearchApiKey();
      final results = await web.search(term, news: newsOnly, braveKey: key);
      if (results.sources.isEmpty) {
        return AssistantReply(
            'No matches from ${results.provider}. Try another search.');
      }
      final keylessWeb = !newsOnly && results.provider == 'DuckDuckGo';
      return AssistantReply(
        keylessWeb
            ? 'Web results for “$term” from DuckDuckGo.'
            : '${results.provider} results for “$term”.',
        sources: results.sources,
        synthesize: true,
      );
    } catch (_) {
      return const AssistantReply(
          'The search provider is unavailable. Check your connection and Web search settings, then try again.');
    }
  }

  Future<AssistantReply> _find(String query, AssistantIntent intent) async {
    final term = query.trim();
    final articles = intent != AssistantIntent.documents
        ? (await news.searchArticles(term)).take(5).toList()
        : <NewsArticle>[];
    final documents = intent != AssistantIntent.articles
        ? (await docs.searchDocuments(term)).take(5).toList()
        : <DocDocument>[];
    final groups = intent != AssistantIntent.articles
        ? (await docs.searchGroups(term)).take(5).toList()
        : <DocGroup>[];
    if (articles.isEmpty && documents.isEmpty && groups.isEmpty) {
      return const AssistantReply('I found no matching items in Velion.');
    }
    return AssistantReply('Matching items in Velion.',
        articles: articles, documents: documents, groups: groups);
  }

  AssistantReply _saveNumbered(
      AssistantRequest step, List<AssistantSource> sources,
      {bool createCategory = false}) {
    final numbers = step.resultNumbers;
    if (sources.isEmpty ||
        (numbers != null && numbers.any((n) => n > sources.length))) {
      return const AssistantReply(
          'I don’t have those results. Search first or choose a number from the latest results.');
    }
    final existingCategory = _category(step.category!);
    final category = existingCategory ?? step.category!;
    return saveProposal(
      numbers == null ? sources : [for (final n in numbers) sources[n - 1]],
      category,
      createCategory: createCategory || existingCategory == null,
    );
  }

  AssistantReply _prepareSave(String query, List<AssistantSource> sources,
      {String? categoryName, String? newCategory}) {
    final category = categoryName == null
        ? NewsRepository.generalCategory
        : _category(categoryName) ??
            (newCategory == categoryName ? categoryName : null);
    if (category == null) {
      return AssistantReply(
          '“$categoryName” is not an existing News category. Choose an existing category or ask me to create it.');
    }

    AssistantReply proposal(List<AssistantSource> selected,
            {bool useTitles = true}) =>
        saveProposal(selected, category,
            useTitles: useTitles,
            createCategory:
                newCategory != null && !news.categories.contains(category));

    final uri = Uri.tryParse(query.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return const AssistantReply(
          'Provide an HTTPS article URL or select numbered search results.');
    }
    return proposal([AssistantSource(uri.host, uri)], useTitles: false);
  }

  AssistantReply saveProposal(
    List<AssistantSource> sources,
    String category, {
    bool useTitles = true,
    bool createCategory = false,
  }) {
    final label = _categoryLabel(category);
    return AssistantReply('Review the links before adding them to News.',
        action: AssistantAction(
          createCategory ? 'Create $label and save' : 'Save to $label',
          sources
              .map((source) => '• ${source.title} (${source.url.host})')
              .join('\n'),
          () async {
            if (createCategory && !news.categories.contains(category)) {
              await news.createCategory(category);
            }
            if (!news.categories.contains(category)) {
              return '“$label” is no longer available. Choose another category.';
            }
            final urls = <String>{};
            var count = 0;
            var alreadySaved = 0;
            var failed = 0;
            for (final source in sources) {
              final url = source.url.toString();
              if (!urls.add(url)) continue;
              try {
                if (await news.articleExists(url)) {
                  alreadySaved++;
                  continue;
                }
                await news.addArticle(
                  url: url,
                  category: category,
                  title: useTitles ? source.title : null,
                  description: source.snippet.isEmpty ? null : source.snippet,
                  siteName: source.url.host,
                );
                count++;
              } catch (_) {
                failed++;
              }
            }
            final extra = [
              if (alreadySaved > 0) '$alreadySaved already saved',
              if (failed > 0) '$failed could not be saved',
            ];
            return 'Saved $count to $label.${extra.isEmpty ? '' : ' ${extra.join('; ')}.'}';
          },
        ));
  }

  Future<AssistantReply> _prepareArticleChange(String query,
      {required bool move, String? destination}) async {
    final category =
        move && destination != null ? _category(destination) : null;
    if (move && category == null) {
      return const AssistantReply(
          'Name the saved article and an existing destination category.');
    }
    final term = query;
    if (term.isEmpty) return const AssistantReply('Which saved article?');
    final matches = await news.searchArticles(term);
    final exact = matches.where(
        (article) => article.displayTitle.toLowerCase() == term.toLowerCase());
    final candidates = exact.isEmpty ? matches : exact.toList();
    if (candidates.length != 1) {
      return AssistantReply(
          candidates.isEmpty
              ? 'No saved article matched “$term”.'
              : 'Several articles matched. Use the full title.',
          articles: candidates.take(5).toList());
    }
    final article = candidates.single;
    final label = move ? 'Move article' : 'Archive article';
    return AssistantReply('Review this article change.',
        action: AssistantAction(
          label,
          '${article.displayTitle}${category == null ? '' : ' → ${_categoryLabel(category)}'}',
          () async {
            if (await news.getArticleById(article.id) == null) {
              return 'This article is no longer in News.';
            }
            if (category != null) {
              if (!news.categories.contains(category)) {
                return 'The destination category is no longer available.';
              }
              await news.changeCategory(article.id, category);
              return 'Moved to ${_categoryLabel(category)}.';
            }
            await news.archiveArticle(article.id);
            return 'Archived “${article.displayTitle}”.';
          },
        ));
  }

  Future<AssistantReply> _prepareDocumentMove(
      String query, String? destination) async {
    if (destination == null || destination.isEmpty) {
      return const AssistantReply('Name the document and destination group.');
    }
    final matches = (await docs.searchDocuments(query))
        .where((doc) => doc.name.toLowerCase() == query.toLowerCase())
        .toList();
    final groups = (await docs.searchGroups(destination))
        .where((group) => group.name.toLowerCase() == destination.toLowerCase())
        .toList();
    if (matches.length != 1 || groups.length != 1) {
      return const AssistantReply(
          'Use the exact names of one document and one destination group.');
    }
    final document = matches.single;
    final group = groups.single;
    if (document.groupId == group.id) {
      return AssistantReply(
          '“${document.name}” is already in “${group.name}”.');
    }
    return AssistantReply('Review this document move.',
        action: AssistantAction(
          'Move document',
          '${document.name} → ${group.name}',
          () async {
            if (await docs.getGroupById(group.id) == null) {
              return 'The destination group is no longer available.';
            }
            final moved = await docs.moveDocumentToGroup(document.id, group.id);
            return moved == null
                ? 'Could not move the document.'
                : 'Moved to “${group.name}”.';
          },
        ));
  }

  String? _category(String name) {
    final lower = name.toLowerCase();
    for (final category in news.categories) {
      if (category.toLowerCase() == lower) return category;
    }
    return null;
  }

  String _categoryLabel(String name) =>
      name == NewsRepository.generalCategory ? 'General' : name;

  String _name(String text) => text.trim();
}
