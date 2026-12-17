import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/quiz_settings.dart';

class QuizAiService {
  QuizAiService({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const List<String> fallbackModels = [
    'gemini-3.5-flash-lite',
    'gemini-3.1-flash-lite',
    'gemini-flash-lite-latest',
    'gemini-flash-latest',
  ];

  static const String compactPrompt =
      'Solve the quiz/test on this screenshot. Return ONLY minified JSON without markdown: '
      '{"shortAnswer":"letter+value (e.g. Б) 1991)","explanation":"1 short sentence in Ukrainian",'
      '"targets":[{"box_2d":[ymin,xmin,ymax,xmax]}]}. '
      'Each box_2d must tightly bound the exact correct answer option row/button on the image in 0..1000 coordinates [ymin,xmin,ymax,xmax].';

  static Map<String, dynamic> buildSolvePayload(Uint8List jpegBytes) {
    return {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': compactPrompt},
            {
              'inlineData': {
                'mimeType': 'image/jpeg',
                'data': base64Encode(jpegBytes),
              },
            },
          ],
        },
      ],
      'safetySettings': const [
        {'category': 'HARM_CATEGORY_HARASSMENT', 'threshold': 'BLOCK_NONE'},
        {'category': 'HARM_CATEGORY_HATE_SPEECH', 'threshold': 'BLOCK_NONE'},
        {
          'category': 'HARM_CATEGORY_SEXUALLY_EXPLICIT',
          'threshold': 'BLOCK_NONE',
        },
        {
          'category': 'HARM_CATEGORY_DANGEROUS_CONTENT',
          'threshold': 'BLOCK_NONE',
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'temperature': 0.0,
        'maxOutputTokens': 180,
        'thinkingConfig': {'thinkingLevel': 'MINIMAL'},
      },
    };
  }

