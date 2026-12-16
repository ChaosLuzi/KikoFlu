import 'dart:io';
import 'package:flutter/services.dart';

import 'log_service.dart';

final _log = LogService.instance;

/// 状态栏歌词服务（Android / Flyme）
class StatusBarLyricService {
  static const _platform = MethodChannel('com.kikoeru.flutter/status_bar_lyric');

  static StatusBarLyricService? _instance;
  String? _lastText;

  StatusBarLyricService._();

  static StatusBarLyricService get instance {
    _instance ??= StatusBarLyricService._();
    return _instance!;
  }

  bool get isSupported => Platform.isAndroid;

  /// 更新状态栏歌词文本
  Future<bool> updateLyric(String text, {String? title}) async {
    if (!isSupported) return false;

    final normalized = text.trim();
    if (normalized.isEmpty) {
      return clear();
    }

    if (normalized == _lastText) {
      return true;
    }
    _lastText = normalized;

    try {
      final result = await _platform.invokeMethod('updateLyric', {
        'text': normalized,
        if (title != null && title.isNotEmpty) 'title': title,
      });
      return result == true;
    } catch (e) {
      _log.captureOutput('[StatusBarLyric] 更新状态栏歌词失败: $e');
      return false;
    }
  }

  /// 清除状态栏歌词
  Future<bool> clear() async {
    if (!isSupported) return false;
    if (_lastText == null) return true;

    _lastText = null;
    try {
      final result = await _platform.invokeMethod('clear');
      return result == true;
    } catch (e) {
      _log.captureOutput('[StatusBarLyric] 清除状态栏歌词失败: $e');
      return false;
    }
  }
}
