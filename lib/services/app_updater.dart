import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.downloadUrl,
    required this.notes,
    required this.sizeBytes,
    required this.isNewer,
  });

  final String version;
  final String downloadUrl;
  final String notes;
  final int sizeBytes;
  final bool isNewer;
}

class AppUpdater {
  AppUpdater({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  static const String repoOwner = 'pyfustuk';
  static const String repoName = 'QuizLens';
  static const String fallbackVersion = '1.1.0';
  static const MethodChannel _ch = MethodChannel('com.quizlens.quizlens/native');

  final http.Client _http;

  Future<({String version, String cacheDir})> getAppInfo() async {
    try {
      final map = await _ch.invokeMapMethod<String, dynamic>('getAppInfo');
      final ver = (map?['version'] as String?)?.trim();
      final dir = (map?['cacheDir'] as String?)?.trim();
      return (
        version: (ver != null && ver.isNotEmpty) ? ver : fallbackVersion,
        cacheDir: dir ?? '',
      );
    } catch (_) {
      return (version: fallbackVersion, cacheDir: '');
    }
  }

  static bool isVersionNewer(String remote, String current) {
    List<int> parse(String v) => v
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .split('.')
        .map((p) => int.tryParse(p.trim()) ?? 0)
        .toList();

    final r = parse(remote);
    final c = parse(current);
    final len = r.length > c.length ? r.length : c.length;
    for (var i = 0; i < len; i++) {
      final rv = i < r.length ? r[i] : 0;
      final cv = i < c.length ? c[i] : 0;
      if (rv > cv) return true;
      if (rv < cv) return false;
    }
    return false;
  }

  Future<ReleaseInfo?> checkForUpdate({String? currentVersion}) async {
    final info = await getAppInfo();
    final current = currentVersion ?? info.version;
    final uri = Uri.parse(
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest',
    );
    final resp = await _http.get(
      uri,
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'QuizLens-Android-Updater',
      },
    ).timeout(const Duration(seconds: 10));

    if (resp.statusCode == 404) return null;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('GitHub HTTP ${resp.statusCode}');
    }

    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) return null;

    final tag = ((decoded['tag_name'] as String?) ?? '')
        .replaceFirst(RegExp(r'^[vV]'), '')
        .trim();
    final notes = ((decoded['body'] as String?) ?? '').trim();
    final assets = (decoded['assets'] as List?) ?? const [];

    String apkUrl = '';
    int sizeBytes = 0;
    for (final a in assets.whereType<Map>()) {
      final name = ((a['name'] as String?) ?? '').toLowerCase();
      final url = (a['browser_download_url'] as String?) ?? '';
      if (name.endsWith('.apk') && url.isNotEmpty) {
        apkUrl = url;
        sizeBytes = (a['size'] as num?)?.toInt() ?? 0;
        break;
      }
    }
    if (apkUrl.isEmpty) return null;

    return ReleaseInfo(
      version: tag.isNotEmpty ? tag : current,
      downloadUrl: apkUrl,
      notes: notes,
      sizeBytes: sizeBytes,
      isNewer: isVersionNewer(tag, current),
    );
  }

  /// Downloads APK into app cache and launches Android package installer.
  /// Returns: 'started' | 'need_permission' | error message.
  Future<String> downloadAndInstall({
    required String downloadUrl,
    required void Function(double progress) onProgress,
  }) async {
    final info = await getAppInfo();
    if (info.cacheDir.isEmpty) {
      throw Exception('Недоступний локальний кеш');
    }
    final apkFile = File('${info.cacheDir}/QuizLens_update.apk');
    final partFile = File('${apkFile.path}.part');
    if (await partFile.exists()) await partFile.delete();

    final req = http.Request('GET', Uri.parse(downloadUrl))
      ..headers['User-Agent'] = 'QuizLens-Android-Updater';
    final streamed = await _http.send(req).timeout(const Duration(seconds: 25));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception('Помилка завантаження APK (HTTP ${streamed.statusCode})');
    }

    final total = streamed.contentLength ?? 0;
    var received = 0;
    final sink = partFile.openWrite();
    try {
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (await apkFile.exists()) await apkFile.delete();
    await partFile.rename(apkFile.path);
    onProgress(1.0);

    final status = await _ch.invokeMethod<String>('installApk', {
      'path': apkFile.path,
    });
    return status ?? 'started';
  }
}
