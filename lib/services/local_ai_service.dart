import 'package:flutter/services.dart';

class LocalAiService {
  static const _channel = MethodChannel('velion/on_device_ai');
  static final _events =
      const EventChannel('velion/on_device_ai_stream').receiveBroadcastStream();

  static Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<String> generate({
    required String requestId,
    required String instruction,
    required String article,
    required String question,
    String history = '',
    String? jsonSchema,
    void Function(String)? onChunk,
  }) async {
    String clean(String text, int maxLength) {
      final safe = text.replaceAll(RegExp(r'<\|[^<>]*\|>'), '');
      return String.fromCharCodes(safe.runes.take(maxLength));
    }

    final prompt = '<|im_start|>system\n${clean(instruction, 5000)}'
        '<|im_end|>\n<|im_start|>user\n'
        'Context:\n${clean(article, 3200)}\n\n'
        '${clean(history, 700)}\n'
        'Request: ${clean(question, 2000)}<|im_end|>\n'
        '<|im_start|>assistant\n<think>\n\n</think>\n\n';

    final subscription = onChunk == null
        ? null
        : _events.listen((event) {
            if (event is Map &&
                event['id'] == requestId &&
                event['text'] is String) {
              onChunk(event['text'] as String);
            }
          }, onError: (Object _) {
            // The final method response remains available if streaming fails.
          });
    String? answer;
    try {
      answer = await _channel.invokeMethod<String>('generate', {
        'id': requestId,
        'prompt': prompt,
        if (jsonSchema != null) 'jsonSchema': jsonSchema,
        if (onChunk != null) 'stream': true,
      });
    } finally {
      await subscription?.cancel();
    }
    final text = answer
        ?.replaceFirst(RegExp(r'^\s*<think>[\s\S]*?</think>'), '')
        .split('<|im_end|>')
        .first
        .replaceFirst(RegExp(r'\s*\[end of text\]\s*$'), '')
        .trim();
    if (text == null || text.isEmpty) {
      throw PlatformException(
        code: 'empty_response',
        message: 'The on-device model returned no answer.',
      );
    }
    return text;
  }

  Future<void> cancel(String requestId) async {
    try {
      await _channel.invokeMethod<void>('cancel', requestId);
    } on MissingPluginException {
      // The on-device runtime is available only on Android.
    }
  }
}
