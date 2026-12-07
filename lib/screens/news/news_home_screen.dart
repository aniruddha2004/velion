import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/news_article.dart';
import '../../providers/news_provider.dart';
import '../../widgets/app_page_header.dart';
import '../../widgets/link_preview_card.dart';
import '../../widgets/news_category_picker.dart';
import '../add_article_screen.dart';
import '../article_detail_screen.dart';

class NewsHomeScreen extends ConsumerStatefulWidget {
  const NewsHomeScreen({super.key});

  @override
  ConsumerState<NewsHomeScreen> createState() => _NewsHomeScreenState();
}

class _NewsHomeScreenState extends ConsumerState<NewsHomeScreen> {
  static const _contentInset = 24.0;

  final _searchController = TextEditingController();
  String _searchQuery = '';
  String _category = '';
  bool _archived = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _invalidateAll() {
    ref.invalidate(articlesProvider);
    ref.invalidate(articleSearchProvider);
    ref.invalidate(archivedArticlesProvider);
    ref.invalidate(unreadArticlesProvider);
    ref.invalidate(articleCountProvider);
    ref.invalidate(unreadCountProvider);
    ref.invalidate(archivedCountProvider);
  }

  void _showDeleteConfirmation(NewsArticle article) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF161A24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title:
            const Text('Delete Article', style: TextStyle(color: Colors.white)),
        content: const Text(
          'This will permanently remove the article. Are you sure?',
          style: TextStyle(color: Color(0xFFA6ADBD)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(context);
              await ref.read(newsRepositoryProvider).deleteArticle(article.id);
              _invalidateAll();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Article deleted')),
                );
              }
            },
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFF5252)),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
  }

  Future<void> _showCategoryPicker(NewsArticle article) async {
    final selected = await pickNewsCategory(
      context,
      title: 'Move article to category',
      selected: article.category,
    );
    if (!mounted || selected == null || selected == article.category) return;
    await ref.read(newsRepositoryProvider).changeCategory(article.id, selected);
    if (mounted) _invalidateAll();
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(newsCategoriesProvider).valueOrNull;
    final category = categories?.contains(_category) == true ? _category : '';
    final searching = _searchQuery.isNotEmpty;
    final provider = searching
        ? articleSearchProvider(_searchQuery)
        : _archived
            ? archivedArticlesProvider
            : articlesProvider;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Header
            const AppPageHeader(
              title: 'News Feed',
              subtitle: 'Your saved articles and stories',
              icon: Icons.article_outlined,
              padding: EdgeInsets.fromLTRB(_contentInset, 20, _contentInset, 0),
            ),
            const SizedBox(height: 20),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _contentInset),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final selected = await pickNewsCategory(
                          context,
                          title: 'Filter by category',
                          selected: category,
                          includeAll: true,
                        );
                        if (!mounted || selected == null) return;
                        setState(() {
                          _category = selected;
                          _archived = false;
                        });
                      },
                      child: Row(
                        children: [
                          const Icon(Icons.folder_outlined, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _archived
                                  ? 'Archived'
                                  : newsCategoryLabel(category),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Icon(Icons.expand_more),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _archived
                        ? 'Show active articles'
                        : 'Show archived articles',
                    onPressed: () => setState(() => _archived = !_archived),
                    icon: Icon(
                        _archived ? Icons.archive : Icons.archive_outlined),
                  ),
                  IconButton(
                    tooltip: 'Manage categories',
                    onPressed: () => manageNewsCategories(context),
                    icon: const Icon(Icons.create_new_folder_outlined),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Search Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _contentInset),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF161A24),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF1E2331)),
                ),
                child: TextField(
                  controller: _searchController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Search articles...',
                    hintStyle: const TextStyle(color: Color(0xFFA6ADBD)),
                    prefixIcon:
                        const Icon(Icons.search, color: Color(0xFFA6ADBD)),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear,
                                color: Color(0xFFA6ADBD)),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _searchQuery = '';
                              });
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                  ),
                  onChanged: (value) {
                    setState(() {
                      _searchQuery = value;
                    });
                  },
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Article lists or Search Results
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: _contentInset),
                child: _buildArticleList(
                  provider,
                  category: _archived ? '' : category,
                  isArchivedTab: _archived,
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: !_archived
          ? FloatingActionButton(
              onPressed: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                      builder: (_) => AddArticleScreen(
                            initialCategory: category.isEmpty
                                ? generalNewsCategory
                                : category,
                          )),
                );
                if (mounted && result == true) _invalidateAll();
              },
              heroTag: 'addBtn',
              child: const Icon(Icons.add_rounded, size: 28),
            )
          : null,
    );
  }

  Widget _buildArticleList(FutureProvider<List<NewsArticle>> provider,
      {required String category, required bool isArchivedTab}) {
    final theme = Theme.of(context);
    return Consumer(
      builder: (context, ref, _) {
        final articlesAsync = ref.watch(provider);
        return RefreshIndicator(
          onRefresh: () async => _invalidateAll(),
          color: const Color(0xFF6878FF),
          backgroundColor: const Color(0xFF161A24),
          child: articlesAsync.when(
            data: (results) {
              final articles = results
                  .where((article) =>
                      article.isArchived == isArchivedTab &&
                      (category.isEmpty || article.category == category))
                  .toList();
              if (articles.isEmpty) {
                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 80),
                      child: Column(
                        children: [
                          Icon(
                              isArchivedTab
                                  ? Icons.archive_outlined
                                  : Icons.article_outlined,
                              size: 72,
                              color: const Color(0xFF2A2C38)),
                          const SizedBox(height: 20),
                          Text(
                            _searchQuery.isNotEmpty
                                ? 'No matching articles'
                                : isArchivedTab
                                    ? 'No archived articles'
                                    : 'No articles yet',
                            style: theme.textTheme.titleMedium
                                ?.copyWith(color: const Color(0xFFA6ADBD)),
                          ),
                          if (isArchivedTab) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Archive articles to see them here',
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: const Color(0xFFA6ADBD)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              }
              return ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: articles.length,
                itemBuilder: (context, index) {
                  final article = articles[index];
                  // Check if this specific article is being fetched
                  final addArticleState = ref.watch(addArticleProvider);
                  final isLoading =
                      addArticleState.isArticleLoading(article.id);

                  return LinkPreviewCard(
                    article: article,
                    isLoading: isLoading,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) =>
                            ArticleDetailScreen(article: article),
                      ),
                    ),
                    onArchive: isArchivedTab
                        ? () async {
                            await ref
                                .read(newsRepositoryProvider)
                                .unarchiveArticle(article.id);
                            _invalidateAll();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text('Article unarchived')),
                              );
                            }
                          }
                        : () async {
                            await ref
                                .read(newsRepositoryProvider)
                                .archiveArticle(article.id);
                            _invalidateAll();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text('Article archived')),
                              );
                            }
                          },
                    onDelete: () => _showDeleteConfirmation(article),
                    onChangeCategory: () => _showCategoryPicker(article),
                    isArchived: isArchivedTab,
                  );
                },
              );
            },
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(40),
                child: CircularProgressIndicator(color: Color(0xFF6878FF)),
              ),
            ),
            error: (_, __) => const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}
