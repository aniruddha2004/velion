import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';
import '../models/news_article.dart';

class NewsRepository {
  static final NewsRepository _instance = NewsRepository._internal();
  factory NewsRepository() => _instance;
  NewsRepository._internal();

  final _uuid = const Uuid();
  final _removingCategories = <String>{};

  Future<Box<NewsArticle>> get _newsBox async {
    return Hive.box<NewsArticle>('newsArticles');
  }

  static const generalCategory = 'general';

  Box<String> get _categories => Hive.box<String>('newsCategories');

  List<String> get categories => [
        generalCategory,
        ..._categories.values.toList()
          ..sort(
            (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
          ),
      ];

  Stream<List<String>> watchCategories() =>
      _categories.watch().map((_) => categories);

  Future<void> migrateCategories() async {
    final available = categories.toSet();
    await _moveToGeneral((category) => !available.contains(category));
  }

  Future<void> createCategory(String input) async {
    final name = input.trim();
    if (name.isEmpty || name.length > 50) {
      throw const FormatException('Enter a category name of 1–50 characters.');
    }
    final key = name.toLowerCase();
    if (key == generalCategory || _categories.containsKey(key)) {
      throw const FormatException('That category already exists.');
    }
    await _categories.put(key, name);
  }

  Future<void> removeCategory(String category) async {
    final key = category.toLowerCase();
    if (_categories.get(key) != category ||
        !_removingCategories.add(category)) {
      return;
    }
    try {
      await _moveToGeneral((name) => name == category);
      await _categories.delete(key);
    } finally {
      _removingCategories.remove(category);
    }
  }

  Future<void> _moveToGeneral(bool Function(String) shouldMove) async {
    final box = await _newsBox;
    final updates = {
      for (final article in box.values)
        if (shouldMove(article.category))
          article.id: article.copyWith(category: generalCategory),
    };
    if (updates.isNotEmpty) await box.putAll(updates);
  }

  String _availableCategory(String? category) => category != null &&
          !_removingCategories.contains(category) &&
          (category == generalCategory ||
              _categories.get(category.toLowerCase()) == category)
      ? category
      : generalCategory;

  Future<List<NewsArticle>> getAllArticles() async {
    final box = await _newsBox;
    final articles = box.values.toList();
    articles.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return articles;
  }

  Future<List<NewsArticle>> getActiveArticles() async {
    final articles = await getAllArticles();
    return articles.where((a) => !a.isArchived).toList();
  }

  Future<List<NewsArticle>> getArchivedArticles() async {
    final articles = await getAllArticles();
    return articles.where((a) => a.isArchived).toList();
  }

  Future<List<NewsArticle>> getArticlesByCategory(String category) async {
    final articles = await getActiveArticles();
    return articles.where((a) => a.category == category).toList();
  }

  Future<List<NewsArticle>> getUnreadArticles() async {
    final articles = await getActiveArticles();
    return articles.where((a) => !a.isRead).toList();
  }

  Future<NewsArticle?> getArticleById(String id) async {
    final box = await _newsBox;
    return box.get(id);
  }

  Future<NewsArticle> addArticle({
    required String url,
    String? title,
    String? description,
    String? imageUrl,
    String? faviconUrl,
    String? siteName,
    String? category,
    String? fullContent,
  }) async {
    final box = await _newsBox;

    final article = NewsArticle(
      id: _uuid.v4(),
      url: url,
      title: title,
      description: description,
      imageUrl: imageUrl,
      faviconUrl: faviconUrl,
      siteName: siteName,
      addedAt: DateTime.now(),
      category: _availableCategory(category),
      fullContent: fullContent,
    );

    await box.put(article.id, article);
    return article;
  }

  Future<NewsArticle?> updateArticle(
    String id,
    NewsArticle Function(NewsArticle) applyUpdate,
  ) async {
    final box = await _newsBox;
    final current = box.get(id);
    if (current == null) return null;
    final updated = applyUpdate(current);
    await box.put(id, updated);
    return updated;
  }

  Future<void> markAsRead(String id) async {
    final box = await _newsBox;
    final article = box.get(id);
    if (article != null) {
      article.isRead = true;
      await article.save();
    }
  }

  Future<void> markAsUnread(String id) async {
    final box = await _newsBox;
    final article = box.get(id);
    if (article != null) {
      article.isRead = false;
      await article.save();
    }
  }

  Future<void> archiveArticle(String id) async {
    final box = await _newsBox;
    final article = box.get(id);
    if (article != null) {
      article.isArchived = true;
      await article.save();
    }
  }

  Future<void> unarchiveArticle(String id) async {
    final box = await _newsBox;
    final article = box.get(id);
    if (article != null) {
      article.isArchived = false;
      await article.save();
    }
  }

  Future<void> changeCategory(String id, String newCategory) async {
    final box = await _newsBox;
    final article = box.get(id);
    if (article != null) {
      article.category = _availableCategory(newCategory);
      await article.save();
    }
  }

  Future<void> deleteArticle(String id) async {
    final box = await _newsBox;
    await box.delete(id);
  }

  Future<bool> articleExists(String url) async {
    final articles = await getAllArticles();
    return articles.any((a) => a.url == url);
  }

  Future<int> getArticleCount() async {
    final articles = await getActiveArticles();
    return articles.length;
  }

  Future<int> getUnreadCount() async {
    final articles = await getActiveArticles();
    return articles.where((a) => !a.isRead).length;
  }

  Future<int> getCategoryCount(String category) async {
    final articles = await getActiveArticles();
    return articles.where((a) => a.category == category).length;
  }

  Future<int> getArchivedCount() async {
    final articles = await getArchivedArticles();
    return articles.length;
  }

  Future<List<NewsArticle>> searchArticles(String query) async {
    final articles = await getAllArticles();
    final lowerQuery = query.toLowerCase();
    return articles.where((article) {
      final titleMatch =
          article.title?.toLowerCase().contains(lowerQuery) ?? false;
      final descMatch =
          article.description?.toLowerCase().contains(lowerQuery) ?? false;
      final urlMatch = article.url.toLowerCase().contains(lowerQuery);
      final siteMatch =
          article.siteName?.toLowerCase().contains(lowerQuery) ?? false;
      return titleMatch || descMatch || urlMatch || siteMatch;
    }).toList();
  }
}
