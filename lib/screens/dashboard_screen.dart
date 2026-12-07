import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/doc_provider.dart';
import '../providers/news_provider.dart';
import '../widgets/app_destination_tile.dart';
import 'add_article_screen.dart';
import 'article_detail_screen.dart';
import 'doc/doc_home_screen.dart';
import 'news/news_home_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key, required this.onDiscover});

  final VoidCallback onDiscover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final recentArticles = ref.watch(articlesProvider);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _BrandHeader(),
                  const SizedBox(height: 28),
                  _WelcomeCard(onDiscover: onDiscover),
                  const SizedBox(height: 32),
                  Text('Your library', style: textTheme.titleLarge),
                  const SizedBox(height: 12),
                  AppDestinationTile(
                    title: 'Saved articles',
                    icon: Icons.article_outlined,
                    accent: const Color(0xFFA6AFFF),
                    subtitle: _countLabel(ref.watch(articleCountProvider)),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const NewsHomeScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  AppDestinationTile(
                    title: 'Documents',
                    icon: Icons.folder_outlined,
                    accent: const Color(0xFF79D6C6),
                    subtitle: _countLabel(ref.watch(docDocumentCountProvider)),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DocHomeScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text('Recently saved', style: textTheme.titleLarge),
                  const SizedBox(height: 12),
                  recentArticles.when(
                    data: (articles) {
                      if (articles.isEmpty) {
                        return AppDestinationTile(
                          title: 'Save your first article',
                          subtitle: 'Paste a link to start your reading list',
                          icon: Icons.add_link_rounded,
                          accent: const Color(0xFFA6AFFF),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const AddArticleScreen(),
                            ),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final article in articles.take(3))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: AppDestinationTile(
                                title: article.displayTitle,
                                subtitle: article.hostName,
                                icon: Icons.bookmark_outline_rounded,
                                accent: const Color(0xFFA6AFFF),
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        ArticleDetailScreen(article: article),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                    loading: () => const LinearProgressIndicator(),
                    error: (_, __) => const Text('Recent articles unavailable'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _countLabel(AsyncValue<int> count) => count.when(
      data: (total) => total == 1 ? '1 item' : '$total items',
      loading: () => 'Loading…',
      error: (_, __) => 'Count unavailable',
    );

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: const Color(0xFF222747),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF383F68)),
          ),
          child: const CustomPaint(painter: _VelionMark()),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            'VELION',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.5,
                ),
          ),
        ),
      ],
    );
  }
}

class _VelionMark extends CustomPainter {
  const _VelionMark();

  @override
  void paint(Canvas canvas, Size size) {
    // Use the same mark geometry as the brand artwork in logo.html.
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF8290FF), Color(0xFFF4F6FB)],
      ).createShader(const Rect.fromLTWH(0, 0, 100, 100))
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 14;
    canvas.drawPath(
      Path()
        ..moveTo(14, 14)
        ..lineTo(50, 86)
        ..lineTo(86, 14),
      paint,
    );
    paint.strokeWidth = 10;
    canvas.drawLine(const Offset(37, 39), const Offset(63, 39), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VelionMark oldDelegate) => false;
}

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard({required this.onDiscover});

  final VoidCallback onDiscover;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF262D54), Color(0xFF151927)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF343B5D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Welcome back',
              style: textTheme.headlineLarge?.copyWith(height: 1.15),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Keep the articles and documents that matter in one place.',
            style: textTheme.bodyMedium?.copyWith(
              color: const Color(0xFFCAD1E7),
            ),
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: onDiscover,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFBEC6FF),
              foregroundColor: const Color(0xFF181F42),
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Flexible(child: Text('Explore Velion')),
                const SizedBox(width: 8),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  textDirection: Directionality.of(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
