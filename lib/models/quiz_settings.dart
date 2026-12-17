import 'dart:convert';
import 'dart:typed_data';

enum FloatingBtnShape {
  circle,
  rounded,
  pill,
  microDot,
  barVertical,
  barHorizontal,
  diamond,
  ring,
  ghost,
}

enum AnswerDisplayMode { dot, highlight, dotAndBadge, badge, card }

enum AnswerDotStyle { ringed, solid, hollowRing, crosshair, underline }

enum OverlayCorner { topLeft, topRight, bottomLeft, bottomRight }

enum AiProvider { gemini, openRouter, groq, customOpenAi }

class QuizTargetBox {
  const QuizTargetBox({
    required this.x,
    required this.y,
    required this.xmin,
    required this.ymin,
    required this.xmax,
    required this.ymax,
  });

  final double x;
  final double y;
  final double xmin;
  final double ymin;
  final double xmax;
  final double ymax;

  Map<String, double> toMap() => {
        'x': x,
        'y': y,
        'xmin': xmin,
        'ymin': ymin,
        'xmax': xmax,
        'ymax': ymax,
      };
}

class QuizSolveResult {
  const QuizSolveResult({
    required this.shortAnswer,
    required this.explanation,
    required this.targets,
    required this.latencyMs,
    required this.modelUsed,
    required this.timestampMs,
    this.totalTokens,
    this.error,
  });

  final String shortAnswer;
  final String explanation;
  final List<QuizTargetBox> targets;
  final int latencyMs;
  final String modelUsed;
  final int timestampMs;
  final int? totalTokens;
  final String? error;

  bool get ok => error == null && (shortAnswer.isNotEmpty || targets.isNotEmpty);
}

class QuizSettings {
  const QuizSettings({
    this.btnSizeDp = 50,
    this.btnThicknessDp = 8,
    this.btnCornerRadiusDp = 14,
    this.btnBorderWidthDp = 2,
    this.btnIconSizeSp = 16,
    this.btnOpacity = 0.88,
    this.btnColorValue = 0xFFE5A93C,
    this.btnShape = FloatingBtnShape.circle,
    this.btnIconText = '●',
    this.btnDoubleTap = false,
    this.btnSnapEdge = true,
    this.hideBtnOnAnswer = false,
    this.answerDisplayMode = AnswerDisplayMode.dot,
    this.answerDotStyle = AnswerDotStyle.ringed,
    this.answerColorValue = 0xFF4BBF8B,
    this.answerDotSizeDp = 16,
    this.answerStrokeWidthDp = 2,
    this.answerFillOpacity = 0.22,
    this.answerFontSizeSp = 14,
    this.answerOffsetYDp = 44,
    this.answerOpacity = 0.92,
    this.answerCorner = OverlayCorner.topRight,
    this.answerAutoHideMs = 6000,
    this.aiProvider = AiProvider.gemini,
    this.geminiApiKey = '',
    this.geminiModel = defaultFastModel,
    this.customBaseUrl = '',
  });

  static const String defaultFastModel = 'gemini-3.5-flash-lite';

  final int btnSizeDp;
  final int btnThicknessDp;
  final int btnCornerRadiusDp;
  final int btnBorderWidthDp;
  final int btnIconSizeSp;
  final double btnOpacity;
  final int btnColorValue;
  final FloatingBtnShape btnShape;
  final String btnIconText;
  final bool btnDoubleTap;
  final bool btnSnapEdge;
  final bool hideBtnOnAnswer;

  final AnswerDisplayMode answerDisplayMode;
  final AnswerDotStyle answerDotStyle;
  final int answerColorValue;
  final int answerDotSizeDp;
  final int answerStrokeWidthDp;
  final double answerFillOpacity;
  final int answerFontSizeSp;
  final int answerOffsetYDp;
  final double answerOpacity;
  final OverlayCorner answerCorner;
  final int answerAutoHideMs;

  final AiProvider aiProvider;
  final String geminiApiKey;
  final String geminiModel;
  final String customBaseUrl;

