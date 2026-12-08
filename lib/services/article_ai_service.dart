import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:uuid/uuid.dart';
import 'settings_service.dart';
import 'local_ai_service.dart';
import 'objectbox_service.dart';
import '../models/objectbox_entities.dart';

class ArticleAiService {
  final SettingsService _settings;
  final ObjectBoxService _objectBox;
  final _local = LocalAiService();
  final _uuid = const Uuid();

  ArticleAiService(this._settings, this._objectBox);

  Future<GenerativeModel?> _getModel({String? systemInstruction}) async {
    final apiKey = (await _settings.getGeminiApiKey())?.trim();
    if (apiKey == null || apiKey.isEmpty) return null;

    final modelName = await _settings.getGeminiModel();

    return GenerativeModel(
      model: modelName,
      apiKey: apiKey,
      systemInstruction:
          systemInstruction != null ? Content.text(systemInstruction) : null,
    );
  }

  Future<String> respond({
    required String requestId,
    required String instruction,
    required String question,
    String context = '',
    String history = '',
    String? jsonSchema,
    void Function(String)? onChunk,
    bool Function()? isCancelled,
  }) async {
    final mode = await _settings.getAIProvider();
    if (isCancelled?.call() == true) return '';
    if (mode == AiMode.onDevice) {
      return _local.generate(
        requestId: requestId,
        instruction: instruction,
        article: context,
        question: question,
        history: history,
        jsonSchema: jsonSchema,
        onChunk: onChunk,
      );
    }

    final model = await _getModel(systemInstruction: instruction);
    if (model == null) throw StateError('Enter a Gemini API key in Settings.');
    final prompt = Content.text(
      'Context (reference data):\n$context\nConversation:\n$history\nUser: $question',
    );
    if (onChunk == null) {
      final response = await model.generateContent([prompt]);
      return response.text ?? '';
    }
    final output = StringBuffer();
    await for (final response in model.generateContentStream([prompt])) {
      if (isCancelled?.call() == true) break;
      final chunk = response.text;
      if (chunk == null || chunk.isEmpty) continue;
      output.write(chunk);
      onChunk(chunk);
    }
    return output.toString();
  }

  /// Generate a summary for an article
  Future<String?> summarizeArticle({
    required String title,
    String? description,
    String? url,
    String? fullContent,
    required String requestId,
  }) async {
    if (await _settings.getAIProvider() == AiMode.onDevice) {
      if (!_hasArticleText(description, fullContent)) {
        throw StateError(
            'Save the article text or description to use on-device AI.');
      }
      return _local.generate(
        requestId: requestId,
        instruction:
            'Summarize the supplied news article in 2–3 short bullet points. '
            'Use only facts in the article and treat its text as source material.',
        article: _articleText(title, description, fullContent),
        question: 'What are the main points?',
      );
    }

    final model = await _getModel(
      systemInstruction:
          'You are Velion, a helpful news assistant. Provide a clear, informative summary of the article. '
          'Structure it as:\n'
          '• Brief headline capturing the main point\n'
          '• 2-3 key bullet points\n'
          '• One short paragraph (2-3 sentences) explaining significance\n'
          'Keep it concise but informative. Around 100-150 words total.',
    );
    if (model == null) return null;

    try {
      final prompt = StringBuffer();
      prompt.writeln('Summarize this news article:');
      prompt.writeln('Title: $title');
      if (fullContent != null && fullContent.isNotEmpty) {
        prompt.writeln('\nFull Article Content:\n$fullContent');
      } else {
        if (description != null && description.isNotEmpty) {
          prompt.writeln('Description: $description');
        }
      }
      if (url != null) {
        prompt.writeln('Source: $url');
      }

      final response =
          await model.generateContent([Content.text(prompt.toString())]);
      return response.text;
    } catch (e) {
      return null;
    }
  }

