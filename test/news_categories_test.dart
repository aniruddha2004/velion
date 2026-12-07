import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:personal_news_assistant/models/news_article.dart';
import 'package:personal_news_assistant/providers/news_provider.dart';
import 'package:personal_news_assistant/services/news_repository.dart';
import 'package:personal_news_assistant/widgets/news_category_picker.dart';

void main() {
  late Directory directory;
  final repository = NewsRepository();

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('velion_categories_');
    Hive.init(directory.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(NewsArticleAdapter());
    }
    await Hive.openBox<NewsArticle>('newsArticles');
    await Hive.openBox<String>('newsCategories');
  });

  tearDown(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('category migration and deletion retain active and archived articles',
      () async {
    final box = Hive.box<NewsArticle>('newsArticles');
    await box.put(
      'legacy',
      NewsArticle(
        id: 'legacy',
        url: 'https://example.com/old',
        addedAt: DateTime(2025),
        category: 'tech',
      ),
    );

    await repository.migrateCategories();
    expect(repository.categories, [generalNewsCategory]);
    expect((await repository.getArticleById('legacy'))!.category,
        generalNewsCategory);

    await repository.createCategory('  Research  ');
    await expectLater(
      repository.createCategory('research'),
      throwsFormatException,
    );
    final article = await repository.addArticle(
      url: 'https://example.com/research',
      category: 'Research',
    );
    await repository.archiveArticle(article.id);
    await Hive.box<String>('newsCategories').close();
    await Hive.openBox<String>('newsCategories');
    expect(repository.categories, [generalNewsCategory, 'Research']);

    await repository.removeCategory('Research');
    await repository.updateArticle(
      article.id,
      (current) => current.copyWith(title: 'Updated preview'),
    );

    final saved = (await repository.getArticleById(article.id))!;
    expect(saved.category, generalNewsCategory);
    expect(saved.isArchived, isTrue);
    expect(saved.displayTitle, 'Updated preview');
  });

  testWidgets('category picker scrolls and returns a custom category',
      (tester) async {
    final names = [
      generalNewsCategory,
      for (var i = 1; i <= 30; i++) 'Topic $i'
    ];
    String? selected;
    await tester.binding.setSurfaceSize(const Size(320, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          newsCategoriesProvider.overrideWith((ref) => Stream.value(names)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await pickNewsCategory(context,
                      title: 'Save article to category');
                },
                child: const Text('Choose'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Topic 30').hitTestable(), 180);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Topic 30'));
    await tester.pumpAndSettle();
    expect(selected, 'Topic 30');
    expect(tester.takeException(), isNull);
  });
}