  double get answerAutoHideSec => answerAutoHideMs / 1000.0;

  /// Preconfigured obfuscated default key carried over from LinkFlowHub.
  static String get embeddedDefaultKey {
    const mask = <int>[
      0x5A, 0xA3, 0x3F, 0x91, 0xC7, 0x24, 0xE8, 0x6D, 0x19, 0x73, 0xB5, 0x4E,
    ];
    const enc =
        'G/IR0KUcuiMvOeB7HZF+0Pdj3SdvRd5+FMx35P5FjAlzFtgBKels5opP0QBaA9YbA9RR+5Y=';
    final raw = base64Decode(enc);
    final out = Uint8List(raw.length);
    for (var i = 0; i < raw.length; i++) {
      out[i] = raw[i] ^ mask[i % mask.length];
    }
    return utf8.decode(out);
  }

  String get effectiveApiKey {
    final trimmed = geminiApiKey.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return aiProvider == AiProvider.gemini ? embeddedDefaultKey : '';
  }

  String get defaultModelForProvider => switch (aiProvider) {
        AiProvider.gemini => 'gemini-3.5-flash-lite',
        AiProvider.openRouter => 'google/gemini-2.0-flash-lite-001',
        AiProvider.groq => 'meta-llama/llama-4-scout-17b-16e-instruct',
        AiProvider.customOpenAi => 'gpt-4o-mini',
      };

  QuizSettings copyWith({
    int? btnSizeDp,
    int? btnThicknessDp,
    int? btnCornerRadiusDp,
    int? btnBorderWidthDp,
    int? btnIconSizeSp,
    double? btnOpacity,
    int? btnColorValue,
    FloatingBtnShape? btnShape,
    String? btnIconText,
    bool? btnDoubleTap,
    bool? btnSnapEdge,
    bool? hideBtnOnAnswer,
    AnswerDisplayMode? answerDisplayMode,
    AnswerDotStyle? answerDotStyle,
    int? answerColorValue,
    int? answerDotSizeDp,
    int? answerStrokeWidthDp,
    double? answerFillOpacity,
    int? answerFontSizeSp,
    int? answerOffsetYDp,
    double? answerOpacity,
    OverlayCorner? answerCorner,
    int? answerAutoHideMs,
    AiProvider? aiProvider,
    String? geminiApiKey,
    String? geminiModel,
    String? customBaseUrl,
  }) {
    return QuizSettings(
      btnSizeDp: (btnSizeDp ?? this.btnSizeDp).clamp(16, 96),
      btnThicknessDp: (btnThicknessDp ?? this.btnThicknessDp).clamp(4, 28),
      btnCornerRadiusDp:
          (btnCornerRadiusDp ?? this.btnCornerRadiusDp).clamp(0, 48),
      btnBorderWidthDp:
          (btnBorderWidthDp ?? this.btnBorderWidthDp).clamp(0, 6),
      btnIconSizeSp: (btnIconSizeSp ?? this.btnIconSizeSp).clamp(8, 30),
      btnOpacity: (btnOpacity ?? this.btnOpacity).clamp(0.05, 1.0),
      btnColorValue: btnColorValue ?? this.btnColorValue,
      btnShape: btnShape ?? this.btnShape,
      btnIconText: btnIconText ?? this.btnIconText,
      btnDoubleTap: btnDoubleTap ?? this.btnDoubleTap,
      btnSnapEdge: btnSnapEdge ?? this.btnSnapEdge,
      hideBtnOnAnswer: hideBtnOnAnswer ?? this.hideBtnOnAnswer,
      answerDisplayMode: answerDisplayMode ?? this.answerDisplayMode,
      answerDotStyle: answerDotStyle ?? this.answerDotStyle,
      answerColorValue: answerColorValue ?? this.answerColorValue,
      answerDotSizeDp: (answerDotSizeDp ?? this.answerDotSizeDp).clamp(4, 48),
      answerStrokeWidthDp:
          (answerStrokeWidthDp ?? this.answerStrokeWidthDp).clamp(1, 8),
      answerFillOpacity:
          (answerFillOpacity ?? this.answerFillOpacity).clamp(0.0, 0.65),
      answerFontSizeSp:
          (answerFontSizeSp ?? this.answerFontSizeSp).clamp(10, 24),
      answerOffsetYDp:
          (answerOffsetYDp ?? this.answerOffsetYDp).clamp(0, 180),
      answerOpacity: (answerOpacity ?? this.answerOpacity).clamp(0.15, 1.0),
      answerCorner: answerCorner ?? this.answerCorner,
      answerAutoHideMs:
          (answerAutoHideMs ?? this.answerAutoHideMs).clamp(0, 300000),
      aiProvider: aiProvider ?? this.aiProvider,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      geminiModel: geminiModel ?? this.geminiModel,
      customBaseUrl: customBaseUrl ?? this.customBaseUrl,
    );
  }

