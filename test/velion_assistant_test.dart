import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personal_news_assistant/models/news_article.dart';
import 'package:personal_news_assistant/services/assistant_web_search.dart';
import 'package:personal_news_assistant/services/assistant_plan.dart';
import 'package:personal_news_assistant/services/assistant_agent.dart';
import 'package:personal_news_assistant/services/doc_repository.dart';
import 'package:personal_news_assistant/services/news_repository.dart';
import 'package:personal_news_assistant/services/settings_service.dart';
import 'package:personal_news_assistant/services/velion_assistant.dart';

void main() {
  test('planner schemas cover varied tasks and preserve user-provided names',
      () {
    final scenarios = <String, AssistantIntent>{
      '{"calls":[{"tool":"chat","query":"Hello!"}]}': AssistantIntent.chat,
      '{"calls":[{"tool":"time","query":""}]}': AssistantIntent.time,
      '{"calls":[{"tool":"weather","query":"Tokyo, Japan"}]}':
          AssistantIntent.weather,
      '{"calls":[{"tool":"news","query":"Indian Railways"}],"continue":true}':
          AssistantIntent.news,
      '{"calls":[{"tool":"articles","query":"AI"}]}': AssistantIntent.articles,
      '{"calls":[{"tool":"documents","query":"tax records"}]}':
          AssistantIntent.documents,
      '{"calls":[{"tool":"appHelp","query":"Where are categories?"}]}':
          AssistantIntent.appHelp,
    };
    for (final entry in scenarios.entries) {
      expect(tryDecodeAssistantToolPlan(entry.key)?.steps.single.intent,
          entry.value);
    }

    final writePlan = tryDecodeAssistantToolPlan(
      '{"calls":[{"tool":"createCategory","query":"Tech and Science"},'
      '{"tool":"saveSources","category":"Tech and Science","results":[1,3]}]}',
    );
    expect(writePlan?.steps.first.query, 'Tech and Science');
    expect(writePlan?.steps.last.category, 'Tech and Science');
    expect(writePlan?.steps.last.resultNumbers, [1, 3]);

    final multilingualPlan = tryDecodeAssistantToolPlan(
      '{"calls":[{"tool":"createCategory","query":"বিজ্ঞান"},'
      '{"tool":"saveSources","category":"বিজ্ঞান","results":"all"}]}',
    );
    expect(multilingualPlan?.steps.first.query, 'বিজ্ঞান');
    expect(multilingualPlan?.steps.last.category, 'বিজ্ঞান');
    expect(multilingualPlan?.steps.last.resultNumbers, isNull);

    final complexPlan = tryDecodeAssistantToolPlan(
      '{"calls":[{"tool":"web","query":"public transit Bengaluru"},'
      '{"tool":"articles","query":"transit"},'
      '{"tool":"documents","query":"mobility plan"},'
      '{"tool":"categories","query":""},'
      '{"tool":"appHelp","query":"where to find saved items"},'
      '{"tool":"time","query":""}]}',
    );
    expect(complexPlan?.steps, hasLength(6));

    final managementPlan = tryDecodeAssistantToolPlan(
      '{"calls":[{"tool":"saveSources","query":"https://example.com/story"},'
      '{"tool":"moveArticle","query":"Full article title","destination":"Culture & Arts"},'
      '{"tool":"moveDocument","query":"Plan.pdf","destination":"Projects"}]}',
    );
    expect(managementPlan?.steps[0].query, 'https://example.com/story');
    expect(managementPlan?.steps[1].query, 'Full article title');
    expect(managementPlan?.steps[1].category, 'Culture & Arts');
    expect(managementPlan?.steps[2].query, 'Plan.pdf');
    expect(managementPlan?.steps[2].category, 'Projects');

    final categorizedLink = tryDecodeAssistantToolPlan(
      '{"calls":[{"tool":"saveSources","query":"https://example.com/story",'
      '"category":"Field Notes"}]}',
    );
    expect(categorizedLink?.steps.single.query, 'https://example.com/story');
    expect(categorizedLink?.steps.single.category, 'Field Notes');
  });

  test(
      'weather asks for a city and the weather tool reads current and daily data',
      () async {
    final client = MockClient((request) async {
      if (request.url.host == 'geocoding-api.open-meteo.com') {
        return http.Response(
            '{"results":[{"name":"Kolkata","country":"India","latitude":22.57,"longitude":88.36}]}',
            200);
      }
      expect(request.url.host, 'api.open-meteo.com');
      expect(request.url.queryParameters['latitude'], '22.57');
      return http.Response(
          '{"current":{"temperature_2m":24,"apparent_temperature":25,"weather_code":2},"daily":{"temperature_2m_max":[27],"temperature_2m_min":[18],"precipitation_probability_max":[10]}}',
          200);
    });
    final result = await AssistantWebSearch(client).weather('Kolkata');
    expect(result, contains('24 °C, partly cloudy'));
    expect(result, contains('high 27 °C, low 18 °C'));
  });

  test('untrusted planner prose is rejected for a repair attempt', () {
    expect(
        tryDecodeAssistantToolPlan(
          'I cannot search the web or access current information.',
        ),
        isNull);
    expect(
        tryDecodeAssistantToolPlan(
          '{"calls":[{"tool":"saveSources","category":"Demo","results":[99]}]}',
        ),
        isNull);
    expect(decodeAssistantToolPlan('not json', const []).steps, isEmpty);
  });

  test('agent stops the write phase when a lookup returns no sources',
      () async {
    var reconsidered = false;
    final agent = AssistantAgent((steps, sources, evidence) async =>
        const AssistantReply('No matches from Google News.'));
    final result = await agent.run(
      initial: AssistantToolPlan([
        (
          intent: AssistantIntent.news,
          query: 'recent local reporting',
          category: null,
          resultNumbers: null,
        ),
      ], continueAfterRead: true),
      previousSources: const [],
      previousEvidence: null,
      cancelled: () => false,
      reconsider: (_) async {
        reconsidered = true;
        return AssistantToolPlan(const []);
      },
    );
    expect(result.searched, isTrue);
    expect(result.reply.text, 'No matches from Google News.');
    expect(result.reply.action, isNull);
    expect(reconsidered, isFalse);
  });

  test('agent serializes a noisy read-and-write plan around observed results',
      () async {
    final source = AssistantSource('Indian Railways launches new service',
        Uri.parse('https://example.com/railways'));
    final observedCalls = <AssistantRequest>[];
    final agent = AssistantAgent((steps, sources, evidence) async {
      observedCalls.addAll(steps);
      if (steps.single.intent == AssistantIntent.news) {
        return AssistantReply('Found railway news.',
            sources: [source], synthesize: true);
      }
      expect(sources, [source]);
      expect(steps.single.intent, AssistantIntent.saveSources);
      expect(steps.single.resultNumbers, [1]);
      return const AssistantReply('Review save.', synthesize: false);
    });
    final result = await agent.run(
      initial: AssistantToolPlan([
        (
          intent: AssistantIntent.news,
          query: 'Indian Railways',
          category: null,
          resultNumbers: null,
        ),
        (
          intent: AssistantIntent.web,
          query: 'Railway category',
          category: null,
          resultNumbers: null,
        ),
        (
          intent: AssistantIntent.saveSources,
          query: '',
          category: 'Railway',
          resultNumbers: [1],
        ),
      ]),
      previousSources: const [],
      previousEvidence: null,
      cancelled: () => false,
      reconsider: (_) async => AssistantToolPlan([
        (
          intent: AssistantIntent.saveSources,
          query: '',
          category: 'Railway',
          resultNumbers: [1],
        ),
      ]),
    );
    expect(observedCalls.map((step) => step.intent), [
      AssistantIntent.news,
      AssistantIntent.saveSources,
    ]);
    expect(result.searched, isTrue);
    expect(result.reply.sources, [source]);
  });

  test(
      'explicitly constrained searches get a date cutoff and deduplicate titles',
      () {
    final query = addSearchRecency(
      'Bengaluru Metro Phase 3 updates from the last 30 days',
      now: DateTime.utc(2026, 12, 5),
    );
    expect(query, 'Bengaluru Metro Phase 3 updates after:2026-11-05');
    final sources = uniqueAssistantSources([
      AssistantSource(
          'Hindalco Hosts 44th ICSOBA Aluminium Conference in Bengaluru',
          Uri.parse('https://example.com/1')),
      AssistantSource(
          'Hindalco Hosts 44th ICSOBA International Conference in Bengaluru',
          Uri.parse('https://example.com/2')),
      AssistantSource('Bengaluru Metro Phase 3 Land Acquisition Update',
          Uri.parse('https://example.com/3')),
    ]);
    expect(sources, hasLength(2));
  });

  test('Bangalore India resolves Bengaluru and rejects a conflicting country',
      () async {
    final client = MockClient((request) async {
      if (request.url.host == 'geocoding-api.open-meteo.com') {
        expect(request.url.queryParameters['name'], 'Bengaluru');
        return http.Response(
            '{"results":[{"name":"Bangalore Town","country":"Pakistan","latitude":24.9,"longitude":67.0},{"name":"Bengaluru","country":"India","admin1":"Karnataka","latitude":12.97,"longitude":77.59}]}',
            200);
      }
      expect(request.url.queryParameters['latitude'], '12.97');
      return http.Response(
          '{"current":{"temperature_2m":24,"apparent_temperature":25,"weather_code":2},"daily":{"temperature_2m_max":[27],"temperature_2m_min":[18],"precipitation_probability_max":[10]}}',
          200);
    });
    final result = await AssistantWebSearch(client).forecast('bangalore india');
    expect(result!.place, 'Bengaluru, Karnataka, India');
  });

  test('agent observes a tool result and uses its index in a staged write',
      () async {
    final source =
        AssistantSource('A result', Uri.parse('https://example.com/result'));
    final initial = decodeAssistantToolPlan(
        '{"calls":[{"tool":"news","query":"Bengaluru technology events"}],"continue":true}',
        []);
    var plannedWrite = false;
    var committed = false;
    final agent = AssistantAgent((steps, sources, evidence) async {
      if (steps.single.intent == AssistantIntent.news) {
        return AssistantReply('Found an event.',
            sources: [source], synthesize: true);
      }
      expect(sources, [source]);
      expect(steps.single.resultNumbers, [1]);
      plannedWrite = true;
      return AssistantReply('Review the result.',
          action: AssistantAction(
            'Save to Tech',
            'A result',
            () async {
              committed = true;
              return 'Saved';
            },
          ));
    });
    final result = await agent.run(
      initial: initial,
      previousSources: [],
      previousEvidence: null,
      cancelled: () => false,
      reconsider: (reply) async {
        expect(reply.sources, [source]);
        return decodeAssistantToolPlan(
          '{"calls":[{"tool":"saveSources","category":"Tech","results":[1]}],"continue":true}',
          [],
        );
      },
    );
    expect(result.searched, isTrue);
    expect(result.reply.sources, [source]);
    expect(plannedWrite, isTrue);
    expect(committed, isFalse);
    await result.reply.action!.run();
    expect(committed, isTrue);
  });

  test('online search parses and labels public RSS results', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'news.google.com');
      expect(request.url.queryParameters['q'], 'clean energy');
      return http.Response('''
<rss><channel><item><title>Energy &amp; storage</title>
<link>https://news.google.com/rss/articles/story?x=1&amp;y=2</link>
<source>Example News</source><pubDate>Sat, 05 Dec 2026</pubDate>
</item><item><title>Ignore this</title><link>file:///etc/hosts</link></item>
</channel></rss>
''', 200);
    });
    final results =
        await AssistantWebSearch(client).search('clean energy', news: true);
    expect(results.provider, 'Google News');
    expect(results.sources.single.title, 'Energy & storage');
    expect(results.sources.single.url.queryParameters['y'], '2');
    expect(results.sources.single.snippet, contains('Example News'));
  });

  test('Brave requests send a key only to the selected search provider',
      () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'api.search.brave.com');
      expect(request.url.path, '/res/v1/web/search');
      expect(request.headers['X-Subscription-Token'], 'test-key');
      return http.Response('''
{"web":{"results":[{"title":"Example","url":"https://example.com/article","description":"<b>A</b> source"}]}}
''', 200);
    });
    final results = await AssistantWebSearch(client).search(
      'test',
      news: false,
      braveKey: 'test-key',
    );
    expect(results.sources.single.snippet, 'A source');
  });

  test('keyless general search parses DuckDuckGo results', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'html.duckduckgo.com');
      expect(request.url.path, '/html/');
      expect(request.url.queryParameters['q'], 'Indian Railways');
      return http.Response('''
<div class="result">
  <a class="result__a" href="https://duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Frail&rut=x">Rail service updates</a>
  <a class="result__snippet">New service announced</a>
</div>
''', 200);
    });
    final results =
        await AssistantWebSearch(client).search('Indian Railways', news: false);
    expect(results.provider, 'DuckDuckGo');
    expect(results.sources.single.title, 'Rail service updates');
    expect(results.sources.single.url, Uri.parse('https://example.com/rail'));
    expect(results.sources.single.snippet, 'New service announced');
  });

  test('keyless web search falls back when DuckDuckGo blocks the request',
      () async {
    final client = MockClient((request) async {
      if (request.url.host == 'html.duckduckgo.com') {
        return http.Response('<html>challenge</html>', 202);
      }
      expect(request.url.host, 'news.google.com');
      return http.Response('''
<rss><channel><item><title>Railway update</title>
<link>https://example.com/railway</link><source>Example</source>
</item></channel></rss>
''', 200);
    });
    final results =
        await AssistantWebSearch(client).search('Indian Railways', news: false);
    expect(results.provider, 'Google News');
    expect(results.sources.single.title, 'Railway update');
  });

  test(
      'saving search results writes only after confirmation and skips duplicates',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('velion_assistant_');
    Hive.init(directory.path);
    Hive.registerAdapter(NewsArticleAdapter());
    await Hive.openBox<NewsArticle>('newsArticles');
    await Hive.openBox<String>('newsCategories');
    addTearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });

    final news = NewsRepository();
    final client = MockClient((_) async => http.Response('', 500));
    final assistant = VelionAssistant(
      news,
      DocRepository(),
      SettingsService(),
      AssistantWebSearch(client),
    );
    final appHelp = await assistant.run((
      intent: AssistantIntent.appHelp,
      query: 'Where can I manage categories?',
      category: null,
      resultNumbers: null,
    ));
    expect(appHelp.synthesize, isFalse);
    expect(appHelp.text, VelionAssistant.appGuide);
    expect(appHelp.text, contains('Choose Velion Docs when sharing a file'));
    expect(appHelp.action, isNull);
    expect(news.categories, ['general']);

    final create = await assistant.run((
      intent: AssistantIntent.createCategory,
      query: 'Science',
      category: null,
      resultNumbers: null,
    ));
    expect(news.categories, ['general']);
    await create.action!.run();

    final urls = [
      AssistantSource('One', Uri.parse('https://example.com/one')),
      AssistantSource('Two', Uri.parse('https://example.com/two')),
      AssistantSource('Three', Uri.parse('https://example.com/three')),
    ];
    final citySave = await assistant.runPlan([
      (
        intent: AssistantIntent.createCategory,
        query: 'City Tech',
        category: null,
        resultNumbers: null,
      ),
      (
        intent: AssistantIntent.saveSources,
        query: '',
        category: 'City Tech',
        resultNumbers: [1, 2, 3],
      ),
    ], previousSources: urls);
    expect(citySave.action!.label, 'Create City Tech and save');
    expect(news.categories, isNot(contains('City Tech')));
    expect(await citySave.action!.run(), 'Saved 3 to City Tech.');
    expect((await news.getArticlesByCategory('City Tech')), hasLength(3));
    for (final article in await news.getArticlesByCategory('City Tech')) {
      await news.deleteArticle(article.id);
    }

    final implicitCategorySave = await assistant.run(
      (
        intent: AssistantIntent.saveSources,
        query: '',
        category: 'Field Notes',
        resultNumbers: [2],
      ),
      previousSources: urls,
    );
    expect(implicitCategorySave.action!.label, 'Create Field Notes and save');
    expect(news.categories, isNot(contains('Field Notes')));
    expect(await implicitCategorySave.action!.run(), 'Saved 1 to Field Notes.');
    expect(await news.getArticlesByCategory('Field Notes'), hasLength(1));
    for (final article in await news.getArticlesByCategory('Field Notes')) {
      await news.deleteArticle(article.id);
    }

    final combined = await assistant.runPlan([
      (
        intent: AssistantIntent.createCategory,
        query: 'demo',
        category: null,
        resultNumbers: null,
      ),
      (
        intent: AssistantIntent.saveSources,
        query: '',
        category: 'demo',
        resultNumbers: [1, 2, 3],
      ),
    ], previousSources: urls);
    expect(news.categories, isNot(contains('demo')));
    expect((await news.getAllArticles()), isEmpty);
    expect(combined.action!.label, 'Create demo and save');
    expect(await combined.action!.run(), 'Saved 3 to demo.');
    expect(await news.getArticlesByCategory('demo'), hasLength(3));
    for (final article in await news.getAllArticles()) {
      await news.deleteArticle(article.id);
    }

    final summary = await assistant.runPlan(
      [
        (
          intent: AssistantIntent.summarizeSources,
          query: '',
          category: null,
          resultNumbers: null,
        )
      ],
      previousSources: urls,
    );
    expect(summary.synthesize, isTrue);
    expect(summary.sources, urls);
    final weatherSummary = await assistant.runPlan(
      [
        (
          intent: AssistantIntent.summarizeSources,
          query: '',
          category: null,
          resultNumbers: null,
        )
      ],
      previousSources: urls,
      previousEvidence: 'Kolkata: 24 °C, partly cloudy.',
    );
    expect(weatherSummary.evidence, 'Kolkata: 24 °C, partly cloudy.');
    expect(weatherSummary.sources, isEmpty);

    final save = await assistant.run(
      (
        intent: AssistantIntent.saveSources,
        query: '',
        category: 'Science',
        resultNumbers: [1, 2],
      ),
      previousSources: urls,
    );
    expect(await news.getAllArticles(), isEmpty);
    expect(await save.action!.run(), 'Saved 2 to Science.');
    expect(await save.action!.run(), contains('2 already saved'));
    expect(
        (await news.getArticlesByCategory('Science'))
            .map((article) => article.title),
        unorderedEquals(['One', 'Two']));
  });
}