  Future<QuizSolveResult> solveScreenshot({
    required Uint8List jpegBytes,
    required String apiKey,
    required String preferredModel,
    AiProvider provider = AiProvider.gemini,
    String customBaseUrl = '',
  }) async {
    final sw = Stopwatch()..start();
    final key = apiKey.trim();
    if (key.isEmpty) {
      return QuizSolveResult(
        shortAnswer: '',
        explanation: '',
        targets: const [],
        latencyMs: sw.elapsedMilliseconds,
        modelUsed: preferredModel,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        error: 'Вкажіть API-ключ у вкладці «Відповідь і ШІ»',
      );
    }

    if (provider != AiProvider.gemini) {
      return _solveOpenAiCompatible(
        jpegBytes: jpegBytes,
        apiKey: key,
        model: preferredModel.trim(),
        provider: provider,
        customBaseUrl: customBaseUrl.trim(),
        sw: sw,
      );
    }

    final modelsToTry = <String>[
      if (preferredModel.trim().isNotEmpty) preferredModel.trim(),
      ...fallbackModels.where((m) => m != preferredModel.trim()),
    ];

    final payload = buildSolvePayload(jpegBytes);
    String lastError = 'Не вдалося отримати відповідь';

    for (final model in modelsToTry) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(model)}:generateContent',
      );

      final headers = <String, String>{
        'Content-Type': 'application/json',
        'x-goog-api-key': key,
      };

      final reqBody = Map<String, dynamic>.from(payload);
      final genCfg = Map<String, dynamic>.from(
        payload['generationConfig'] as Map<String, dynamic>,
      );
      if (model.startsWith('gemini-2.0')) {
        genCfg.remove('thinkingConfig');
      } else if (model.startsWith('gemini-2.5')) {
        genCfg['thinkingConfig'] = {'thinkingBudget': 0};
      } else {
        genCfg['thinkingConfig'] = {'thinkingLevel': 'MINIMAL'};
      }
      reqBody['generationConfig'] = genCfg;

      try {
        final resp = await _http
            .post(uri, headers: headers, body: jsonEncode(reqBody))
            .timeout(const Duration(seconds: 12));

        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final parsed = parseModelResponse(
            resp.body,
            latencyMs: sw.elapsedMilliseconds,
            modelUsed: model,
          );
          if (parsed.ok) return parsed;
          lastError = parsed.error ?? 'Порожня відповідь моделі';
        } else {
          lastError = _formatHttpError(resp.statusCode, resp.body);
          if (resp.statusCode == 400 ||
              resp.statusCode == 404 ||
              resp.statusCode == 429 ||
              resp.statusCode == 503) {
            continue;
          }
          break;
        }
      } catch (e) {
        lastError = e.toString();
      }
    }

    return QuizSolveResult(
      shortAnswer: '',
      explanation: '',
      targets: const [],
      latencyMs: sw.elapsedMilliseconds,
      modelUsed: preferredModel,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      error: lastError,
    );
  }

  Future<QuizSolveResult> _solveOpenAiCompatible({
    required Uint8List jpegBytes,
    required String apiKey,
    required String model,
    required AiProvider provider,
    required String customBaseUrl,
    required Stopwatch sw,
  }) async {
    final endpoint = switch (provider) {
      AiProvider.openRouter => 'https://openrouter.ai/api/v1/chat/completions',
      AiProvider.groq => 'https://api.groq.com/openai/v1/chat/completions',
      AiProvider.customOpenAi => customBaseUrl.isNotEmpty
          ? (customBaseUrl.endsWith('/chat/completions')
              ? customBaseUrl
              : '${customBaseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions')
          : 'https://api.openai.com/v1/chat/completions',
      AiProvider.gemini => '',
    };

    final effectiveModel = model.isNotEmpty
        ? model
        : switch (provider) {
            AiProvider.openRouter => 'google/gemini-2.0-flash-lite-001',
            AiProvider.groq => 'meta-llama/llama-4-scout-17b-16e-instruct',
            _ => 'gpt-4o-mini',
          };

    final dataUrl = 'data:image/jpeg;base64,${base64Encode(jpegBytes)}';
    final body = {
      'model': effectiveModel,
      'temperature': 0.0,
      'max_tokens': 180,
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': compactPrompt},
            {
              'type': 'image_url',
              'image_url': {'url': dataUrl, 'detail': 'low'},
            },
          ],
        },
      ],
    };

    try {
      final resp = await _http
          .post(
            Uri.parse(endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $apiKey',
              if (provider == AiProvider.openRouter) ...{
                'HTTP-Referer': 'https://quizlens.app',
                'X-Title': 'QuizLens',
              },
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return parseOpenAiResponse(
          resp.body,
          latencyMs: sw.elapsedMilliseconds,
          modelUsed: effectiveModel,
        );
      }

      return QuizSolveResult(
        shortAnswer: '',
        explanation: '',
        targets: const [],
        latencyMs: sw.elapsedMilliseconds,
        modelUsed: effectiveModel,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        error: _formatHttpError(resp.statusCode, resp.body),
      );
    } catch (e) {
      return QuizSolveResult(
        shortAnswer: '',
        explanation: '',
        targets: const [],
        latencyMs: sw.elapsedMilliseconds,
        modelUsed: effectiveModel,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        error: e.toString(),
      );
    }
  }

  static String _formatHttpError(
    int statusCode,
    String body, {
    bool isVertex = false,
  }) {
    String detail = '';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['message'] is String) {
          detail = err['message'] as String;
        } else if (err is String) {
          detail = err;
        }
      }
    } catch (_) {}

    final lower = detail.toLowerCase();
    if (statusCode == 403 &&
        (lower.contains('billing') || isVertex || lower.contains('permission'))) {
      return 'HTTP 403: вбудований ключ вичерпав ліміт/вимагає білінг. Вставте свій безкоштовний ключ Gemini (aistudio.google.com) або Groq у вкладці «Відповідь і ШІ».';
    }
    if (statusCode == 401 || statusCode == 403) {
      return 'HTTP $statusCode: ключ відхилено${detail.isNotEmpty ? ' ($detail)' : ''}. Перевірте API-ключ у «Відповідь і ШІ».';
    }
    if (statusCode == 429) {
      return 'HTTP 429: перевищено ліміт запитів. Зачекайте кілька секунд або змініть модель.';
    }
    if (detail.isNotEmpty) {
      final short = detail.length > 140 ? '${detail.substring(0, 140)}...' : detail;
      return 'HTTP $statusCode: $short';
    }
    return 'HTTP $statusCode';
  }

  static QuizSolveResult parseOpenAiResponse(
    String rawBody, {
    required int latencyMs,
    required String modelUsed,
  }) {
    try {
      final decoded = jsonDecode(rawBody);
      final choices = decoded is Map ? decoded['choices'] : null;
      final usageMap = decoded is Map ? decoded['usage'] : null;
      final totalTokens =
          usageMap is Map ? (usageMap['total_tokens'] as num?) : null;
      if (choices is! List || choices.isEmpty) {
        return QuizSolveResult(
          shortAnswer: '',
          explanation: '',
          targets: const [],
          latencyMs: latencyMs,
          modelUsed: modelUsed,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          totalTokens: totalTokens?.toInt(),
          error: 'Немає відповіді від ШІ',
        );
      }
      final rawText =
          ((choices.first as Map?)?['message']?['content'] as String?) ?? '';
      return _parseAnswerJson(
        rawText,
        latencyMs: latencyMs,
        modelUsed: modelUsed,
        totalTokens: totalTokens?.toInt(),
      );
    } catch (e) {
      return QuizSolveResult(
        shortAnswer: '',
        explanation: '',
        targets: const [],
        latencyMs: latencyMs,
        modelUsed: modelUsed,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        error: 'Помилка розбору відповіді: $e',
      );
    }
  }

  static QuizSolveResult parseModelResponse(
    String rawBody, {
    required int latencyMs,
    required String modelUsed,
  }) {
    try {
      final decoded = jsonDecode(rawBody);
      final candidates = decoded is Map ? decoded['candidates'] : null;
      final usageMap = decoded is Map ? decoded['usageMetadata'] : null;
      final totalTokens =
          usageMap is Map ? (usageMap['totalTokenCount'] as num?) : null;
      if (candidates is! List || candidates.isEmpty) {
        return QuizSolveResult(
          shortAnswer: '',
          explanation: '',
          targets: const [],
          latencyMs: latencyMs,
          modelUsed: modelUsed,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          totalTokens: totalTokens?.toInt(),
          error: 'Немає відповіді від ШІ',
        );
      }

      final parts = (candidates.first as Map?)?['content']?['parts'];
      final rawText = (parts is List && parts.isNotEmpty)
          ? ((parts.first as Map?)?['text'] as String?) ?? ''
          : '';

      return _parseAnswerJson(
        rawText,
        latencyMs: latencyMs,
        modelUsed: modelUsed,
        totalTokens: totalTokens?.toInt(),
      );
    } catch (e) {
      return QuizSolveResult(
        shortAnswer: '',
        explanation: '',
        targets: const [],
        latencyMs: latencyMs,
        modelUsed: modelUsed,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        error: 'Помилка розбору JSON: $e',
      );
    }
  }

  static QuizSolveResult _parseAnswerJson(
    String rawText, {
    required int latencyMs,
    required String modelUsed,
    int? totalTokens,
  }) {
    var cleaned = rawText.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned.replaceFirst(RegExp(r'^```(?:json|JSON)?\s*'), '');
      cleaned = cleaned.replaceFirst(RegExp(r'\s*```$'), '').trim();
    }
    if (!cleaned.startsWith('{')) {
      final m = RegExp(r'\{[\s\S]*\}').firstMatch(cleaned);
      if (m != null) cleaned = m.group(0)!;
    }

    final obj = jsonDecode(cleaned);
    if (obj is! Map<String, dynamic>) {
      return QuizSolveResult(
        shortAnswer: rawText.trim(),
        explanation: '',
        targets: const [],
        latencyMs: latencyMs,
        modelUsed: modelUsed,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        totalTokens: totalTokens,
      );
    }

    final shortAnswer = (obj['shortAnswer'] as String?)?.trim() ?? '';
    final explanation = (obj['explanation'] as String?)?.trim() ?? '';
    final rawTargets = obj['targets'];
    final targets = <QuizTargetBox>[];
    if (rawTargets is List) {
      for (final item in rawTargets) {
        if (item is Map) {
          final box2d = item['box_2d'];
          if (box2d is List && box2d.length == 4) {
            final ymin = ((box2d[0] as num?)?.toDouble() ?? 500).clamp(0.0, 1000.0);
            final xmin = ((box2d[1] as num?)?.toDouble() ?? 200).clamp(0.0, 1000.0);
            final ymax = ((box2d[2] as num?)?.toDouble() ?? 560).clamp(0.0, 1000.0);
            final xmax = ((box2d[3] as num?)?.toDouble() ?? 800).clamp(0.0, 1000.0);
            final x = (xmin + xmax) / 2.0;
            final y = (ymin + ymax) / 2.0;
            targets.add(
              QuizTargetBox(
                x: x,
                y: y,
                xmin: xmin < xmax ? xmin : xmax,
                ymin: ymin < ymax ? ymin : ymax,
                xmax: xmax > xmin ? xmax : xmin,
                ymax: ymax > ymin ? ymax : ymin,
              ),
            );
            continue;
          }
          final x = (item['x'] as num?)?.toDouble() ?? 500;
          final y = (item['y'] as num?)?.toDouble() ?? 500;
          final xmin = (item['xmin'] as num?)?.toDouble() ?? (x - 180);
          final ymin = (item['ymin'] as num?)?.toDouble() ?? (y - 35);
          final xmax = (item['xmax'] as num?)?.toDouble() ?? (x + 180);
          final ymax = (item['ymax'] as num?)?.toDouble() ?? (y + 35);
          targets.add(
            QuizTargetBox(
              x: x.clamp(0, 1000),
              y: y.clamp(0, 1000),
              xmin: xmin.clamp(0, 1000),
              ymin: ymin.clamp(0, 1000),
              xmax: xmax.clamp(0, 1000),
              ymax: ymax.clamp(0, 1000),
            ),
          );
        } else if (item is List && item.length == 4) {
          final ymin = ((item[0] as num?)?.toDouble() ?? 500).clamp(0.0, 1000.0);
          final xmin = ((item[1] as num?)?.toDouble() ?? 200).clamp(0.0, 1000.0);
          final ymax = ((item[2] as num?)?.toDouble() ?? 560).clamp(0.0, 1000.0);
          final xmax = ((item[3] as num?)?.toDouble() ?? 800).clamp(0.0, 1000.0);
          targets.add(
            QuizTargetBox(
              x: (xmin + xmax) / 2.0,
              y: (ymin + ymax) / 2.0,
              xmin: xmin < xmax ? xmin : xmax,
              ymin: ymin < ymax ? ymin : ymax,
              xmax: xmax > xmin ? xmax : xmin,
              ymax: ymax > ymin ? ymax : ymin,
            ),
          );
        }
      }
    }

    return QuizSolveResult(
      shortAnswer: shortAnswer,
      explanation: explanation,
      targets: targets,
      latencyMs: latencyMs,
      modelUsed: modelUsed,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      totalTokens: totalTokens,
    );
  }
}