  Map<String, Object?> toNativeStyleMap() {
    final cornerName = switch (answerCorner) {
      OverlayCorner.topLeft => 'top_left',
      OverlayCorner.topRight => 'top_right',
      OverlayCorner.bottomLeft => 'bottom_left',
      OverlayCorner.bottomRight => 'bottom_right',
    };
    return {
      'btnSizeDp': btnSizeDp,
      'btnThicknessDp': btnThicknessDp,
      'btnCornerRadiusDp': btnCornerRadiusDp,
      'btnBorderWidthDp': btnBorderWidthDp,
      'btnIconSizeSp': btnIconSizeSp,
      'btnOpacity': btnOpacity,
      'btnColor': btnColorValue,
      'btnShape': btnShape.name,
      'btnIconText': btnIconText,
      'btnDoubleTap': btnDoubleTap,
      'btnSnapEdge': btnSnapEdge,
      'hideBtnOnAnswer': hideBtnOnAnswer,
      'answerDisplayMode': answerDisplayMode.name,
      'answerDotStyle': answerDotStyle.name,
      'answerColor': answerColorValue,
      'answerDotSizeDp': answerDotSizeDp,
      'answerStrokeWidthDp': answerStrokeWidthDp,
      'answerFillOpacity': answerFillOpacity,
      'answerFontSizeSp': answerFontSizeSp,
      'answerOffsetYDp': answerOffsetYDp,
      'answerOpacity': answerOpacity,
      'answerCorner': cornerName,
      'answerAutoHideMs': answerAutoHideMs,
      'answerAutoHideSec': (answerAutoHideMs / 1000.0).round(),
    };
  }

  Map<String, Object?> toJson() => {
        'btnSizeDp': btnSizeDp,
        'btnThicknessDp': btnThicknessDp,
        'btnCornerRadiusDp': btnCornerRadiusDp,
        'btnBorderWidthDp': btnBorderWidthDp,
        'btnIconSizeSp': btnIconSizeSp,
        'btnOpacity': btnOpacity,
        'btnColorValue': btnColorValue,
        'btnShape': btnShape.name,
        'btnIconText': btnIconText,
        'btnDoubleTap': btnDoubleTap,
        'btnSnapEdge': btnSnapEdge,
        'hideBtnOnAnswer': hideBtnOnAnswer,
        'answerDisplayMode': answerDisplayMode.name,
        'answerDotStyle': answerDotStyle.name,
        'answerColorValue': answerColorValue,
        'answerDotSizeDp': answerDotSizeDp,
        'answerStrokeWidthDp': answerStrokeWidthDp,
        'answerFillOpacity': answerFillOpacity,
        'answerFontSizeSp': answerFontSizeSp,
        'answerOffsetYDp': answerOffsetYDp,
        'answerOpacity': answerOpacity,
        'answerCorner': answerCorner.name,
        'answerAutoHideMs': answerAutoHideMs,
        'aiProvider': aiProvider.name,
        'geminiApiKey': geminiApiKey,
        'geminiModel': geminiModel,
        'customBaseUrl': customBaseUrl,
      };

