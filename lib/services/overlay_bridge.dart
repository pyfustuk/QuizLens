import 'dart:async';

import 'package:flutter/services.dart';

import '../models/quiz_settings.dart';

class OverlayEvent {
  const OverlayEvent({
    required this.type,
    this.bytes,
    this.running = false,
  });

  final String type;
  final Uint8List? bytes;
  final bool running;
}

class OverlayBridge {
  static const MethodChannel _method =
      MethodChannel('com.quizlens.quizlens/native');
  static const EventChannel _events =
      EventChannel('com.quizlens.quizlens/events');

  Stream<OverlayEvent> get eventStream {
    return _events.receiveBroadcastStream().where((e) => e is Map).map((e) {
      final map = Map<Object?, Object?>.from(e as Map);
      return OverlayEvent(
        type: (map['type'] as String?) ?? '',
        bytes: map['bytes'] is Uint8List ? map['bytes'] as Uint8List : null,
        running: (map['running'] as bool?) ?? false,
      );
    });
  }

  Future<({bool overlayPermission, bool running})> getStatus() async {
    try {
      final res = await _method.invokeMapMethod<String, dynamic>('getStatus');
      return (
        overlayPermission: (res?['overlayPermission'] as bool?) ?? false,
        running: (res?['running'] as bool?) ?? false,
      );
    } catch (_) {
      return (overlayPermission: false, running: false);
    }
  }

  Future<bool> requestOverlayPermission() async {
    try {
      return (await _method.invokeMethod<bool>('requestOverlayPermission')) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startOverlay(QuizSettings settings) async {
    final res = await _method.invokeMethod<bool>(
      'startOverlay',
      settings.toNativeStyleMap(),
    );
    return res ?? false;
  }

  Future<void> stopOverlay() async {
    try {
      await _method.invokeMethod<bool>('stopOverlay');
    } catch (_) {}
  }

  Future<void> updateStyle(QuizSettings settings) async {
    try {
      await _method.invokeMethod<bool>(
        'updateStyle',
        settings.toNativeStyleMap(),
      );
    } catch (_) {}
  }

  Future<void> showAnswer(QuizSolveResult result) async {
    try {
      await _method.invokeMethod<bool>('showAnswer', {
        'shortAnswer': result.shortAnswer,
        'explanation': result.explanation,
        'targets': result.targets.map((t) => t.toMap()).toList(),
      });
    } catch (_) {}
  }

  Future<void> setBusy(bool busy) async {
    try {
      await _method.invokeMethod<bool>('setBusy', {'busy': busy});
    } catch (_) {}
  }

  Future<void> clearAnswer() async {
    try {
      await _method.invokeMethod<bool>('clearAnswer');
    } catch (_) {}
  }
}
