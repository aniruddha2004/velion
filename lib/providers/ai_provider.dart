import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/objectbox_service.dart';
import '../services/article_ai_service.dart';
import 'settings_provider.dart';

final objectBoxServiceProvider = Provider((ref) => ObjectBoxService());

final articleAiServiceProvider = Provider((ref) {
  final settings = ref.watch(settingsServiceProvider);
  final objectBox = ref.watch(objectBoxServiceProvider);
  return ArticleAiService(settings, objectBox);
});
