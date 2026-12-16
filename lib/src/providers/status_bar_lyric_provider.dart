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
      _updateLyricInBackground();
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
      _updateLyricInBackground();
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
    _log.captureOutput('[StatusBarLyric] 启动状态栏歌词后台同步');

    // 确保字幕自动加载器处于激活状态
    ref.read(lyricAutoLoaderProvider);

    // 200ms 轮询间隔兼顾实时性与 Android 通知频率限制
    _positionTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (AudioPlayerService.instance.playing) {
        _updateLyricInBackground();
      }
    });

    _playingSubscription =
        AudioPlayerService.instance.playerStateStream.listen((_) {
      _updateLyricInBackground();
    });

    _trackSubscription =
        AudioPlayerService.instance.currentTrackStream.listen((track) {
      if (track?.id != _lastTrackId) {
        _lastTrackId = track?.id;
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
      }
    });

    _lyricStateSubscription = ref.listen<LyricState>(
      lyricControllerProvider,
      (previous, next) {
        if ((previous?.isLoading == true && next.isLoading == false) ||
            (previous?.lyrics != next.lyrics && !next.isLoading)) {
          _updateLyricInBackground();
        }
      },
    );
  }

  void _stopBackgroundUpdate() {
    _positionTimer?.cancel();
    _positionTimer = null;
    _playingSubscription?.cancel();
    _playingSubscription = null;
    _trackSubscription?.cancel();
    _trackSubscription = null;
    _lyricStateSubscription?.close();
    _lyricStateSubscription = null;
  }

  void _updateLyricInBackground() {
    if (!state) return;

    final isPlaying = AudioPlayerService.instance.playing;
    if (!isPlaying) {
      StatusBarLyricService.instance.clear();
      return;
    }

    final lyricState = ref.read(lyricControllerProvider);
    if (lyricState.lyrics.isEmpty) {
      StatusBarLyricService.instance.clear();
      return;
    }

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
