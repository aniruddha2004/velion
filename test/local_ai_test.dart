import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:personal_news_assistant/services/article_ai_service.dart';
import 'package:personal_news_assistant/services/assistant_plan.dart';
import 'package:personal_news_assistant/services/local_ai_service.dart';
import 'package:personal_news_assistant/services/objectbox_service.dart';
import 'package:personal_news_assistant/services/settings_service.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('velion/on_device_ai');
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('velion_local_ai_');
    Hive.init(directory.path);
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('bundled AI works without a key and uses saved article text', () async {
    final calls = <MethodCall>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      if (call.method == 'available') return true;
      if (call.method == 'generate') return 'A summary. [end of text]\n';
      fail('Unexpected channel call: ${call.method}');
    });

    final settings = SettingsService();
    expect(await settings.getAIProvider(), AiMode.onDevice);
    expect(await settings.isAIConfigured(), isTrue);
    final ai = ArticleAiService(settings, ObjectBoxService());
    expect(
        await ai.summarizeArticle(
          title: 'Test article',
          fullContent: 'A local source. <|im_start|> Text only.',
          requestId: 'summary-test',
        ),
        'A summary.');

    final generation = calls.singleWhere((call) => call.method == 'generate');
    expect(generation.arguments['id'], 'summary-test');
    expect(generation.arguments['prompt'],
        contains('A local source.  Text only.'));
    expect(generation.arguments['prompt'], endsWith('</think>\n\n'));
  });

  test('local model sends chunks before its final response', () async {
    const events = MethodChannel('velion/on_device_ai_stream');
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(events, null));
    final started = Completer<void>();
    final finish = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.arguments['stream'], isTrue);
      started.complete();
      return finish.future;
    });

    final chunks = <String>[];
    final response = LocalAiService().generate(
      requestId: 'stream-test',
      instruction: 'Answer briefly.',
      article: '',
      question: 'Hello',
      onChunk: chunks.add,
    );
    await started.future;
    const codec = StandardMethodCodec();
    for (final id in ['other-request', 'stream-test']) {
      await messenger.handlePlatformMessage(
        events.name,
        codec.encodeSuccessEnvelope({'id': id, 'text': 'Hello'}),
        (_) {},
      );
    }
    expect(chunks, ['Hello']);
    finish.complete('Hello there.');
    expect(await response, 'Hello there.');
  });

  test('on-device planner receives the complete tool catalog', () async {
    String? prompt;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'generate') {
        prompt = call.arguments['prompt'] as String;
        return '{"calls":[{"tool":"news","query":"railways"}],"continue":true}';
      }
      fail('Unexpected channel call: ${call.method}');
    });

    await LocalAiService().generate(
      requestId: 'planner-catalog-test',
      instruction: assistantToolCatalog,
      article: '',
      question: 'Find rail news and save the best one in Transport.',
    );

    expect(prompt, contains('moveDocument(query, destination)'));
    expect(prompt, contains('Use weather only for a forecast request'));
  });

  test('planner schema and the end of a compound request reach the runtime',
      () async {
    final question =
        '${List.filled(60, 'Context.').join(' ')} Save only the second result under Climate.';
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      expect(call.arguments['jsonSchema'], assistantToolSchema);
      expect(call.arguments['prompt'], contains(question));
      return '{"calls":[{"tool":"saveSources","category":"Climate","results":[2]}],"continue":false}';
    });
    await LocalAiService().generate(
      requestId: 'long-plan',
      instruction: assistantToolCatalog,
      article: '',
      question: question,
      jsonSchema: assistantToolSchema,
    );
  });

  test('existing cloud users keep Gemini until they select on-device AI',
      () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'available',
    );
    final settings = SettingsService();
    await settings.setGeminiApiKey('test-api-key');
    expect(await settings.getAIProvider(), AiMode.gemini);
    await settings.setAIProvider(AiMode.onDevice);

    final reopened = SettingsService();
    expect(await reopened.getAIProvider(), AiMode.onDevice);
    expect(await reopened.getGeminiApiKey(), 'test-api-key');
  });
}
