import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/quiz_settings.dart';
import 'services/app_updater.dart';
import 'services/overlay_bridge.dart';
import 'services/quiz_ai_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const QuizLensApp());
}

class QuizTheme {
  static const Color bg = Color(0xFF0E0E10);
  static const Color surface = Color(0xFF17171B);
  static const Color elevated = Color(0xFF222228);
  static const Color border = Color(0xFF2B2B33);
  static const Color accent = Color(0xFFE5A93C);
  static const Color accentSoft = Color(0xFF262015);
  static const Color textPrimary = Color(0xFFF5F4F0);
  static const Color textSecondary = Color(0xFF9A99A0);
  static const Color success = Color(0xFF4BBF8B);
  static const Color danger = Color(0xFFE05A5A);

  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      cardColor: surface,
      dividerColor: border,
      colorScheme: const ColorScheme.dark(
        surface: surface,
        primary: accent,
        secondary: accent,
        error: danger,
        onSurface: textPrimary,
        onPrimary: bg,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bg,
        hintStyle: const TextStyle(color: textSecondary, fontSize: 13.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: accent, width: 1.3),
        ),
      ),
    );
  }
}

class QuizLensApp extends StatelessWidget {
  const QuizLensApp({
    super.key,
    this.bridge,
    this.aiService,
  });

  final OverlayBridge? bridge;
  final QuizAiService? aiService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'QuizLens',
      debugShowCheckedModeBanner: false,
      theme: QuizTheme.dark(),
      home: QuizLensHome(
        bridge: bridge ?? OverlayBridge(),
        aiService: aiService ?? QuizAiService(),
      ),
    );
  }
}

class QuizLensHome extends StatefulWidget {
  const QuizLensHome({
    super.key,
    required this.bridge,
    required this.aiService,
  });

  final OverlayBridge bridge;
  final QuizAiService aiService;

  @override
  State<QuizLensHome> createState() => _QuizLensHomeState();
}

class _QuizLensHomeState extends State<QuizLensHome> {
  static const String _prefsKey = 'quizlens_settings_v1';

  int _tabIndex = 0;
  QuizSettings _settings = const QuizSettings();
  bool _overlayPermission = false;
  bool _overlayRunning = false;
  bool _solving = false;
  final List<QuizSolveResult> _history = [];
  StreamSubscription<OverlayEvent>? _eventSub;
  final TextEditingController _apiKeyCtrl = TextEditingController();
  final TextEditingController _baseUrlCtrl = TextEditingController();
  final TextEditingController _modelCtrl = TextEditingController();
  final TextEditingController _autoHideSecCtrl = TextEditingController(text: '6');
  final TextEditingController _btnSizeCtrl = TextEditingController(text: '50');
  final TextEditingController _dotSizeCtrl = TextEditingController(text: '16');
  final TextEditingController _customSymbolCtrl = TextEditingController(text: '●');

  final AppUpdater _updater = AppUpdater();
  String _appVersion = AppUpdater.fallbackVersion;
  ReleaseInfo? _latestRelease;
  bool _checkingUpdate = false;
  bool _downloadingUpdate = false;
  double _updateProgress = 0.0;
  String? _updateMessage;

  static const List<int> _palette = [
    0xFFE5A93C, // Warm Gold
    0xFF4BBF8B, // Natural Sage
    0xFFF5F4F0, // Crisp Ivory
    0xFFE06C5A, // Studio Coral
    0xFF6B8FD4, // Soft Cobalt
    0xFF9C7CE8, // Muted Violet
    0xFF56B6C2, // Studio Teal
    0xFFD19A66, // Warm Amber
    0xFF8E8E98, // Stealth Gray
    0xFF23232A, // Stealth Obsidian
  ];

