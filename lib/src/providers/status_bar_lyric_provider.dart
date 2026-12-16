import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/lyric.dart';
import '../services/audio_player_service.dart';
import '../services/log_service.dart';
import '../services/status_bar_lyric_service.dart';
import 'lyric_provider.dart';

final _log = LogService.instance;

/// 魅族 Flyme 状态栏歌词开关状态（仅 Android）
final statusBarLyricEnabledProvider =
    StateNotifierProvider<StatusBarLyricEnabledNotifier, bool>((ref) {
  return StatusBarLyricEnabledNotifier(ref);
});

class StatusBarLyricEnabledNotifier extends StateNotifier<bool> {
  static const _key = 'status_bar_lyric_enabled';
  final Ref ref;
  Timer? _positionTimer;
  StreamSubscription? _playingSubscription;
  StreamSubscription? _trackSubscription;
  ProviderSubscription? _lyricStateSubscription;
  String? _lastTrackId;

  StatusBarLyricEnabledNotifier(this.ref) : super(false) {
    if (Platform.isAndroid) {
      _load();
    }
  }

  @override
  void dispose() {
    _stopBackgroundUpdate();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_key) ?? false;
    state = enabled;

    if (enabled) {
      _startBackgroundUpdate();
      _syncTimerAndLyric();
    }
  }

  /// 切换状态栏歌词开关。返回 false 表示缺少通知权限未能开启。
  Future<bool> toggle() async {
    if (!Platform.isAndroid) return false;
    final newValue = !state;

    if (newValue) {
      var status = await Permission.notification.status;
      if (!status.isGranted) {
        status = await Permission.notification.request();
      }
      if (!status.isGranted) {
        _log.captureOutput('[StatusBarLyric] 未授予通知权限，无法开启状态栏歌词');
        return false;
      }

      state = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, true);
      _startBackgroundUpdate();
      _syncTimerAndLyric();
      return true;
    } else {
      _stopBackgroundUpdate();
      state = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, false);
      await StatusBarLyricService.instance.clear();
      return true;
    }
  }

  void _startBackgroundUpdate() {
    _stopBackgroundUpdate();
    _log.captureOutput('[StatusBarLyric] 启动状态栏歌词事件监听');

    // 确保字幕自动加载器处于激活状态
    ref.read(lyricAutoLoaderProvider);

    _playingSubscription =
        AudioPlayerService.instance.playerStateStream.listen((_) {
      _syncTimerAndLyric();
    });

    _trackSubscription =
        AudioPlayerService.instance.currentTrackStream.listen((track) {
      if (track?.id != _lastTrackId) {
        _lastTrackId = track?.id;
        _stopPositionTimer();
        StatusBarLyricService.instance.clear();

        if (track != null) {
          final fileListState = ref.read(fileListControllerProvider);
          if (fileListState.matches(track)) {
            ref.read(lyricControllerProvider.notifier).loadLyricForTrack(
                  track,
                  fileListState.files,
                );
          }
        }
        _syncTimerAndLyric();
      }
    });

    _lyricStateSubscription = ref.listen<LyricState>(
      lyricControllerProvider,
      (previous, next) {
        if ((previous?.isLoading == true && next.isLoading == false) ||
            (previous?.lyrics != next.lyrics && !next.isLoading)) {
          _syncTimerAndLyric();
        }
      },
    );
  }

  /// 仅在“正在播放且当前音轨有字幕”时启动定时器；暂停/定时停止/无字幕时立即销毁定时器，避免后台待机唤醒。
  void _syncTimerAndLyric() {
    if (!state) {
      _stopPositionTimer();
      StatusBarLyricService.instance.clear();
      return;
    }

    final isPlaying = AudioPlayerService.instance.playing;
    final lyricState = ref.read(lyricControllerProvider);

    if (!isPlaying || lyricState.lyrics.isEmpty) {
      _stopPositionTimer();
      StatusBarLyricService.instance.clear();
      return;
    }

    _ensurePositionTimerRunning();
    _updateLyricInBackground(lyricState);
  }

  void _ensurePositionTimerRunning() {
    if (_positionTimer != null) return;
    _positionTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!state || !AudioPlayerService.instance.playing) {
        _stopPositionTimer();
        StatusBarLyricService.instance.clear();
        return;
      }
      final lyricState = ref.read(lyricControllerProvider);
      if (lyricState.lyrics.isEmpty) {
        _stopPositionTimer();
        StatusBarLyricService.instance.clear();
        return;
      }
      _updateLyricInBackground(lyricState);
    });
  }

  void _stopPositionTimer() {
    _positionTimer?.cancel();
    _positionTimer = null;
  }

  void _stopBackgroundUpdate() {
    _stopPositionTimer();
    _playingSubscription?.cancel();
    _playingSubscription = null;
    _trackSubscription?.cancel();
    _trackSubscription = null;
    _lyricStateSubscription?.close();
    _lyricStateSubscription = null;
  }

  void _updateLyricInBackground(LyricState lyricState) {
    final currentPosition = AudioPlayerService.instance.position;
    final displayLyrics = lyricState.displayLyrics;
    final currentLyric =
        LyricParser.getCurrentLyric(displayLyrics, currentPosition);

    if (currentLyric != null && currentLyric.trim().isNotEmpty) {
      final trackTitle = AudioPlayerService.instance.currentTrack?.title;
      StatusBarLyricService.instance.updateLyric(
        currentLyric,
        title: trackTitle,
      );
    } else {
      StatusBarLyricService.instance.clear();
    }
  }
}
