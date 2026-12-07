import 'package:flutter/material.dart';

import '../widgets/app_destination_tile.dart';
import '../widgets/app_page_header.dart';
import 'assistant_screen.dart';
import 'doc/doc_home_screen.dart';
import 'news/news_home_screen.dart';

class DiscoverScreen extends StatelessWidget {
  const DiscoverScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const AppPageHeader(
              title: 'Discover',
              subtitle: 'Find your reading list, documents, and AI assistant.',
              icon: Icons.grid_view_outlined,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
              child: Column(
                children: [
                  AppDestinationTile(
                    title: 'News',
                    subtitle: 'Read and organize your saved links',
                    icon: Icons.article_outlined,
                    accent: const Color(0xFFA6AFFF),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const NewsHomeScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AppDestinationTile(
                    title: 'Documents',
                    subtitle: 'Browse and manage your files',
                    icon: Icons.folder_outlined,
                    accent: const Color(0xFF79D6C6),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DocHomeScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AppDestinationTile(
                    title: 'Chat',
                    subtitle: 'Ask Velion to search, explain, or organize',
                    icon: Icons.chat_bubble_outline_rounded,
                    accent: const Color(0xFFCEAAFF),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AssistantScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