  static const List<String> _iconSymbols = [
    '',
    '●',
    '•',
    '✦',
    'Q',
    '◎',
    '✓',
    '◆',
    '|',
    '—',
  ];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _settings = QuizSettings.fromJson(decoded);
          _apiKeyCtrl.text = _settings.geminiApiKey;
          _baseUrlCtrl.text = _settings.customBaseUrl;
          _modelCtrl.text = _settings.geminiModel;
          _autoHideSecCtrl.text = _fmtSec(_settings.answerAutoHideMs);
          _btnSizeCtrl.text = '${_settings.btnSizeDp}';
          _dotSizeCtrl.text = '${_settings.answerDotSizeDp}';
          _customSymbolCtrl.text = _settings.btnIconText;
        }
      } catch (_) {}
    }

    final status = await widget.bridge.getStatus();
    final appInfo = await _updater.getAppInfo();
    if (mounted) {
      setState(() {
        _overlayPermission = status.overlayPermission;
        _overlayRunning = status.running;
        _appVersion = appInfo.version;
      });
    }

    _eventSub = widget.bridge.eventStream.listen(_onOverlayEvent);
    unawaited(_checkForUpdates(silent: true));
  }

  Future<void> _checkForUpdates({bool silent = false}) async {
    if (_checkingUpdate || _downloadingUpdate) return;
    if (mounted) {
      setState(() {
        _checkingUpdate = true;
        if (!silent) _updateMessage = null;
      });
    }
    try {
      final rel = await _updater.checkForUpdate(currentVersion: _appVersion);
      if (!mounted) return;
      setState(() {
        _latestRelease = rel;
        if (rel == null) {
          if (!silent) _updateMessage = 'Релізів на GitHub ще немає';
        } else if (rel.isNewer) {
          _updateMessage = 'Доступна нова версія v${rel.version}';
        } else if (!silent) {
          _updateMessage = 'У вас остання версія (v$_appVersion)';
        }
      });
    } catch (e) {
      if (mounted && !silent) {
        setState(() => _updateMessage = 'Помилка перевірки: $e');
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _installLatestRelease() async {
    final rel = _latestRelease;
    if (rel == null || _downloadingUpdate) {
      await _checkForUpdates(silent: false);
      return;
    }
    setState(() {
      _downloadingUpdate = true;
      _updateProgress = 0.0;
      _updateMessage = 'Завантаження QuizLens v${rel.version}...';
    });
    try {
      final res = await _updater.downloadAndInstall(
        downloadUrl: rel.downloadUrl,
        onProgress: (p) {
          if (mounted) setState(() => _updateProgress = p);
        },
      );
      if (!mounted) return;
      if (res == 'need_permission') {
        setState(() {
          _updateMessage =
              'Дозвольте встановлення з QuizLens у налаштуваннях Android і натисніть «Оновити» ще раз.';
        });
      } else if (res == 'started') {
        setState(() {
          _updateMessage = 'Відкрито системне вікно встановлення v${rel.version}';
        });
      } else {
        setState(() => _updateMessage = 'Статус: $res');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _updateMessage = 'Помилка оновлення: $e');
      }
    } finally {
      if (mounted) setState(() => _downloadingUpdate = false);
    }
  }

  Future<void> _onOverlayEvent(OverlayEvent event) async {
    if (event.type == 'status' && mounted) {
      setState(() => _overlayRunning = event.running);
      return;
    }
    if (event.type == 'capture' && event.bytes != null) {
      await _solveCapturedBytes(event.bytes!);
    }
  }

  Future<void> _solveCapturedBytes(Uint8List bytes) async {
    if (_solving) return;
    setState(() => _solving = true);
    await widget.bridge.setBusy(true);
    try {
      final res = await widget.aiService.solveScreenshot(
        jpegBytes: bytes,
        apiKey: _settings.effectiveApiKey,
        preferredModel: _settings.geminiModel,
        provider: _settings.aiProvider,
        customBaseUrl: _settings.customBaseUrl,
      );
      if (mounted) {
        setState(() {
          _history.insert(0, res);
          if (_history.length > 30) _history.removeLast();
        });
      }
      if (res.ok) {
        await widget.bridge.showAnswer(res);
      } else {
        await widget.bridge.showAnswer(
          QuizSolveResult(
            shortAnswer: res.error ?? 'Помилка ШІ',
            explanation: '',
            targets: const [],
            latencyMs: res.latencyMs,
            modelUsed: res.modelUsed,
            timestampMs: res.timestampMs,
          ),
        );
      }
    } finally {
      await widget.bridge.setBusy(false);
      if (mounted) setState(() => _solving = false);
    }
  }

  Future<void> _updateSettings(QuizSettings next) async {
    setState(() => _settings = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(next.toJson()));
    await widget.bridge.updateStyle(next);
  }

  Future<void> _toggleOverlay() async {
    if (_overlayRunning) {
      await widget.bridge.stopOverlay();
      if (mounted) setState(() => _overlayRunning = false);
      return;
    }

    final status = await widget.bridge.getStatus();
    if (!status.overlayPermission) {
      await widget.bridge.requestOverlayPermission();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Надайте дозвіл «Поверх інших додатків» і натисніть знову'),
          ),
        );
      }
      return;
    }

    try {
      final ok = await widget.bridge.startOverlay(_settings);
      if (mounted) {
        setState(() {
          _overlayPermission = true;
          _overlayRunning = ok;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не вдалося запустити: $e')),
        );
      }
    }
  }

  String _modeLabel(AnswerDisplayMode mode) {
    return switch (mode) {
      AnswerDisplayMode.dot => 'Точка на відповіді',
      AnswerDisplayMode.highlight => 'Підсвічування рамкою',
      AnswerDisplayMode.dotAndBadge => 'Точка + міні-бейдж',
      AnswerDisplayMode.badge => 'Тільки бейдж у кутку',
      AnswerDisplayMode.card => 'Картка з поясненням',
    };
  }

  String _fmtSec(int ms) {
    if (ms <= 0) return '0';
    final sec = ms / 1000.0;
    return sec == sec.roundToDouble()
        ? sec.round().toString()
        : sec.toStringAsFixed(1);
  }

  String _shapeLabel(FloatingBtnShape shape) {
    return switch (shape) {
      FloatingBtnShape.circle => 'Коло',
      FloatingBtnShape.rounded => 'Квадрат',
      FloatingBtnShape.pill => 'Пігулка',
      FloatingBtnShape.microDot => 'Мікро-точка',
      FloatingBtnShape.barVertical => 'Паличка |',
      FloatingBtnShape.barHorizontal => 'Паличка —',
      FloatingBtnShape.diamond => 'Ромб',
      FloatingBtnShape.ring => 'Кільце',
      FloatingBtnShape.ghost => 'Невидима зона',
    };
  }

  String _dotStyleLabel(AnswerDotStyle style) {
    return switch (style) {
      AnswerDotStyle.ringed => 'Точка з обводкою',
      AnswerDotStyle.solid => 'Суцільна точка',
      AnswerDotStyle.hollowRing => 'Порожнє кільце',
      AnswerDotStyle.crosshair => 'Приціл +',
      AnswerDotStyle.underline => 'Підкреслення',
    };
  }

  String _cornerLabel(OverlayCorner corner) {
    return switch (corner) {
      OverlayCorner.topLeft => 'Верх-Ліво',
      OverlayCorner.topRight => 'Верх-Право',
      OverlayCorner.bottomLeft => 'Низ-Ліво',
      OverlayCorner.bottomRight => 'Низ-Право',
    };
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _apiKeyCtrl.dispose();
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _autoHideSecCtrl.dispose();
    _btnSizeCtrl.dispose();
    _dotSizeCtrl.dispose();
    _customSymbolCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: QuizTheme.accentSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: QuizTheme.accent.withAlpha(90)),
              ),
              child: const Icon(
                Icons.center_focus_strong_rounded,
                color: QuizTheme.accent,
                size: 19,
              ),
            ),
            const SizedBox(width: 10),
            const Text('QuizLens'),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 14),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: _overlayRunning
                  ? QuizTheme.success.withAlpha(28)
                  : QuizTheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: _overlayRunning ? QuizTheme.success : QuizTheme.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.circle,
                  size: 8,
                  color: _overlayRunning
                      ? QuizTheme.success
                      : QuizTheme.textSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  _overlayRunning ? 'Активно' : 'Вимкнено',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _overlayRunning
                        ? QuizTheme.success
                        : QuizTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _buildHomeTab(),
          _buildButtonTab(),
          _buildAnswerAndAiTab(),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: QuizTheme.surface,
          border: Border(top: BorderSide(color: QuizTheme.border)),
        ),
        child: NavigationBarTheme(
          data: NavigationBarThemeData(
            backgroundColor: QuizTheme.surface,
            indicatorColor: QuizTheme.accent.withAlpha(32),
            iconTheme: WidgetStateProperty.resolveWith((states) {
              final sel = states.contains(WidgetState.selected);
              return IconThemeData(
                color: sel ? QuizTheme.accent : QuizTheme.textSecondary,
                size: 22,
              );
            }),
            labelTextStyle: WidgetStateProperty.resolveWith((states) {
              final sel = states.contains(WidgetState.selected);
              return TextStyle(
                color: sel ? QuizTheme.accent : QuizTheme.textSecondary,
                fontSize: 11.5,
                fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
              );
            }),
          ),
          child: NavigationBar(
            height: 64,
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.bolt_outlined),
                selectedIcon: Icon(Icons.bolt_rounded),
                label: 'Старт',
              ),
              NavigationDestination(
                icon: Icon(Icons.touch_app_outlined),
                selectedIcon: Icon(Icons.touch_app_rounded),
                label: 'Кнопка',
              ),
              NavigationDestination(
                icon: Icon(Icons.tune_outlined),
                selectedIcon: Icon(Icons.tune_rounded),
                label: 'Відповідь і ШІ',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHomeTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [QuizTheme.accentSoft, QuizTheme.surface],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: QuizTheme.accent.withAlpha(80)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Швидкий ШІ-сканер тестів',
                style: TextStyle(
                  color: QuizTheme.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Режим показу: ${_modeLabel(_settings.answerDisplayMode)}\n'
                'Модель: ${_settings.geminiModel} (без затримки мислення)',
                style: const TextStyle(
                  color: QuizTheme.textSecondary,
                  fontSize: 12.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: _toggleOverlay,
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        _overlayRunning ? QuizTheme.danger : QuizTheme.accent,
                    foregroundColor:
                        _overlayRunning ? QuizTheme.textPrimary : QuizTheme.bg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                  icon: Icon(
                    _overlayRunning
                        ? Icons.stop_circle_outlined
                        : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    _overlayRunning
                        ? 'Зупинити плаваючу кнопку'
                        : 'Запустити плаваючу кнопку',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (!_overlayPermission) ...[
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: widget.bridge.requestOverlayPermission,
                  icon: const Icon(
                    Icons.layers_outlined,
                    size: 18,
                    color: QuizTheme.accent,
                  ),
                  label: const Text(
                    'Надати дозвіл «Поверх інших вікон»',
                    style: TextStyle(color: QuizTheme.accent),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: 'Оновлення (GitHub • v$_appVersion)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _latestRelease != null && _latestRelease!.isNewer
                          ? 'Нова версія v${_latestRelease!.version} готова до встановлення'
                          : 'Репозиторій: ${AppUpdater.repoOwner}/${AppUpdater.repoName}',
                      style: TextStyle(
                        color: _latestRelease != null && _latestRelease!.isNewer
                            ? QuizTheme.accent
                            : QuizTheme.textSecondary,
                        fontSize: 12.5,
                        fontWeight:
                            _latestRelease != null && _latestRelease!.isNewer
                                ? FontWeight.w700
                                : FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: (_checkingUpdate || _downloadingUpdate)
                        ? null
                        : (_latestRelease != null && _latestRelease!.isNewer
                            ? _installLatestRelease
                            : () => _checkForUpdates(silent: false)),
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          _latestRelease != null && _latestRelease!.isNewer
                              ? QuizTheme.accent
                              : QuizTheme.elevated,
                      foregroundColor:
                          _latestRelease != null && _latestRelease!.isNewer
                              ? QuizTheme.bg
                              : QuizTheme.textPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: Icon(
                      _latestRelease != null && _latestRelease!.isNewer
                          ? Icons.system_update_rounded
                          : Icons.refresh_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _downloadingUpdate
                          ? '${(_updateProgress * 100).round()}%'
                          : (_checkingUpdate
                              ? 'Перевірка...'
                              : (_latestRelease != null &&
                                      _latestRelease!.isNewer
                                  ? 'Оновити'
                                  : 'Перевірити')),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              if (_downloadingUpdate) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: _updateProgress > 0 ? _updateProgress : null,
                  color: QuizTheme.accent,
                  backgroundColor: QuizTheme.elevated,
                ),
              ],
              if (_updateMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _updateMessage!,
                  style: const TextStyle(
                    color: QuizTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
              if (_latestRelease != null &&
                  _latestRelease!.isNewer &&
                  _latestRelease!.notes.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _latestRelease!.notes,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: QuizTheme.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'Історія розв’язань',
          style: TextStyle(
            color: QuizTheme.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        if (_history.isEmpty)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: QuizTheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: QuizTheme.border),
            ),
            child: const Text(
              'Натисніть плаваючу кнопку на будь-якому тесті — ШІ миттєво визначить правильний варіант і покаже його обраним способом на екрані.',
              style: TextStyle(
                color: QuizTheme.textSecondary,
                fontSize: 13,
                height: 1.45,
              ),
            ),
          )
        else
          ..._history.map((item) {
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: QuizTheme.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: QuizTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.ok
                              ? item.shortAnswer
                              : (item.error ?? 'Помилка'),
                          style: TextStyle(
                            color:
                                item.ok ? QuizTheme.success : QuizTheme.danger,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        '${(item.latencyMs / 1000).toStringAsFixed(2)} с',
                        style: const TextStyle(
                          color: QuizTheme.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                  if (item.explanation.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      item.explanation,
                      style: const TextStyle(
                        color: QuizTheme.textPrimary,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildButtonTab() {
    final btnColor = Color(_settings.btnColorValue);
    final shape = _settings.btnShape;
    final baseSize = shape == FloatingBtnShape.microDot
        ? _settings.btnSizeDp.clamp(16, 32).toDouble()
        : _settings.btnSizeDp.toDouble();

    final double previewW = switch (shape) {
      FloatingBtnShape.pill => (baseSize * 1.55).clamp(40, 140),
      FloatingBtnShape.barVertical => _settings.btnThicknessDp.toDouble(),
      FloatingBtnShape.barHorizontal => (baseSize * 1.35).clamp(32, 140),
      _ => baseSize,
    };
    final double previewH = switch (shape) {
      FloatingBtnShape.pill => (baseSize * 0.78).clamp(24, 72),
      FloatingBtnShape.barVertical => (baseSize * 1.35).clamp(32, 120),
      FloatingBtnShape.barHorizontal => _settings.btnThicknessDp.toDouble(),
      _ => baseSize,
    };
    final double radius = switch (shape) {
      FloatingBtnShape.rounded || FloatingBtnShape.ghost =>
        _settings.btnCornerRadiusDp.toDouble(),
      FloatingBtnShape.barVertical || FloatingBtnShape.barHorizontal =>
        _settings.btnCornerRadiusDp
            .clamp(0, _settings.btnThicknessDp)
            .toDouble(),
      FloatingBtnShape.diamond =>
        _settings.btnCornerRadiusDp.clamp(0, 10).toDouble(),
      FloatingBtnShape.pill => previewH / 2,
      _ => (previewW < previewH ? previewW : previewH) / 2,
    };

    final hidePreviewText = shape == FloatingBtnShape.microDot ||
        shape == FloatingBtnShape.barVertical ||
        shape == FloatingBtnShape.barHorizontal ||
        shape == FloatingBtnShape.ghost;

    final Color previewBg = switch (shape) {
      FloatingBtnShape.ring => Colors.transparent,
      FloatingBtnShape.ghost => btnColor.withAlpha(28),
      _ => btnColor,
    };
    final double previewBorderW = switch (shape) {
      FloatingBtnShape.ring => _settings.btnThicknessDp.clamp(2, 10).toDouble(),
      _ => _settings.btnBorderWidthDp.toDouble(),
    };
    final Color previewBorderColor = switch (shape) {
      FloatingBtnShape.ring => btnColor,
      FloatingBtnShape.ghost => btnColor.withAlpha(95),
      _ => Colors.white.withAlpha(140),
    };

    Widget previewBtn = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: previewW,
      height: previewH,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: previewBg,
        borderRadius: BorderRadius.circular(radius),
        border: previewBorderW > 0
            ? Border.all(color: previewBorderColor, width: previewBorderW)
            : null,
      ),
      child: hidePreviewText
          ? const SizedBox.shrink()
          : Transform.rotate(
              angle: shape == FloatingBtnShape.diamond ? -0.785398 : 0,
              child: Text(
                _settings.btnIconText,
                style: TextStyle(
                  color: shape == FloatingBtnShape.ring
                      ? btnColor
                      : (btnColor.computeLuminance() > 0.5
                          ? QuizTheme.bg
                          : QuizTheme.textPrimary),
                  fontWeight: FontWeight.w800,
                  fontSize: _settings.btnIconSizeSp.toDouble(),
                ),
              ),
            ),
    );
    if (shape == FloatingBtnShape.diamond) {
      previewBtn = Transform.rotate(angle: 0.785398, child: previewBtn);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _StudioSection(
          title: 'Живий перегляд кнопки',
          child: Container(
            height: 136,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: QuizTheme.bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: QuizTheme.border),
            ),
            child: Opacity(opacity: _settings.btnOpacity, child: previewBtn),
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: 'Форма кнопки',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: FloatingBtnShape.values.map((s) {
              final sel = _settings.btnShape == s;
              return ChoiceChip(
                label: Text(_shapeLabel(s)),
                selected: sel,
                showCheckmark: false,
                selectedColor: QuizTheme.accent,
                backgroundColor: QuizTheme.elevated,
                labelStyle: TextStyle(
                  color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: (_) =>
                    _updateSettings(_settings.copyWith(btnShape: s)),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: 'Символ / текст на кнопці',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _iconSymbols.map((sym) {
                  final sel = _settings.btnIconText == sym;
                  return ChoiceChip(
                    label: Text(sym.isEmpty ? 'Без символу' : sym),
                    selected: sel,
                    showCheckmark: false,
                    selectedColor: QuizTheme.accent,
                    backgroundColor: QuizTheme.elevated,
                    labelStyle: TextStyle(
                      color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                    onSelected: (_) {
                      _customSymbolCtrl.text = sym;
                      _updateSettings(_settings.copyWith(btnIconText: sym));
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _customSymbolCtrl,
                maxLength: 4,
                decoration: const InputDecoration(
                  labelText: 'Або свій символ / текст (до 4 знаків)',
                  counterText: '',
                ),
                onChanged: (v) =>
                    _updateSettings(_settings.copyWith(btnIconText: v)),
              ),
              const SizedBox(height: 10),
              Text(
                'Розмір символу: ${_settings.btnIconSizeSp} sp',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 8,
                max: 30,
                value: _settings.btnIconSizeSp.toDouble(),
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(btnIconSizeSp: v.round()),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: 'Колір, геометрія і прозорість',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _palette.map((c) {
                  final sel = _settings.btnColorValue == c;
                  return GestureDetector(
                    onTap: () =>
                        _updateSettings(_settings.copyWith(btnColorValue: c)),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: sel ? QuizTheme.textPrimary : QuizTheme.border,
                          width: sel ? 2.5 : 1,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Розмір / довжина: ${_settings.btnSizeDp} dp',
                      style: const TextStyle(
                        color: QuizTheme.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 72,
                    child: TextField(
                      controller: _btnSizeCtrl,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                      ),
                      onChanged: (v) {
                        final parsed = int.tryParse(v.trim());
                        if (parsed != null && parsed >= 16 && parsed <= 96) {
                          _updateSettings(_settings.copyWith(btnSizeDp: parsed));
                        }
                      },
                    ),
                  ),
                ],
              ),
              Slider(
                min: 16,
                max: 96,
                value: _settings.btnSizeDp.toDouble(),
                onChanged: (v) {
                  final iv = v.round();
                  _btnSizeCtrl.text = '$iv';
                  _updateSettings(_settings.copyWith(btnSizeDp: iv));
                },
              ),
              Text(
                'Товщина палички / кільця: ${_settings.btnThicknessDp} dp',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 4,
                max: 28,
                value: _settings.btnThicknessDp.toDouble(),
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(btnThicknessDp: v.round()),
                ),
              ),
              Text(
                'Закруглення кутів: ${_settings.btnCornerRadiusDp} dp',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 0,
                max: 48,
                value: _settings.btnCornerRadiusDp.toDouble(),
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(btnCornerRadiusDp: v.round()),
                ),
              ),
              Text(
                'Товщина обводки: ${_settings.btnBorderWidthDp} dp',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 0,
                max: 6,
                divisions: 6,
                value: _settings.btnBorderWidthDp.toDouble(),
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(btnBorderWidthDp: v.round()),
                ),
              ),
              Text(
                'Прозорість кнопки: ${(_settings.btnOpacity * 100).round()}%',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 0.05,
                max: 1.0,
                value: _settings.btnOpacity,
                onChanged: (v) =>
                    _updateSettings(_settings.copyWith(btnOpacity: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Подвійний клік для сканування'),
                subtitle: const Text(
                  'Захист від випадкового натискання',
                  style: TextStyle(color: QuizTheme.textSecondary, fontSize: 12),
                ),
                value: _settings.btnDoubleTap,
                onChanged: (v) =>
                    _updateSettings(_settings.copyWith(btnDoubleTap: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Прилипання до краю екрана'),
                value: _settings.btnSnapEdge,
                onChanged: (v) =>
                    _updateSettings(_settings.copyWith(btnSnapEdge: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ховати кнопку, поки показана відповідь'),
                value: _settings.hideBtnOnAnswer,
                onChanged: (v) =>
                    _updateSettings(_settings.copyWith(hideBtnOnAnswer: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAnswerAndAiTab() {
    final ansColor = Color(_settings.answerColorValue);
    final mode = _settings.answerDisplayMode;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _StudioSection(
          title: 'Прев’ю відображення відповіді на екрані',
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: QuizTheme.bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: QuizTheme.border),
            ),
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Коли проголосили незалежність України?',
                      style: TextStyle(
                        color: QuizTheme.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _mockOption('А) 1990', false, ansColor, mode),
                    const SizedBox(height: 6),
                    _mockOption('Б) 1991', true, ansColor, mode),
                    const SizedBox(height: 6),
                    _mockOption('В) 1996', false, ansColor, mode),
                  ],
                ),
                if (mode == AnswerDisplayMode.badge ||
                    mode == AnswerDisplayMode.dotAndBadge)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Opacity(
                      opacity: _settings.answerOpacity,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: QuizTheme.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: ansColor),
                        ),
                        child: const Text(
                          'Б) 1991',
                          style: TextStyle(
                            color: QuizTheme.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (mode == AnswerDisplayMode.card)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Opacity(
                      opacity: _settings.answerOpacity,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: QuizTheme.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ansColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Б) 1991',
                              style: TextStyle(
                                color: ansColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Акт проголошення незалежності ухвалено 24 серпня 1991 року.',
                              style: TextStyle(
                                color: QuizTheme.textPrimary,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: 'Стиль показу правильної відповіді',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AnswerDisplayMode.values.map((m) {
                  final sel = mode == m;
                  return ChoiceChip(
                    label: Text(_modeLabel(m)),
                    selected: sel,
                    showCheckmark: false,
                    selectedColor: QuizTheme.accent,
                    backgroundColor: QuizTheme.elevated,
                    labelStyle: TextStyle(
                      color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    onSelected: (_) => _updateSettings(
                      _settings.copyWith(answerDisplayMode: m),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              const Text(
                'Стиль точки / маркера на відповіді',
                style: TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AnswerDotStyle.values.map((st) {
                  final sel = _settings.answerDotStyle == st;
                  return ChoiceChip(
                    label: Text(_dotStyleLabel(st)),
                    selected: sel,
                    showCheckmark: false,
                    selectedColor: QuizTheme.accent,
                    backgroundColor: QuizTheme.elevated,
                    labelStyle: TextStyle(
                      color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => _updateSettings(
                      _settings.copyWith(answerDotStyle: st),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _palette.map((c) {
                  final sel = _settings.answerColorValue == c;
                  return GestureDetector(
                    onTap: () => _updateSettings(
                      _settings.copyWith(answerColorValue: c),
                    ),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: sel ? QuizTheme.textPrimary : QuizTheme.border,
                          width: sel ? 2.5 : 1,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Розмір точки відповіді: ${_settings.answerDotSizeDp} dp',
                      style: const TextStyle(
                        color: QuizTheme.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 72,
                    child: TextField(
                      controller: _dotSizeCtrl,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                      ),
                      onChanged: (v) {
                        final parsed = int.tryParse(v.trim());
                        if (parsed != null && parsed >= 4 && parsed <= 48) {
                          _updateSettings(
                            _settings.copyWith(answerDotSizeDp: parsed),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
              Slider(
                min: 4,
                max: 48,
                value: _settings.answerDotSizeDp.toDouble(),
                onChanged: (v) {
                  final iv = v.round();
                  _dotSizeCtrl.text = '$iv';
                  _updateSettings(_settings.copyWith(answerDotSizeDp: iv));
                },
              ),
              Text(
                'Товщина рамки / лінії: ${_settings.answerStrokeWidthDp} dp',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 1,
                max: 8,
                divisions: 7,
                value: _settings.answerStrokeWidthDp.toDouble(),
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(answerStrokeWidthDp: v.round()),
                ),
              ),
              Text(
                'Заливка підсвічування: ${(_settings.answerFillOpacity * 100).round()}%',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 0.0,
                max: 0.65,
                value: _settings.answerFillOpacity,
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(answerFillOpacity: v),
                ),
              ),
              Text(
                'Прозорість відповіді: ${(_settings.answerOpacity * 100).round()}%',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 0.15,
                max: 1.0,
                value: _settings.answerOpacity,
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(answerOpacity: v),
                ),
              ),
              Text(
                'Розмір шрифту бейджа / картки: ${_settings.answerFontSizeSp} sp',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 10,
                max: 24,
                divisions: 14,
                value: _settings.answerFontSizeSp.toDouble(),
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(answerFontSizeSp: v.round()),
                ),
              ),
              Text(
                'Відступ бейджа / картки від краю: ${_settings.answerOffsetYDp} dp',
                style: const TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              Slider(
                min: 0,
                max: 180,
                value: _settings.answerOffsetYDp.toDouble(),
                onChanged: (v) => _updateSettings(
                  _settings.copyWith(answerOffsetYDp: v.round()),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Кут екрана для бейджа / картки',
                style: TextStyle(color: QuizTheme.textSecondary, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: OverlayCorner.values.map((c) {
                  final sel = _settings.answerCorner == c;
                  return ChoiceChip(
                    label: Text(_cornerLabel(c)),
                    selected: sel,
                    showCheckmark: false,
                    selectedColor: QuizTheme.accent,
                    backgroundColor: QuizTheme.elevated,
                    labelStyle: TextStyle(
                      color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => _updateSettings(
                      _settings.copyWith(answerCorner: c),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Час закриття віконця: ${_settings.answerAutoHideMs == 0 ? "Вручну" : "${_fmtSec(_settings.answerAutoHideMs)} с"}',
                      style: const TextStyle(
                        color: QuizTheme.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 86,
                    child: TextField(
                      controller: _autoHideSecCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'сек',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                      ),
                      onChanged: (v) {
                        final clean = v.trim().replaceAll(',', '.');
                        final parsed = double.tryParse(clean);
                        if (parsed != null && parsed >= 0 && parsed <= 300) {
                          _updateSettings(
                            _settings.copyWith(
                              answerAutoHideMs: (parsed * 1000).round(),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
              Slider(
                min: 0,
                max: 60,
                divisions: 60,
                value: (_settings.answerAutoHideMs / 1000.0).clamp(0, 60),
                onChanged: (v) {
                  final ms = (v.round() * 1000);
                  _autoHideSecCtrl.text = _fmtSec(ms);
                  _updateSettings(_settings.copyWith(answerAutoHideMs: ms));
                },
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [1000, 2000, 3000, 6000, 10000, 20000, 0].map((ms) {
                  final sel = _settings.answerAutoHideMs == ms;
                  return ChoiceChip(
                    label: Text(ms == 0 ? 'Вручну' : '${_fmtSec(ms)} с'),
                    selected: sel,
                    showCheckmark: false,
                    selectedColor: QuizTheme.accent,
                    backgroundColor: QuizTheme.elevated,
                    labelStyle: TextStyle(
                      color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    onSelected: (_) {
                      _autoHideSecCtrl.text = _fmtSec(ms);
                      _updateSettings(_settings.copyWith(answerAutoHideMs: ms));
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: 'Провайдер та швидкість ШІ',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  (AiProvider.gemini, 'Gemini (Google)'),
                  (AiProvider.groq, 'Groq (Швидкий)'),
                  (AiProvider.openRouter, 'OpenRouter'),
                  (AiProvider.customOpenAi, 'Свій OpenAI API'),
                ].map((entry) {
                  final sel = _settings.aiProvider == entry.$1;
                  return ChoiceChip(
                    label: Text(entry.$2),
                    selected: sel,
                    showCheckmark: false,
                    selectedColor: QuizTheme.accent,
                    backgroundColor: QuizTheme.elevated,
                    labelStyle: TextStyle(
                      color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) {
                      final nextTemp = _settings.copyWith(aiProvider: entry.$1);
                      final nextModel = nextTemp.defaultModelForProvider;
                      _modelCtrl.text = nextModel;
                      _updateSettings(nextTemp.copyWith(geminiModel: nextModel));
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: switch (_settings.aiProvider) {
                  AiProvider.gemini => QuizAiService.fallbackModels,
                  AiProvider.groq => const [
                      'meta-llama/llama-4-scout-17b-16e-instruct',
                      'meta-llama/llama-4-maverick-17b-128e-instruct',
                    ],
                  AiProvider.openRouter => const [
                      'google/gemini-2.0-flash-lite-001',
                      'qwen/qwen2.5-vl-72b-instruct',
                      'openai/gpt-4o-mini',
                    ],
                  AiProvider.customOpenAi => const [
                      'gpt-4o-mini',
                      'qwen2.5-vl-72b-instruct',
                    ],
                }.map((m) {
                  final sel = _settings.geminiModel == m;
                  return ChoiceChip(
                    label: Text(m),
                    selected: sel,
                    showCheckmark: false,
                    selectedColor: QuizTheme.accent,
                    backgroundColor: QuizTheme.elevated,
                    labelStyle: TextStyle(
                      color: sel ? QuizTheme.bg : QuizTheme.textPrimary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) {
                      _modelCtrl.text = m;
                      _updateSettings(_settings.copyWith(geminiModel: m));
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _apiKeyCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: switch (_settings.aiProvider) {
                    AiProvider.gemini => 'Gemini API-ключ (aistudio.google.com)',
                    AiProvider.groq => 'Groq API-ключ (console.groq.com)',
                    AiProvider.openRouter => 'OpenRouter API-ключ (openrouter.ai)',
                    AiProvider.customOpenAi => 'API-ключ провайдера',
                  },
                  hintText: _settings.aiProvider == AiProvider.gemini
                      ? 'Вставте ключ AQ... або AIza... (або залиште стандартний)'
                      : 'Вставте API-ключ',
                ),
                onChanged: (v) =>
                    _updateSettings(_settings.copyWith(geminiApiKey: v)),
              ),
              if (_settings.aiProvider == AiProvider.customOpenAi) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _baseUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Base URL (OpenAI-сумісний)',
                    hintText: 'https://api.openai.com/v1',
                  ),
                  onChanged: (v) =>
                      _updateSettings(_settings.copyWith(customBaseUrl: v)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _modelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Назва Vision-моделі',
                    hintText: 'gpt-4o-mini',
                  ),
                  onChanged: (v) =>
                      _updateSettings(_settings.copyWith(geminiModel: v)),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _mockOption(
    String label,
    bool isCorrect,
    Color ansColor,
    AnswerDisplayMode mode,
  ) {
    final showHighlight = isCorrect && mode == AnswerDisplayMode.highlight;
    final showDot = isCorrect &&
        (mode == AnswerDisplayMode.dot ||
            mode == AnswerDisplayMode.dotAndBadge);
    final isUnderline =
        showDot && _settings.answerDotStyle == AnswerDotStyle.underline;
    final double dotSz = _settings.answerDotSizeDp.toDouble().clamp(6.0, 26.0);

    Widget buildMarker() {
      return switch (_settings.answerDotStyle) {
        AnswerDotStyle.solid => Container(
            width: dotSz,
            height: dotSz,
            decoration: BoxDecoration(color: ansColor, shape: BoxShape.circle),
          ),
        AnswerDotStyle.hollowRing => Container(
            width: dotSz,
            height: dotSz,
            decoration: BoxDecoration(
              color: Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(
                color: ansColor,
                width: _settings.answerStrokeWidthDp.toDouble().clamp(1.5, 4),
              ),
            ),
          ),
        AnswerDotStyle.crosshair => Icon(
            Icons.add_rounded,
            color: ansColor,
            size: (dotSz * 1.2).clamp(14, 28),
          ),
        AnswerDotStyle.underline => const SizedBox.shrink(),
        AnswerDotStyle.ringed => Container(
            width: dotSz,
            height: dotSz,
            decoration: BoxDecoration(
              color: ansColor,
              shape: BoxShape.circle,
              border: Border.all(
                color: ansColor.withAlpha(120),
                width: _settings.answerStrokeWidthDp.toDouble().clamp(1.5, 4),
              ),
            ),
          ),
      };
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: showHighlight
            ? ansColor.withAlpha(
                (_settings.answerOpacity * _settings.answerFillOpacity * 255)
                    .round()
                    .clamp(0, 220),
              )
            : QuizTheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: isUnderline
            ? Border(
                bottom: BorderSide(
                  color: ansColor,
                  width: _settings.answerStrokeWidthDp.toDouble().clamp(1, 5),
                ),
              )
            : Border.all(
                color: showHighlight ? ansColor : QuizTheme.border,
                width: showHighlight
                    ? _settings.answerStrokeWidthDp.toDouble().clamp(1, 5)
                    : 1,
              ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: QuizTheme.textPrimary, fontSize: 13),
            ),
          ),
          if (showDot && !isUnderline)
            Opacity(opacity: _settings.answerOpacity, child: buildMarker()),
        ],
      ),
    );
  }
}

class _StudioSection extends StatelessWidget {
  const _StudioSection({
    required this.title,
    required this.child,
  });

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: QuizTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: QuizTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: QuizTheme.textPrimary,
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
