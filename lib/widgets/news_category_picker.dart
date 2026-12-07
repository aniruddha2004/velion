import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/news_provider.dart';
import '../services/news_repository.dart';

const generalNewsCategory = NewsRepository.generalCategory;

String newsCategoryLabel(String category) {
  if (category.isEmpty) return 'All articles';
  return category == generalNewsCategory ? 'General' : category;
}

Future<String?> pickNewsCategory(
  BuildContext context, {
  required String title,
  String selected = generalNewsCategory,
  bool includeAll = false,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _CategoryDialog(
        title: title,
        selected: selected,
        includeAll: includeAll,
      ),
    );

Future<void> manageNewsCategories(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const _CategoryDialog(
        title: 'Manage categories',
        managing: true,
      ),
    );

class _CategoryDialog extends ConsumerStatefulWidget {
  const _CategoryDialog({
    required this.title,
    this.selected = generalNewsCategory,
    this.includeAll = false,
    this.managing = false,
  });

  final String title;
  final String selected;
  final bool includeAll;
  final bool managing;

  @override
  ConsumerState<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends ConsumerState<_CategoryDialog> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _update(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not update categories.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(String category) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove “$category”?'),
        content: const Text('Articles in this category will move to General.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final repository = ref.read(newsRepositoryProvider);
    await _update(() async {
      await repository.removeCategory(category);
      if (!mounted) return;
      ref.invalidate(articlesProvider);
      ref.invalidate(archivedArticlesProvider);
      ref.invalidate(articleSearchProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(newsCategoriesProvider);
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.managing)
              TextField(
                controller: _name,
                enabled: !_busy,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => _add(),
                decoration: InputDecoration(
                  labelText: 'New category',
                  errorText: _error,
                  suffixIcon: IconButton(
                    tooltip: 'Add category',
                    onPressed: _busy ? null : _add,
                    icon: const Icon(Icons.add),
                  ),
                ),
              ),
            Flexible(
              child: categories.when(
                data: (names) => ListView(
                  shrinkWrap: true,
                  children: [
                    for (final name in [if (widget.includeAll) '', ...names])
                      ListTile(
                        title: Text(newsCategoryLabel(name)),
                        selected: !widget.managing && name == widget.selected,
                        leading: const Icon(Icons.folder_outlined),
                        trailing: widget.managing && name != generalNewsCategory
                            ? IconButton(
                                tooltip: 'Remove $name',
                                onPressed: _busy ? null : () => _remove(name),
                                icon: const Icon(Icons.delete_outline),
                              )
                            : !widget.managing && name == widget.selected
                                ? const Icon(Icons.check)
                                : null,
                        onTap: widget.managing
                            ? null
                            : () => Navigator.pop(context, name),
                      ),
                  ],
                ),
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => const Text('Could not load categories.'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.managing ? 'Done' : 'Cancel'),
        ),
      ],
    );
  }

  Future<void> _add() async {
    final repository = ref.read(newsRepositoryProvider);
    await _update(() async {
      await repository.createCategory(_name.text);
      if (mounted) _name.clear();
    });
  }
}