  factory QuizSettings.fromJson(Map<String, dynamic> map) {
    final legacySec = (map['answerAutoHideSec'] as num?)?.toInt();
    final ms = (map['answerAutoHideMs'] as num?)?.toInt() ??
        (legacySec != null ? legacySec * 1000 : 6000);
    return QuizSettings(
      btnSizeDp: ((map['btnSizeDp'] as num?)?.toInt() ?? 50).clamp(16, 96),
      btnThicknessDp:
          ((map['btnThicknessDp'] as num?)?.toInt() ?? 8).clamp(4, 28),
      btnCornerRadiusDp:
          ((map['btnCornerRadiusDp'] as num?)?.toInt() ?? 14).clamp(0, 48),
      btnBorderWidthDp:
          ((map['btnBorderWidthDp'] as num?)?.toInt() ?? 2).clamp(0, 6),
      btnIconSizeSp:
          ((map['btnIconSizeSp'] as num?)?.toInt() ?? 16).clamp(8, 30),
      btnOpacity:
          ((map['btnOpacity'] as num?)?.toDouble() ?? 0.88).clamp(0.05, 1.0),
      btnColorValue: (map['btnColorValue'] as num?)?.toInt() ?? 0xFFE5A93C,
      btnShape: FloatingBtnShape.values.firstWhere(
        (e) => e.name == map['btnShape'],
        orElse: () => FloatingBtnShape.circle,
      ),
      btnIconText: (map['btnIconText'] as String?) ?? '●',
      btnDoubleTap: (map['btnDoubleTap'] as bool?) ?? false,
      btnSnapEdge: (map['btnSnapEdge'] as bool?) ?? true,
      hideBtnOnAnswer: (map['hideBtnOnAnswer'] as bool?) ?? false,
      answerDisplayMode: AnswerDisplayMode.values.firstWhere(
        (e) => e.name == map['answerDisplayMode'],
        orElse: () => AnswerDisplayMode.dot,
      ),
      answerDotStyle: AnswerDotStyle.values.firstWhere(
        (e) => e.name == map['answerDotStyle'],
        orElse: () => AnswerDotStyle.ringed,
      ),
      answerColorValue: (map['answerColorValue'] as num?)?.toInt() ?? 0xFF4BBF8B,
      answerDotSizeDp:
          ((map['answerDotSizeDp'] as num?)?.toInt() ?? 16).clamp(4, 48),
      answerStrokeWidthDp:
          ((map['answerStrokeWidthDp'] as num?)?.toInt() ?? 2).clamp(1, 8),
      answerFillOpacity: ((map['answerFillOpacity'] as num?)?.toDouble() ?? 0.22)
          .clamp(0.0, 0.65),
      answerFontSizeSp:
          ((map['answerFontSizeSp'] as num?)?.toInt() ?? 14).clamp(10, 24),
      answerOffsetYDp:
          ((map['answerOffsetYDp'] as num?)?.toInt() ?? 44).clamp(0, 180),
      answerOpacity:
          ((map['answerOpacity'] as num?)?.toDouble() ?? 0.92).clamp(0.15, 1.0),
      answerCorner: OverlayCorner.values.firstWhere(
        (e) => e.name == map['answerCorner'],
        orElse: () => OverlayCorner.topRight,
      ),
      answerAutoHideMs: ms.clamp(0, 300000),
      aiProvider: AiProvider.values.firstWhere(
        (e) => e.name == map['aiProvider'],
        orElse: () => AiProvider.gemini,
      ),
      geminiApiKey: (map['geminiApiKey'] as String?) ?? '',
      geminiModel: () {
        final raw = (map['geminiModel'] as String?) ?? defaultFastModel;
        if (raw == 'gemini-2.5-flash-lite' || raw == 'gemini-2.0-flash-lite') {
          return defaultFastModel;
        }
        return raw;
      }(),
      customBaseUrl: (map['customBaseUrl'] as String?) ?? '',
    );
  }
}
