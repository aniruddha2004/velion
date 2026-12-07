import 'package:hive/hive.dart';
import 'local_ai_service.dart';

enum AiMode { onDevice, gemini }

class SettingsService {
  static const _boxName = 'settings';
  static const _apiKeyKey = 'gemini_api_key';
  static const _modelKey = 'gemini_model';
  static const _providerKey = 'ai_provider';

  Box? _box;

  Future<Box> get _settingsBox async {
    _box ??= await Hive.openBox(_boxName);
    return _box!;
  }

  Future<String?> getGeminiApiKey() async {
    final box = await _settingsBox;
    return box.get(_apiKeyKey) as String?;
  }

  Future<void> setGeminiApiKey(String key) async {
    final box = await _settingsBox;
    await box.put(_apiKeyKey, key);
  }

  Future<String> getGeminiModel() async {
    final box = await _settingsBox;
    return box.get(_modelKey, defaultValue: 'gemini-2.5-flash') as String;
  }

  Future<void> setGeminiModel(String model) async {
    final box = await _settingsBox;
    await box.put(_modelKey, model);
  }

  Future<String?> getSearchApiKey() async {
    final box = await _settingsBox;
    return box.get('brave_search_api_key') as String?;
  }

  Future<void> setSearchApiKey(String key) async {
    final box = await _settingsBox;
    await box.put('brave_search_api_key', key.trim());
  }

  Future<AiMode> getAIProvider() async {
    final box = await _settingsBox;
    final selected = box.get(_providerKey);
    if (selected == AiMode.onDevice.name) return AiMode.onDevice;
    if (selected == AiMode.gemini.name) return AiMode.gemini;
    final key = await getGeminiApiKey();
    if (key?.trim().isNotEmpty == true) return AiMode.gemini;
    return await LocalAiService.isAvailable() ? AiMode.onDevice : AiMode.gemini;
  }

  Future<void> setAIProvider(AiMode provider) async {
    final box = await _settingsBox;
    await box.put(_providerKey, provider.name);
  }

  Future<bool> isAIConfigured() async {
    if (await getAIProvider() == AiMode.onDevice) {
      return LocalAiService.isAvailable();
    }
    final apiKey = await getGeminiApiKey();
    return apiKey?.trim().isNotEmpty == true;
  }
}