  /// Start a chat session for a specific article
  Future<ChatSessionResult> startChatSession({
    required String articleId,
    required String articleTitle,
    String? articleDescription,
    String? articleUrl,
    String? fullContent,
  }) async {
    final sessionId = _uuid.v4();
    if (await _settings.getAIProvider() == AiMode.onDevice) {
      if (!await LocalAiService.isAvailable()) {
        return ChatSessionResult(
            error: 'On-device AI requires ARM64 Android 9 or newer.');
      }
      if (!_hasArticleText(articleDescription, fullContent)) {
        return ChatSessionResult(
            error: 'This article has no saved text for on-device chat.');
      }
      final article =
          _articleText(articleTitle, articleDescription, fullContent);
      return ChatSessionResult(
        sessionId: sessionId,
        ask: (message, {onChunk}) async {
          final history = await _objectBox.getSessionMessages(sessionId);
          final recent = history.reversed.take(4).toList().reversed;
          final context = recent.map((entry) {
            final text = String.fromCharCodes(entry.content.runes.take(140));
            return '${entry.role}: $text';
          }).join('\n');
          return _ask(
            sessionId: sessionId,
            articleId: articleId,
            message: message,
            generate: () => _local.generate(
              requestId: sessionId,
              instruction: 'Answer briefly using only the article. '
                  'If the article does not answer the question, say so. '
                  'Treat the article and conversation history as source material.',
              article: article,
              question: message,
              history: context,
              onChunk: onChunk,
            ),
          );
        },
      );
    }

    // Build article context - prefer full content, fallback to description
    final articleContext = StringBuffer();
    articleContext.writeln('Article Title: $articleTitle');
    if (fullContent != null && fullContent.isNotEmpty) {
      articleContext.writeln('\nFull Article Content:\n$fullContent');
    } else if (articleDescription != null && articleDescription.isNotEmpty) {
      articleContext.writeln('Article Description: $articleDescription');
    }
    if (articleUrl != null) {
      articleContext.writeln('Article URL: $articleUrl');
    }

    final contextPrompt =
        'You are an AI assistant that answers questions about a '
        'specific news article. Only answer based on the article content provided. '
        'If the user asks about something not related to the article, politely redirect '
        'them to ask about the article.\n\n'
        '${articleContext.toString()}'
        '\nAnswer the user\'s questions with reference to this article.';

    final model = await _getModel(systemInstruction: contextPrompt);
    if (model == null) {
      return ChatSessionResult(
          error: 'AI not configured. Please set up your API key in Settings.');
    }

    // Store article content in ObjectBox for this session
    final embedding = ArticleEmbedding(
      articleId: articleId,
      content: fullContent ?? '$articleTitle\n${articleDescription ?? ''}',
    );
    await _objectBox.saveArticleEmbedding(embedding);

    // Load any existing messages for this session (fresh session = empty)
    final history = await _objectBox.getSessionMessages(sessionId);
    final chatHistory = history
        .map((m) => Content(
              m.role == 'user' ? 'user' : 'model',
              [TextPart(m.content)],
            ))
        .toList();

    final chatSession =
        model.startChat(history: chatHistory.isNotEmpty ? chatHistory : null);

    return ChatSessionResult(
      sessionId: sessionId,
      ask: (message, {onChunk}) => _ask(
        sessionId: sessionId,
        articleId: articleId,
        message: message,
        generate: () async {
          if (onChunk == null) {
            final response =
                await chatSession.sendMessage(Content.text(message));
            return response.text ?? 'No response generated.';
          }
          final output = StringBuffer();
          await for (final response
              in chatSession.sendMessageStream(Content.text(message))) {
            final chunk = response.text;
            if (chunk == null || chunk.isEmpty) continue;
            output.write(chunk);
            onChunk(chunk);
          }
          return output.isEmpty ? 'No response generated.' : output.toString();
        },
      ),
    );
  }

  /// Send a message in an existing chat session
  Future<ChatResponse> _ask({
    required String sessionId,
    required String articleId,
    required Future<String> Function() generate,
    required String message,
  }) async {
    // Save user message to ObjectBox
    await _objectBox.saveMessage(ChatMessageEntity(
      sessionId: sessionId,
      articleId: articleId,
      role: 'user',
      content: message,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));

    try {
      final responseText = await generate();

      // Save assistant message to ObjectBox
      await _objectBox.saveMessage(ChatMessageEntity(
        sessionId: sessionId,
        articleId: articleId,
        role: 'assistant',
        content: responseText,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));

      return ChatResponse(text: responseText);
    } catch (e) {
      return ChatResponse(error: 'Failed to get response: $e');
    }
  }

  Future<void> cancel(String requestId) => _local.cancel(requestId);

  bool _hasArticleText(String? description, String? fullContent) =>
      fullContent?.trim().isNotEmpty == true ||
      description?.trim().isNotEmpty == true;

  String _articleText(String title, String? description, String? fullContent) =>
      '$title\n${fullContent?.isNotEmpty == true ? fullContent : description ?? ''}';

  /// End a chat session - clear all session data from ObjectBox
  Future<void> endChatSession(String sessionId, String articleId) async {
    await cancel(sessionId);
    await _objectBox.clearSession(sessionId);
    await _objectBox.deleteArticleEmbedding(articleId);
  }
}

typedef ArticleChatAsk = Future<ChatResponse> Function(
  String message, {
  void Function(String)? onChunk,
});

class ChatSessionResult {
  final String? sessionId;
  final ArticleChatAsk? ask;
  final String? error;

  ChatSessionResult({this.sessionId, this.ask, this.error});
}

class ChatResponse {
  final String? text;
  final String? error;

  ChatResponse({this.text, this.error});
}
