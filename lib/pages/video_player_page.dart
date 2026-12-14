import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_subtitle/flutter_subtitle.dart' hide Subtitle;
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import 'package:zenbu/utils/player_controller_factory.dart';
import 'package:zenbu/services/mangayomi/models/extensions_models.dart';
import 'package:zenbu/services/mangayomi/eval/javascript/service.dart';
import 'package:zenbu/services/mangayomi/eval/interface.dart';
import 'package:zenbu/services/repo_service.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:zenbu/services/progress_service.dart';
import 'package:zenbu/services/discord_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zenbu/components/video_player_page/video_player_gesture_handler.dart';
import 'package:zenbu/components/video_player_page/buffered_seek_bar_painter.dart';
import 'package:zenbu/components/video_player_page/video_player_controls_overlay.dart';
import 'package:zenbu/components/video_player_page/video_player_settings_modal.dart';
import 'package:zenbu/components/video_player_page/custom_subtitle_view.dart';
import 'package:zenbu/components/video_player_page/video_player_error_view.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class SkipTime {
  final double startTime;
  final double endTime;
  final String skipType;

  SkipTime({
    required this.startTime,
    required this.endTime,
    required this.skipType,
  });
}

enum VideoZoomMode { fit, fill, stretch }

class VideoPlayerPage extends StatefulWidget {
  final ExtEpisode episode;
  final ExtSource source;
  final String animeTitle;
  final String? coverImage;
  final int? malId;
  final int? mediaId;
  final List<ExtEpisode>? allEpisodes;

  const VideoPlayerPage({
    super.key,
    required this.episode,
    required this.source,
    required this.animeTitle,
    this.coverImage,
    this.malId,
    this.mediaId,
    this.allEpisodes,
  });

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  VideoZoomMode _zoomMode = VideoZoomMode.fit;

  void _toggleZoomMode() {
    _startControlsTimer();
    setState(() {
      switch (_zoomMode) {
        case VideoZoomMode.fit:
          _zoomMode = VideoZoomMode.fill;
          Fluttertoast.showToast(msg: context.l10n.zoomFill);
          break;
        case VideoZoomMode.fill:
          _zoomMode = VideoZoomMode.stretch;
          Fluttertoast.showToast(msg: context.l10n.zoomStretch);
          break;
        case VideoZoomMode.stretch:
          _zoomMode = VideoZoomMode.fit;
          Fluttertoast.showToast(msg: context.l10n.zoomFitDefault);
          break;
      }
    });
  }

  String _getZoomModeName() {
    switch (_zoomMode) {
      case VideoZoomMode.fill:
        return context.l10n.fill;
      case VideoZoomMode.stretch:
        return context.l10n.stretch;
      case VideoZoomMode.fit:
        return context.l10n.fit;
    }
  }

  static const _pipChannel = MethodChannel('zenbu/pip');
  bool _isInPip = false;
  bool _lastIsPlaying = false;
  List<ExtVideo> _videos = [];
  ExtVideo? _selectedVideo;

  Player? _player;
  VideoController? _videoController;
  final List<StreamSubscription<dynamic>> _playerSubs = [];
  bool _isPlayerInitialized = false;
  bool _isPlaying = false;
  bool _isBuffering = false;
  Duration _bufferPosition = Duration.zero;
  List<AudioTrack> _availableAudioTracks = [];
  AudioTrack _selectedAudioTrack = AudioTrack.auto();
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  File? _tempDataPlaylistFile;

  ExtensionService? _jsEngine;

  bool _isLoading = true;
  bool _isInitializingStage = false;
  String? _errorMessage;
  Duration _currentPosition = Duration.zero;
  Duration _totalDuration = Duration.zero;
  bool _isHolding2x = false;
  double _currentPlaybackSpeed = 1.0;
  bool _isControlsLocked = false;

  int _autoRetryCount = 0;
  static const int _maxAutoRetries = 10;
  bool _isAutoRetrying = false;
  bool _playerFailed = false;
  bool _wasPlaybackEstablished = false;

  final GlobalKey _repaintKey = GlobalKey();
  Uint8List? _lastFrameBytes;

  Future<void> _captureCurrentFrame() async {
    try {
      final RenderRepaintBoundary? boundary =
          _repaintKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary != null && boundary.hasSize) {
        final image = await boundary.toImage(pixelRatio: 1.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          _lastFrameBytes = byteData.buffer.asUint8List();
        }
      }
    } catch (_) {}
  }

  Future<void> _triggerAutoRetry() async {
    if (!_wasPlaybackEstablished) return;

    if (_autoRetryCount < _maxAutoRetries) {
      _autoRetryCount++;

      if (!_isAutoRetrying) {
        _isAutoRetrying = true;

        await _captureCurrentFrame();

        final player = _player;
        if (player != null && _isPlayerInitialized) {
          final pos = player.state.position;
          final dur = player.state.duration;
          if (pos > Duration.zero) _currentPosition = pos;
          if (dur > Duration.zero) _totalDuration = dur;
          try {
            await player.pause();
          } catch (_) {}
        }

        if (mounted) {
          setState(() {
            _errorMessage = null;
            _isLoading = false;
          });
        }
      }

      await Future.delayed(const Duration(seconds: 3));
      if (!mounted) return;
      _fetchVideoList();
    } else {
      _disposePlayer();
      if (mounted) {
        setState(() {
          _isAutoRetrying = false;
          _playerFailed = true;
          _lastFrameBytes = null;
          _errorMessage = context.l10n.unableToLoadVideoStream;
          _isLoading = false;
        });
      }
    }
  }

  void _onLongPressStart() {
    if (_isControlsLocked) return;
    if (_player != null && _isPlayerInitialized) {
      _hideControls();
      _player!.setRate(2.0);
      HapticFeedback.mediumImpact();
      setState(() {
        _isHolding2x = true;
      });
    }
  }

  void _onLongPressEnd() {
    if (_player != null && _isPlayerInitialized) {
      _player!.setRate(_currentPlaybackSpeed);
    }
    if (_isHolding2x) {
      setState(() {
        _isHolding2x = false;
      });
    }
  }

  late ExtEpisode _currentEpisode;
  ExtEpisode? _nextEpisode;
  DateTime? _lastProgressSaveTime;

  void _saveEpisodeProgress(int posSec, int durSec) {
    if (widget.mediaId == null || durSec <= 0) return;
    ProgressService.saveAnimeProgress(
      mediaId: widget.mediaId!,
      episodeUrl: _currentEpisode.url,
      episodeName: _currentEpisode.name,
      positionSeconds: posSec,
      durationSeconds: durSec,
    );
  }

  void _updateNextEpisode() {
    if (widget.allEpisodes == null || widget.allEpisodes!.isEmpty) {
      _nextEpisode = null;
      return;
    }
    _nextEpisode = findNextEpisode(_currentEpisode, widget.allEpisodes!);
  }

  void _playNextEpisode() {
    if (_nextEpisode == null) return;

    final player = _player;
    if (player != null && _isPlayerInitialized) {
      final pos = player.state.position.inSeconds;
      final dur = player.state.duration.inSeconds;
      _saveEpisodeProgress(pos, dur);
      try {
        player.pause();
      } catch (_) {}
    }

    _disposePlayer();

    setState(() {
      _currentEpisode = _nextEpisode!;
      _updateNextEpisode();
      _videos = [];
      _selectedVideo = null;
      _currentPosition = Duration.zero;
      _wasPlaybackEstablished = false;
      _isLoading = true;
      _isInitializingStage = false;
    });

    _fetchVideoList();
  }

  void _skipSeconds(int seconds) {
    final player = _player;
    if (player == null || !_isPlayerInitialized) {
      return;
    }

    final currentPos = player.state.position;
    final totalDuration = player.state.duration;

    Duration newPos = currentPos + Duration(seconds: seconds);
    if (newPos < Duration.zero) {
      newPos = Duration.zero;
    } else if (totalDuration > Duration.zero && newPos > totalDuration) {
      newPos = totalDuration;
    }

    player.seek(newPos);
  }

  final ValueNotifier<SkipTime?> _activeSkipTimeNotifier =
      ValueNotifier<SkipTime?>(null);
  List<SkipTime> _skipTimes = [];

  ExtSubtitle? _selectedSubtitle;
  SubtitleController? _activeSubtitleCtrl;
  SubtitleConfig _subtitleConfig = const SubtitleConfig();

  Future<void> _loadSubtitleConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('zenbu_subtitle_config');
      if (raw != null) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        if (mounted) {
          setState(() {
            _subtitleConfig = SubtitleConfig.fromJson(map);
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _saveSubtitleConfig(SubtitleConfig config) async {
    setState(() {
      _subtitleConfig = config;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'zenbu_subtitle_config',
        jsonEncode(config.toJson()),
      );
    } catch (_) {}
  }

  bool _showControls = true;
  Timer? _controlsTimer;
  bool _isDraggingSlider = false;
  double _sliderDragValue = 0.0;

  List<ExtSubtitle> get _allSubtitles {
    final Map<String, ExtSubtitle> unique = {};
    for (final video in _videos) {
      for (final sub in video.subtitles) {
        if (sub.file.isNotEmpty) {
          final suffix = ' - ${video.quality}';
          final newLabel = sub.label.contains(suffix)
              ? sub.label
              : '${sub.label}$suffix';
          unique.putIfAbsent(
            sub.file,
            () => ExtSubtitle(file: sub.file, label: newLabel),
          );
        }
      }
    }
    return unique.values.toList();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSubtitleConfig();
    _currentEpisode = widget.episode;
    _updateNextEpisode();
    _fetchVideoList();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && route.animation != null) {
        if (route.animation!.isCompleted) {
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
          SystemChrome.setPreferredOrientations([
            DeviceOrientation.portraitUp,
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
        } else {
          void listener(AnimationStatus status) {
            if (status == AnimationStatus.completed) {
              SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
              SystemChrome.setPreferredOrientations([
                DeviceOrientation.portraitUp,
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]);
              route.animation?.removeStatusListener(listener);
            }
          }

          route.animation!.addStatusListener(listener);
        }
      } else {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
    });

    _pipChannel
        .invokeMethod<bool>('isInPip')
        .then((inPip) {
          if (inPip == true && mounted) {
            setState(() {
              _isInPip = true;
            });
          }
        })
        .catchError((_) {});

    _pipChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onPipModeChanged':
          final isInPip = call.arguments as bool;
          if (mounted) {
            setState(() {
              _isInPip = isInPip;
            });
            if (!isInPip) {
              if (_isPlaying) {
                try {
                  WakelockPlus.enable();
                } catch (_) {}
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _isPlaying) {
                    try {
                      WakelockPlus.enable();
                    } catch (_) {}
                  }
                });
              }
            }
          }
          break;
        case 'onPipPlayPausePressed':
          if (_player != null && _isPlayerInitialized) {
            if (_isPlaying) {
              await _player!.pause();
              try {
                await WakelockPlus.disable();
              } catch (_) {}
              _pipChannel.invokeMethod('setVideoPlaying', {'isPlaying': false});
            } else {
              await _player!.play();
              try {
                await WakelockPlus.enable();
              } catch (_) {}
              _pipChannel.invokeMethod('setVideoPlaying', {'isPlaying': true});
            }
            if (mounted) setState(() {});
          }
          break;
        case 'onPipRewindPressed':
          if (_player != null && _isPlayerInitialized) {
            final current = _player!.state.position;
            final target = current - const Duration(seconds: 10);
            await _player!.seek(
              target < Duration.zero ? Duration.zero : target,
            );
          }
          break;
        case 'onPipForwardPressed':
          if (_player != null && _isPlayerInitialized) {
            final current = _player!.state.position;
            final duration = _player!.state.duration;
            final target = current + const Duration(seconds: 10);
            await _player!.seek(
              duration > Duration.zero && target > duration ? duration : target,
            );
          }
          break;
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_isInPip && _isPlaying) {
        try {
          WakelockPlus.enable();
        } catch (_) {}
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pipChannel.setMethodCallHandler(null);
    try {
      WakelockPlus.disable();
    } catch (_) {}
    _activeSkipTimeNotifier.dispose();
    _positionNotifier.dispose();
    if (_player != null && _isPlayerInitialized) {
      final pos = _player!.state.position.inSeconds;
      final dur = _player!.state.duration.inSeconds;
      _saveEpisodeProgress(pos, dur);
    }
    _disposePlayer();
    _disposeEngine();
    _lastFrameBytes = null;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([]);
    DiscordService.clearPresence();
    super.dispose();
  }

  void _disposePlayer() {
    for (final sub in _playerSubs) {
      try {
        sub.cancel();
      } catch (_) {}
    }
    _playerSubs.clear();

    final player = _player;
    _player = null;
    _videoController = null;
    _isPlayerInitialized = false;
    _isPlaying = false;
    _isBuffering = false;
    _bufferPosition = Duration.zero;
    _availableAudioTracks = [];
    _selectedAudioTrack = AudioTrack.auto();
    _lastIsPlaying = false;

    try {
      player?.pause();
    } catch (_) {}
    try {
      WakelockPlus.disable();
    } catch (_) {}
    _pipChannel.invokeMethod('setVideoPlaying', {'isPlaying': false});
    if (player != null) {
      unawaited(player.dispose());
    }
    unawaited(_cleanupTempDataFile());
  }

  Future<void> _cleanupTempDataFile() async {
    final f = _tempDataPlaylistFile;
    _tempDataPlaylistFile = null;
    if (f != null) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  void _handlePlayingStateChanged(bool isPlaying) {
    _isPlaying = isPlaying;
    if (isPlaying != _lastIsPlaying) {
      _lastIsPlaying = isPlaying;
      if (isPlaying) {
        try {
          WakelockPlus.enable();
        } catch (_) {}
      } else {
        try {
          WakelockPlus.disable();
        } catch (_) {}
      }
      _pipChannel.invokeMethod('setVideoPlaying', {'isPlaying': isPlaying});
      if (isPlaying) {
        final curIdx = widget.allEpisodes != null
            ? widget.allEpisodes!.indexWhere(
                (e) => e.url == _currentEpisode.url,
              )
            : -1;
        final epNumStr = curIdx >= 0 ? "${curIdx + 1}" : "";
        final episodeText = epNumStr.isNotEmpty
            ? (_currentEpisode.name.contains(epNumStr)
                  ? _currentEpisode.name
                  : "Ep. $epNumStr: ${_currentEpisode.name}")
            : _currentEpisode.name;

        DiscordService.updateWatchingStatus(
          animeTitle: widget.animeTitle,
          episodeDetails: episodeText,
          imageUrl: widget.coverImage,
          mediaId: widget.mediaId,
        );
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _enterPipMode() async {
    try {
      await _pipChannel.invokeMethod('enterPip');
    } catch (_) {}
  }

  void _disposeEngine() {
    _jsEngine?.dispose();
    _jsEngine = null;
  }

  void _startControlsTimer() {
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControlsVisibility() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _startControlsTimer();
  }

  void _hideControls() {
    _controlsTimer?.cancel();
    if (mounted && _showControls) {
      setState(() => _showControls = false);
    }
  }

  void _toggleOrientation() {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    if (isLandscape) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  void _toggleControlsLock() {
    HapticFeedback.lightImpact();
    setState(() {
      _isControlsLocked = !_isControlsLocked;
      _showControls = true;
    });
    _startControlsTimer();
  }

  Future<void> _fetchVideoList() async {
    if (_autoRetryCount == 0) {
      setState(() {
        _isLoading = true;
        _isInitializingStage = false;
        _errorMessage = null;
      });
    } else {
      setState(() {
        _errorMessage = null;
      });
    }

    if (widget.source.id == -1) {
      final List<ExtSubtitle> localSubtitles = [];
      final List<ExtAudio> localAudios = [];
      try {
        final videoFile = File(_currentEpisode.url);
        final parentDir = videoFile.parent;
        if (await parentDir.exists()) {
          final dotIdx = videoFile.path.lastIndexOf('.');
          final videoNameWithoutExt = dotIdx != -1
              ? videoFile.path.substring(0, dotIdx)
              : videoFile.path;
          final baseLower = videoNameWithoutExt.toLowerCase();

          final audiosManifest = File('$videoNameWithoutExt.audios.json');
          if (await audiosManifest.exists()) {
            try {
              final decoded = jsonDecode(await audiosManifest.readAsString());
              if (decoded is List) {
                for (final entry in decoded.whereType<Map>()) {
                  final f = entry['file']?.toString() ?? '';
                  final l = entry['label']?.toString() ?? 'Audio';
                  if (f.isNotEmpty && await File(f).exists()) {
                    localAudios.add(ExtAudio(file: f, label: l));
                  }
                }
              }
            } catch (_) {}
          }

          const subsExtensions = ['.srt', '.vtt', '.ass', '.ssa'];
          const audioExtensions = [
            '.m4a',
            '.aac',
            '.mp3',
            '.opus',
            '.ogg',
            '.flac',
            '.weba',
            '.mp4',
            '.ts',
          ];
          final parentEntities = parentDir.listSync();
          for (final entity in parentEntities) {
            if (entity is File) {
              final pathLower = entity.path.toLowerCase();
              if (localAudios.isEmpty &&
                  pathLower.startsWith('$baseLower.audio') &&
                  audioExtensions.any((ext) => pathLower.endsWith(ext))) {
                localAudios.add(
                  ExtAudio(file: entity.path, label: 'Downloaded Audio'),
                );
                continue;
              }
              if (subsExtensions.any((ext) => pathLower.endsWith(ext))) {
                final subDot = entity.path.lastIndexOf('.');
                if (subDot == -1) continue;
                final subNameWithoutExt = entity.path.substring(0, subDot);
                if (subNameWithoutExt.toLowerCase().startsWith(baseLower)) {
                  String label = 'Local';
                  final suffix = subNameWithoutExt.substring(
                    videoNameWithoutExt.length,
                  );
                  if (suffix.startsWith('.')) {
                    label = suffix.substring(1).toUpperCase();
                  } else if (suffix.isNotEmpty) {
                    label = suffix.trim();
                  }
                  localSubtitles.add(
                    ExtSubtitle(file: entity.path, label: label),
                  );
                }
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[LOCAL MEDIA SCAN ERROR] $e');
      }

      final localVideo = ExtVideo(
        url: _currentEpisode.url,
        originalUrl: _currentEpisode.url,
        quality: 'Local',
        headers: {},
        subtitles: localSubtitles,
        audios: localAudios,
      );

      setState(() {
        _videos = [localVideo];
        _selectedVideo = localVideo;
        _isLoading = false;
      });

      await _initializePlayer();
      return;
    }

    try {
      final engine = await RepoService.loadExtensionEngine(widget.source);
      final rawList = await engine.getVideoList(_currentEpisode.url);

      _disposeEngine();
      _jsEngine = engine;

      if (!mounted) return;

      final List<ExtVideo> list = rawList
          .map((e) => ExtVideo.fromJson(e.toJson()))
          .toList();

      if (list.isEmpty) {
        if (_wasPlaybackEstablished && _autoRetryCount < _maxAutoRetries) {
          _triggerAutoRetry();
          return;
        }
        _disposePlayer();
        setState(() {
          _isAutoRetrying = false;
          _playerFailed = _wasPlaybackEstablished;
          _lastFrameBytes = null;
          _errorMessage = context.l10n.noVideoStreamsFound;
          _isLoading = false;
        });
        return;
      }

      setState(() {
        _videos = list;
        _selectedVideo = list.first;
      });

      await _initializePlayer();
    } catch (e) {
      if (!mounted) return;
      if (_wasPlaybackEstablished && _autoRetryCount < _maxAutoRetries) {
        _triggerAutoRetry();
        return;
      }
      _disposePlayer();
      setState(() {
        _isAutoRetrying = false;
        _playerFailed = _wasPlaybackEstablished;
        _lastFrameBytes = null;
        _errorMessage = context.l10n.unableToLoadVideoStream;
        _isLoading = false;
      });
    }
  }

  Future<_ResolvedStream> _resolveRedirects(
    String url,
    Map<String, String> headers,
  ) async {
    if (url.startsWith('data:')) {
      String? mime;
      final commaIndex = url.indexOf(',');
      if (commaIndex != -1) {
        final header = url.substring(5, commaIndex);
        final parts = header.split(';');
        if (parts.isNotEmpty && parts[0].isNotEmpty) {
          mime = parts[0];
        }
      }
      return _ResolvedStream(url, mime);
    }
    String currentUrl = url;
    String? contentType;
    final client = http.Client();
    try {
      var request = http.Request('GET', Uri.parse(currentUrl))
        ..followRedirects = false;
      headers.forEach((k, v) => request.headers[k] = v);

      var response = await client.send(request);
      contentType = response.headers['content-type'];
      await response.stream.listen((_) {}).cancel();

      int redirectCount = 0;
      while (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          redirectCount < 10) {
        final location = response.headers['location'];
        if (location == null) break;

        final uri = Uri.parse(currentUrl);
        currentUrl = uri.resolve(location).toString();
        redirectCount++;

        request = http.Request('GET', Uri.parse(currentUrl))
          ..followRedirects = false;
        headers.forEach((k, v) => request.headers[k] = v);
        response = await client.send(request);
        contentType = response.headers['content-type'];
        await response.stream.listen((_) {}).cancel();
      }
    } catch (_) {
    } finally {
      client.close();
    }
    return _ResolvedStream(currentUrl, contentType);
  }

  Future<File?> _materializeDataUri(String dataUri) async {
    final commaIdx = dataUri.indexOf(',');
    if (commaIdx == -1) return null;
    final header = dataUri.substring(5, commaIdx).toLowerCase();
    final payload = dataUri.substring(commaIdx + 1);
    final Uint8List bytes = header.contains(';base64')
        ? base64Decode(payload)
        : Uint8List.fromList(utf8.encode(Uri.decodeComponent(payload)));
    final ext = header.contains('mpegurl') ? '.m3u8' : '.bin';
    final tempDir = await getTemporaryDirectory();
    final file = File(
      '${tempDir.path}/zenbu_data_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<bool> _isLocalVideoFileValid(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return false;
      final length = await file.length();
      if (length < 50 * 1024) return false;

      final handle = await file.open(mode: FileMode.read);
      final bytes = await handle.read(512);
      await handle.close();

      if (bytes.isEmpty) return false;

      final snippet = utf8
          .decode(bytes, allowMalformed: true)
          .trimLeft()
          .toLowerCase();
      if (snippet.startsWith('<html>') ||
          snippet.startsWith('<!doctype html') ||
          snippet.startsWith('<head') ||
          snippet.startsWith('<script') ||
          snippet.startsWith('{"error"') ||
          snippet.startsWith('{"message"')) {
        return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _initializePlayer() async {
    final video = _selectedVideo;
    if (video == null) return;
    if (!mounted) return;

    if (_autoRetryCount == 0) {
      setState(() {
        _isLoading = true;
        _isInitializingStage = true;
      });
    }

    Player? newPlayer;
    VideoController? newVideoController;
    final List<StreamSubscription<dynamic>> pendingSubs = [];
    File? tempDataFile;

    try {
      _skipTimes = [];
      _activeSkipTimeNotifier.value = null;

      final headers = Map<String, String>.from(video.headers);
      if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
        headers['User-Agent'] =
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
      }

      if (!mounted) return;

      final bool isDataUri = video.url.startsWith('data:');
      final bool isLocal =
          !isDataUri &&
          (video.url.startsWith('file://') || File(video.url).existsSync());

      late final String playableUri;
      if (isDataUri) {
        tempDataFile = await _materializeDataUri(video.url);
        if (tempDataFile == null) {
          throw Exception('Invalid data URI stream.');
        }
        playableUri = tempDataFile.path;
      } else if (isLocal) {
        final filePath = video.url.startsWith('file://')
            ? Uri.parse(video.url).toFilePath()
            : video.url;
        final isValid = await _isLocalVideoFileValid(filePath);
        if (!isValid) {
          if (!mounted) return;
          setState(() {
            _errorMessage = context.l10n.downloadedVideoCorrupt;
            _isLoading = false;
          });
          return;
        }
        playableUri = filePath;
      } else {
        playableUri = video.url;
      }

      Duration targetPosition = _currentPosition;
      if (targetPosition == Duration.zero && _autoRetryCount == 0) {
        final mediaId = widget.mediaId;
        if (mediaId != null) {
          final pos = await ProgressService.getAnimeEpisodeProgressPosition(
            mediaId: mediaId,
            episodeUrl: _currentEpisode.url,
            episodeName: _currentEpisode.name,
          );
          if (pos != null && pos > 0) {
            targetPosition = Duration(seconds: pos);
          }
        }
      }
      if (!mounted) return;

      newPlayer = Player(configuration: const PlayerConfiguration());
      newVideoController = await createMediaKitVideoController(newPlayer);

      final readyCompleter = Completer<void>();
      void maybeReady() {
        if (readyCompleter.isCompleted || newPlayer == null) return;
        final st = newPlayer.state;
        final hasTracks =
            st.tracks.video.any((t) => t.id != 'auto' && t.id != 'no') ||
            st.tracks.audio.any((t) => t.id != 'auto' && t.id != 'no');
        if (st.duration > Duration.zero ||
            (st.width != null && st.width! > 0) ||
            hasTracks) {
          readyCompleter.complete();
        }
      }

      pendingSubs.add(newPlayer.stream.duration.listen((_) => maybeReady()));
      pendingSubs.add(newPlayer.stream.tracks.listen((_) => maybeReady()));
      pendingSubs.add(newPlayer.stream.width.listen((_) => maybeReady()));

      await newPlayer.open(
        Media(
          playableUri,
          httpHeaders: (isLocal || isDataUri) ? null : headers,
          start: targetPosition > Duration.zero ? targetPosition : null,
        ),
        play: false,
      );

      await readyCompleter.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () {},
      );
      if (!mounted) {
        for (final s in pendingSubs) {
          unawaited(s.cancel());
        }
        unawaited(newPlayer.dispose());
        if (tempDataFile != null && await tempDataFile.exists()) {
          unawaited(tempDataFile.delete());
        }
        return;
      }

      if (video.audios.isNotEmpty) {
        for (int i = video.audios.length - 1; i >= 0; i--) {
          final aud = video.audios[i];
          if (aud.file.isEmpty) continue;
          try {
            await newPlayer.setAudioTrack(
              AudioTrack.uri(aud.file, title: aud.label, language: 'auto'),
            );
          } catch (_) {}
        }
      }

      if (_currentPlaybackSpeed != 1.0) {
        await newPlayer.setRate(_currentPlaybackSpeed);
      }

      for (final s in pendingSubs) {
        await s.cancel();
      }
      pendingSubs.clear();

      for (final oldSub in _playerSubs) {
        await oldSub.cancel();
      }
      _playerSubs.clear();

      final oldPlayer = _player;
      final oldTempFile = _tempDataPlaylistFile;
      _tempDataPlaylistFile = tempDataFile;
      tempDataFile = null;

      _player = newPlayer;
      _videoController = newVideoController;

      _bindPlayerStreams(newPlayer);

      if (video.subtitles.isNotEmpty) {
        final firstSub = video.subtitles.first;
        final matchedSub = _allSubtitles.firstWhere(
          (s) => s.file == firstSub.file,
          orElse: () => firstSub,
        );
        await _loadSubtitle(matchedSub);
      } else {
        _selectedSubtitle = null;
        _activeSubtitleCtrl = null;
        await newPlayer.setSubtitleTrack(SubtitleTrack.no());
      }

      if (!mounted) return;

      bool loadedLocalSkip = false;
      if (isLocal) {
        loadedLocalSkip = await _loadLocalSkipTimes(playableUri);
        if (!mounted) return;
      }

      final malId = widget.malId;
      if (!loadedLocalSkip && malId != null) {
        final curIdx = widget.allEpisodes != null
            ? widget.allEpisodes!.indexWhere(
                (e) => e.url == _currentEpisode.url,
              )
            : -1;
        final double? epNum = curIdx >= 0
            ? (curIdx + 1).toDouble()
            : ProgressService.parseEpisodeNumber(
                _currentEpisode.url,
                _currentEpisode.name,
              );
        if (epNum != null) {
          final durationSec = newPlayer.state.duration.inSeconds;
          await _fetchSkipTimes(malId, epNum, durationSec);
          if (!mounted) return;
        }
      }

      if (oldTempFile != null) {
        unawaited(oldTempFile.delete().catchError((_) => oldTempFile));
      }

      setState(() {
        _isPlayerInitialized = true;
        _currentPosition = targetPosition;
        _totalDuration = newPlayer!.state.duration;
        _availableAudioTracks = newPlayer.state.tracks.audio;
        _selectedAudioTrack = newPlayer.state.track.audio;
        _isLoading = false;
        _showControls = true;
        _isAutoRetrying = false;
        _playerFailed = false;
        _wasPlaybackEstablished = true;
        _autoRetryCount = 0;
        _errorMessage = null;
        _lastFrameBytes = null;
        _lastIsPlaying = true;
      });

      if (oldPlayer != null) {
        try {
          await oldPlayer.pause();
        } catch (_) {}
        unawaited(oldPlayer.dispose());
      }

      final playerToStart = newPlayer;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !identical(_player, playerToStart)) return;
        try {
          await playerToStart.play();
          WakelockPlus.enable();
          _pipChannel.invokeMethod('setVideoPlaying', {'isPlaying': true});
        } catch (_) {}
      });

      _startControlsTimer();
    } catch (e, stack) {
      debugPrint('[VIDEO PLAYER INIT EXCEPTION] $e\n$stack');
      for (final s in pendingSubs) {
        unawaited(s.cancel());
      }
      if (newPlayer != null && !identical(_player, newPlayer)) {
        unawaited(newPlayer.dispose());
      }
      if (tempDataFile != null) {
        unawaited(tempDataFile.delete().catchError((_) => tempDataFile!));
      }
      if (!mounted) return;
      if (_wasPlaybackEstablished && _autoRetryCount < _maxAutoRetries) {
        _triggerAutoRetry();
      } else {
        _disposePlayer();
        setState(() {
          _isAutoRetrying = false;
          _playerFailed = _wasPlaybackEstablished;
          _lastFrameBytes = null;
          _errorMessage = context.l10n.unableToLoadVideoStream;
          _isLoading = false;
        });
      }
    }
  }

  void _bindPlayerStreams(Player player) {
    _playerSubs.add(
      player.stream.playing.listen((playing) {
        if (!mounted || !identical(_player, player)) return;
        _handlePlayingStateChanged(playing);
      }),
    );

    _playerSubs.add(
      player.stream.buffering.listen((buffering) {
        if (!mounted || !identical(_player, player)) return;
        if (_isBuffering != buffering) {
          setState(() => _isBuffering = buffering);
        }
      }),
    );

    _playerSubs.add(
      player.stream.duration.listen((dur) {
        if (!mounted || !identical(_player, player)) return;
        if (dur > Duration.zero && dur != _totalDuration) {
          setState(() => _totalDuration = dur);
        }
      }),
    );

    _playerSubs.add(
      player.stream.buffer.listen((buf) {
        if (!mounted || !identical(_player, player)) return;
        _bufferPosition = buf;
      }),
    );

    _playerSubs.add(
      player.stream.tracks.listen((tracks) {
        if (!mounted || !identical(_player, player)) return;
        setState(() {
          _availableAudioTracks = tracks.audio;
        });
      }),
    );

    _playerSubs.add(
      player.stream.track.listen((track) {
        if (!mounted || !identical(_player, player)) return;
        setState(() {
          _selectedAudioTrack = track.audio;
        });
      }),
    );

    _playerSubs.add(
      player.stream.position.listen((pos) {
        if (!mounted || !identical(_player, player)) return;
        _positionNotifier.value = pos;
        if (pos > Duration.zero) {
          _currentPosition = pos;
        }
        if (!_isDraggingSlider) {
          setState(() {});
        }
        final currentPosSec = pos.inSeconds;
        final totalDurSec = player.state.duration.inSeconds;
        final now = DateTime.now();
        if (_lastProgressSaveTime == null ||
            now.difference(_lastProgressSaveTime!) >
                const Duration(seconds: 5)) {
          _lastProgressSaveTime = now;
          _saveEpisodeProgress(currentPosSec, totalDurSec);
        }

        final currentSec = pos.inMilliseconds / 1000.0;
        SkipTime? matchingSkip;
        for (final skip in _skipTimes) {
          if (currentSec >= skip.startTime && currentSec <= skip.endTime) {
            matchingSkip = skip;
            break;
          }
        }
        if (matchingSkip != _activeSkipTimeNotifier.value) {
          _activeSkipTimeNotifier.value = matchingSkip;
        }
      }),
    );

    _playerSubs.add(
      player.stream.completed.listen((completed) {
        if (!mounted || !identical(_player, player)) return;
        if (completed) {
          _handlePlayingStateChanged(false);
        }
      }),
    );

    _playerSubs.add(
      player.stream.error.listen((err) {
        if (!mounted || !identical(_player, player)) return;
        final lower = err.toLowerCase();
        if (lower.contains('failed to open') ||
            lower.contains('http error 4') ||
            lower.contains('http error 5') ||
            lower.contains('server returned')) {
          if (!_isAutoRetrying) {
            _triggerAutoRetry();
          }
        }
      }),
    );
  }

  Future<String?> _fetchSubtitleBody(String url) async {
    const ua =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/120.0.0.0 Safari/537.36';

    Map<String, String> base = {};
    ExtVideo? matchingVideo;
    for (final v in _videos) {
      if (v.subtitles.any((s) => s.file == url)) {
        matchingVideo = v;
        break;
      }
    }
    if (matchingVideo != null) {
      base = Map<String, String>.from(matchingVideo.headers);
    } else {
      base = Map<String, String>.from(_selectedVideo?.headers ?? {});
    }
    final hasUserAgent = base.keys.any((k) => k.toLowerCase() == 'user-agent');
    if (!hasUserAgent) {
      base['User-Agent'] = ua;
    }

    if (!base.containsKey('Origin') && !base.containsKey('origin')) {
      final originParam = Uri.tryParse(url)?.queryParameters['origin'];
      if (originParam != null && originParam.isNotEmpty) {
        base['Origin'] = originParam;
        base.putIfAbsent(
          'Referer',
          () => originParam.endsWith('/') ? originParam : '$originParam/',
        );
      } else {
        final ref = base['Referer'] ?? base['referer'] ?? '';
        final refUri = Uri.tryParse(ref);
        if (refUri != null && refUri.hasScheme && refUri.hasAuthority) {
          base['Origin'] = '${refUri.scheme}://${refUri.host}';
        }
      }
    }

    final attempts = [
      () async {
        if (_jsEngine is JsExtensionService) {
          final body = await (_jsEngine as JsExtensionService).fetchUrl(
            url,
            base,
          );
          if (body != null && body.isNotEmpty) {
            return body;
          }
        }
        return null;
      },
      () async {
        final r = await http.get(Uri.parse(url), headers: base);
        return r.statusCode == 200
            ? utf8.decode(r.bodyBytes, allowMalformed: true)
            : null;
      },
      () async {
        final h = <String, String>{'User-Agent': ua};
        final ref = base['Referer'] ?? base['referer'];
        if (ref != null) h['Referer'] = ref;
        final r = await http.get(Uri.parse(url), headers: h);
        return r.statusCode == 200
            ? utf8.decode(r.bodyBytes, allowMalformed: true)
            : null;
      },
      () async {
        final r = await http.get(Uri.parse(url), headers: {'User-Agent': ua});
        return r.statusCode == 200
            ? utf8.decode(r.bodyBytes, allowMalformed: true)
            : null;
      },
      () async {
        final r = await http.get(Uri.parse(url));
        return r.statusCode == 200
            ? utf8.decode(r.bodyBytes, allowMalformed: true)
            : null;
      },
    ];

    for (final attempt in attempts) {
      try {
        final body = await attempt();
        if (body != null) return body;
      } catch (_) {}
    }
    return null;
  }

  Future<void> _loadSubtitle(ExtSubtitle sub) async {
    try {
      String? body;
      if (sub.file.contains('\n') || sub.file.contains('-->')) {
        body = sub.file;
      } else if (!sub.file.startsWith('http://') &&
          !sub.file.startsWith('https://')) {
        final filePath = sub.file.startsWith('file://')
            ? Uri.parse(sub.file).toFilePath()
            : sub.file;
        final file = File(filePath);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          body = utf8.decode(bytes, allowMalformed: true);
        }
      } else {
        final resolvedResult = await _resolveRedirects(
          sub.file,
          Map<String, String>.from(_selectedVideo?.headers ?? {}),
        );
        final resolvedUrl = resolvedResult.url;

        body = await _fetchSubtitleBody(resolvedUrl);
      }

      if (body == null) return;

      body = body.replaceAll('\uFEFF', '');
      final trimmed = body.trimLeft();
      if (trimmed.startsWith('[Script Info]') ||
          sub.file.toLowerCase().contains('.ass') ||
          sub.file.toLowerCase().contains('.ssa')) {
        await _player?.setSubtitleTrack(
          SubtitleTrack.data(body, title: sub.label),
        );
        if (mounted) {
          setState(() {
            _selectedSubtitle = sub;
            _activeSubtitleCtrl = null;
          });
        }
        return;
      }

      final format = trimmed.startsWith('WEBVTT')
          ? SubtitleFormat.webvtt
          : SubtitleFormat.srt;
      final ctrl = SubtitleController.string(body, format: format);
      await _player?.setSubtitleTrack(SubtitleTrack.no());

      if (mounted) {
        setState(() {
          _selectedSubtitle = sub;
          _activeSubtitleCtrl = ctrl;
        });
      }
    } catch (_) {}
  }

  void _disableSubtitles() {
    _player?.setSubtitleTrack(SubtitleTrack.no());
    setState(() {
      _selectedSubtitle = null;
      _activeSubtitleCtrl = null;
    });
  }

  void _setPlaybackSpeed(double speed) {
    if (_player != null && _isPlayerInitialized) {
      _player!.setRate(speed);
      setState(() {
        _currentPlaybackSpeed = speed;
      });
    }
  }

  List<AudioTrack> get _selectableAudioTracks {
    final real = _availableAudioTracks
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    if (real.isEmpty) return const [];
    return [...real, AudioTrack.no()];
  }

  void _showSettingsModal() {
    _startControlsTimer();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        return VideoPlayerSettingsModal(
          videos: _videos,
          selectedVideo: _selectedVideo,
          onQualitySelected: (video) {
            _currentPosition = _player?.state.position ?? Duration.zero;
            setState(() => _selectedVideo = video);
            _initializePlayer();
          },
          audioTracks: _selectableAudioTracks,
          selectedAudioTrack: _selectedAudioTrack,
          onAudioTrackSelected: (track) {
            _player?.setAudioTrack(track);
            setState(() => _selectedAudioTrack = track);
          },
          subtitles: _allSubtitles,
          selectedSubtitle: _selectedSubtitle,
          onSubtitleSelected: (sub) {
            if (sub == null) {
              _disableSubtitles();
            } else {
              _loadSubtitle(sub);
            }
          },
          currentSpeed: _currentPlaybackSpeed,
          onSpeedSelected: _setPlaybackSpeed,
          subtitleConfig: _subtitleConfig,
          onSubtitleConfigChanged: _saveSubtitleConfig,
          previewImageUrl: widget.coverImage,
        );
      },
    );
  }

  Future<bool> _loadLocalSkipTimes(String videoFilePath) async {
    try {
      final dotIdx = videoFilePath.lastIndexOf('.');
      final jsonPath = dotIdx != -1
          ? '${videoFilePath.substring(0, dotIdx)}.json'
          : '$videoFilePath.json';
      final jsonFile = File(jsonPath);
      if (await jsonFile.exists()) {
        final content = await jsonFile.readAsString();
        final data = jsonDecode(content);
        final List<SkipTime> parsedSkips = [];
        if (data is List) {
          for (final item in data) {
            if (item is Map) {
              final startTime =
                  double.tryParse(item['startTime'].toString()) ?? 0.0;
              final endTime =
                  double.tryParse(item['endTime'].toString()) ?? 0.0;
              final skipType = item['skipType']?.toString() ?? 'op';
              parsedSkips.add(
                SkipTime(
                  startTime: startTime,
                  endTime: endTime,
                  skipType: skipType,
                ),
              );
            }
          }
        } else if (data is Map && data['results'] is List) {
          for (final item in data['results']) {
            final interval = item['interval'];
            if (interval is Map) {
              final startTime =
                  double.tryParse(interval['startTime'].toString()) ?? 0.0;
              final endTime =
                  double.tryParse(interval['endTime'].toString()) ?? 0.0;
              final skipType = item['skipType']?.toString() ?? 'op';
              parsedSkips.add(
                SkipTime(
                  startTime: startTime,
                  endTime: endTime,
                  skipType: skipType,
                ),
              );
            }
          }
        }
        if (parsedSkips.isNotEmpty) {
          if (mounted) {
            setState(() => _skipTimes = parsedSkips);
          }
          return true;
        }
      }
    } catch (e) {
      debugPrint('[LOAD LOCAL SKIP TIMES ERROR] $e');
    }
    return false;
  }

  Future<void> _fetchSkipTimes(
    int malId,
    double episodeNum,
    int durationSeconds,
  ) async {
    try {
      final url =
          'https://api.aniskip.com/v2/skip-times/$malId/$episodeNum?types[]=op&types[]=ed&types[]=mixed-op&types[]=mixed-ed&types[]=recap&episodeLength=$durationSeconds';
      final res = await http.get(Uri.parse(url));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['found'] == true && data['results'] is List) {
          final List<SkipTime> parsedSkips = [];
          for (final item in data['results']) {
            final interval = item['interval'];
            if (interval is Map) {
              final startTime =
                  double.tryParse(interval['startTime'].toString()) ?? 0.0;
              final endTime =
                  double.tryParse(interval['endTime'].toString()) ?? 0.0;
              final skipType = item['skipType']?.toString() ?? 'op';
              parsedSkips.add(
                SkipTime(
                  startTime: startTime,
                  endTime: endTime,
                  skipType: skipType,
                ),
              );
            }
          }
          if (mounted) {
            setState(() => _skipTimes = parsedSkips);
          }
        }
      }
    } catch (_) {}
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      return '${twoDigits(duration.inHours)}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  Widget _buildSeekBar(
    Duration currentPosition,
    Duration totalDuration,
    Color primaryColor, {
    bool isLocked = false,
  }) {
    final double totalSec = totalDuration.inSeconds.toDouble();
    final double currentSec = currentPosition.inSeconds.toDouble().clamp(
      0.0,
      totalSec == 0 ? 1.0 : totalSec,
    );

    final double bufferedSec = _bufferPosition.inSeconds.toDouble();

    final double played = totalSec > 0 ? currentSec / totalSec : 0.0;
    final double buffered = totalSec > 0
        ? bufferedSec.clamp(0.0, totalSec) / totalSec
        : 0.0;

    final seekWidget = SizedBox(
      key: isLocked ? null : _seekBarKey,
      height: isLocked ? 14 : 28,
      child: CustomPaint(
        painter: BufferedSeekBarPainter(
          played: played,
          buffered: buffered,
          playedColor: primaryColor,
          bufferedColor: primaryColor.withAlpha(100),
          trackColor: Colors.white24,
          trackHeight: isLocked ? 2.0 : 4.0,
          thumbRadius: isLocked ? 0.0 : 8.0,
        ),
        child: const SizedBox.expand(),
      ),
    );

    if (isLocked) {
      return seekWidget;
    }

    double fractionFromGlobalX(double globalX) {
      final RenderBox? seekBox =
          _seekBarKey.currentContext?.findRenderObject() as RenderBox?;
      if (seekBox == null) return 0.0;
      const double thumbR = 8.0;
      final double trackWidth = seekBox.size.width - thumbR * 2;
      final double localX = seekBox.globalToLocal(Offset(globalX, 0)).dx;
      return ((localX - thumbR) / trackWidth).clamp(0.0, 1.0);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (details) {
        final fraction = fractionFromGlobalX(details.globalPosition.dx);
        final targetSec = (fraction * totalSec).toInt();
        _player?.seek(Duration(seconds: targetSec));
        _startControlsTimer();
      },
      onHorizontalDragStart: (details) {
        setState(() => _isDraggingSlider = true);
      },
      onHorizontalDragUpdate: (details) {
        final fraction = fractionFromGlobalX(details.globalPosition.dx);
        setState(() {
          _sliderDragValue = fraction * totalSec;
        });
      },
      onHorizontalDragEnd: (_) {
        _player?.seek(Duration(seconds: _sliderDragValue.toInt()));
        setState(() => _isDraggingSlider = false);
        _startControlsTimer();
      },
      child: seekWidget,
    );
  }

  final GlobalKey _seekBarKey = GlobalKey();

  Widget _buildVideoDisplay() {
    if (_player == null || !_isPlayerInitialized || _videoController == null) {
      return const SizedBox.shrink();
    }

    final BoxFit boxFit = switch (_zoomMode) {
      VideoZoomMode.fill => BoxFit.cover,
      VideoZoomMode.stretch => BoxFit.fill,
      VideoZoomMode.fit => BoxFit.contain,
    };

    return SizedBox.expand(
      child: Video(
        key: ValueKey(_videoController),
        controller: _videoController!,
        controls: NoVideoControls,
        wakelock: false,
        pauseUponEnteringBackgroundMode: false,
        fit: boxFit,
        subtitleViewConfiguration: const SubtitleViewConfiguration(
          visible: false,
        ),
      ),
    );
  }

  String _formatMpvSubtitleLines(List<String> lines) {
    final cleaned = <String>[];
    for (final line in lines) {
      final sanitized = line
          .replaceAll(RegExp(r'\{\\[^}]*\}'), '')
          .replaceAll(r'\N', '\n')
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\h', ' ')
          .trim();
      if (sanitized.isNotEmpty) {
        cleaned.add(sanitized);
      }
    }
    return cleaned.join('\n');
  }

  Widget _buildStyledSubtitleText(String text, {required bool isPip}) {
    if (text.isEmpty) return const SizedBox.shrink();

    if (isPip) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final targetFontSize =
              (width * 0.045 * (_subtitleConfig.effectiveFontSize / 20.0))
                  .clamp(8.5, 13.0);
          final scale = targetFontSize / _subtitleConfig.effectiveFontSize;

          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: constraints.maxHeight * 0.45,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.bottomCenter,
              child: CustomSubtitleView(
                text: text,
                config: _subtitleConfig,
                scale: scale,
              ),
            ),
          );
        },
      );
    }

    return CustomSubtitleView(text: text, config: _subtitleConfig);
  }

  Widget _buildSubtitleOverlay({bool isPip = false}) {
    final player = _player;
    if (player == null || !_isPlayerInitialized) {
      return const SizedBox.shrink();
    }

    final ctrl = _activeSubtitleCtrl;
    final Widget subtitleWidget = ctrl != null
        ? ValueListenableBuilder<Duration>(
            valueListenable: _positionNotifier,
            builder: (context, pos, child) {
              final text = ctrl.textFromMilliseconds(
                pos.inMilliseconds,
                ctrl.subtitles,
              );
              return _buildStyledSubtitleText(text, isPip: isPip);
            },
          )
        : StreamBuilder<List<String>>(
            initialData: player.state.subtitle,
            stream: player.stream.subtitle,
            builder: (context, snapshot) {
              final text = _formatMpvSubtitleLines(snapshot.data ?? const []);
              return _buildStyledSubtitleText(text, isPip: isPip);
            },
          );

    if (isPip) {
      return Positioned(
        left: 8.0,
        right: 8.0,
        bottom: 6.0,
        top: 6.0,
        child: IgnorePointer(child: subtitleWidget),
      );
    }

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 135),
      curve: _showControls ? Curves.easeOutCubic : Curves.easeInCubic,
      bottom: _showControls ? 86.0 : 20.0,
      left: 16.0,
      right: 16.0,
      child: IgnorePointer(child: subtitleWidget),
    );
  }

  Widget _buildPlayerUI() {
    final primaryColor = Theme.of(context).colorScheme.primary;

    final bool isPlayerInitialized =
        _player != null && _isPlayerInitialized && _videoController != null;
    final bool isPlayerReady = isPlayerInitialized && !_isAutoRetrying;

    if (!isPlayerReady && _errorMessage != null) {
      return const SizedBox.shrink();
    }

    final totalDuration = isPlayerReady
        ? (_player!.state.duration > Duration.zero
              ? _player!.state.duration
              : _totalDuration)
        : (_totalDuration != Duration.zero ? _totalDuration : Duration.zero);
    final isBuffering = _isAutoRetrying || (isPlayerReady && _isBuffering);
    final currentPosition = isPlayerReady
        ? (_isDraggingSlider
              ? Duration(seconds: _sliderDragValue.toInt())
              : _player!.state.position)
        : _currentPosition;

    return Stack(
      alignment: Alignment.center,
      children: [
        if (isPlayerInitialized)
          RepaintBoundary(key: _repaintKey, child: _buildVideoDisplay())
        else if (_lastFrameBytes != null)
          SizedBox.expand(
            child: Image.memory(
              _lastFrameBytes!,
              fit: _zoomMode == VideoZoomMode.fill
                  ? BoxFit.cover
                  : (_zoomMode == VideoZoomMode.stretch
                        ? BoxFit.fill
                        : BoxFit.contain),
            ),
          )
        else
          Container(color: Colors.black),

        Positioned.fill(
          child: Row(
            children: [
              Expanded(
                child: VideoPlayerGestureHandler(
                  isLeft: true,
                  isLocked: _isControlsLocked,
                  onTap: _toggleControlsVisibility,
                  onDoubleTap: () => _skipSeconds(-10),
                  onGestureTriggered: _hideControls,
                  onLongPressStart: _onLongPressStart,
                  onLongPressEnd: _onLongPressEnd,
                ),
              ),
              Expanded(
                child: VideoPlayerGestureHandler(
                  isLeft: false,
                  isLocked: _isControlsLocked,
                  onTap: _toggleControlsVisibility,
                  onDoubleTap: () => _skipSeconds(10),
                  onGestureTriggered: _hideControls,
                  onLongPressStart: _onLongPressStart,
                  onLongPressEnd: _onLongPressEnd,
                ),
              ),
            ],
          ),
        ),

        Positioned(
          top: 28.0,
          left: 0,
          right: 0,
          child: Center(
            child: AnimatedScale(
              scale: (!_isControlsLocked && _isHolding2x) ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 200),
              curve: _isHolding2x ? Curves.easeOutBack : Curves.easeIn,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: (!_isControlsLocked && _isHolding2x) ? 1.0 : 0.0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.4),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    left: false,
                    right: false,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '2x',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.5,
                          ),
                        ),
                        SizedBox(width: 4),
                        Icon(
                          Icons.fast_forward_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        if (isBuffering)
          Center(
            key: const Key('buffering_spinner_container'),
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: CircularProgressIndicator(
                  key: const Key('buffering_spinner'),
                  strokeWidth: 3,
                  valueColor: AlwaysStoppedAnimation<Color>(primaryColor),
                ),
              ),
            ),
          ),

        VideoPlayerControlsOverlay(
          visible: _showControls,
          isHolding: _isHolding2x,
          isLocked: _isControlsLocked,
          animeTitle: widget.animeTitle,
          episodeName: _currentEpisode.name,
          hasNextEpisode: _nextEpisode != null,
          isPlaying: isPlayerReady && _isPlaying,
          currentPositionText: _formatDuration(currentPosition),
          totalDurationText: _formatDuration(totalDuration),
          seekBar: _buildSeekBar(
            currentPosition,
            totalDuration,
            primaryColor,
            isLocked: _isControlsLocked,
          ),
          onZoomPressed: _toggleZoomMode,
          zoomModeName: _getZoomModeName(),
          onBackPressed: () async {
            final navigator = Navigator.of(context);
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
            await SystemChrome.setPreferredOrientations([
              DeviceOrientation.portraitUp,
            ]);
            navigator.pop();
          },
          onNextEpisodePressed: () {
            _startControlsTimer();
            _playNextEpisode();
          },
          onSettingsPressed: _showSettingsModal,
          onPipPressed: _enterPipMode,
          onPlayPausePressed: () async {
            _startControlsTimer();
            final player = _player;
            if (player != null && _isPlayerInitialized) {
              if (_isPlaying) {
                await player.pause();
                await WakelockPlus.disable();
              } else {
                await player.play();
                await WakelockPlus.enable();
              }
              if (mounted) setState(() {});
            }
          },
          onReplayPressed: () {
            _startControlsTimer();
            _skipSeconds(-10);
          },
          onForwardPressed: () {
            _startControlsTimer();
            _skipSeconds(10);
          },
          onSkip85Pressed: () {
            _startControlsTimer();
            _skipSeconds(85);
          },
          onRotatePressed: _toggleOrientation,
          onLockPressed: _toggleControlsLock,
          onBackgroundTap: _toggleControlsVisibility,
          onLongPressStart: _onLongPressStart,
          onLongPressEnd: _onLongPressEnd,
        ),

        _buildSubtitleOverlay(),

        AnimatedPositioned(
          duration: const Duration(milliseconds: 135),
          curve: _showControls ? Curves.easeOutCubic : Curves.easeInCubic,
          bottom: _showControls ? 124.0 : 90.0,
          right: 24.0,
          child: ValueListenableBuilder<SkipTime?>(
            valueListenable: _activeSkipTimeNotifier,
            builder: (context, activeSkip, child) {
              if (activeSkip == null || _isControlsLocked) {
                return const SizedBox.shrink();
              }

              final double currentSec = _player != null && _isPlayerInitialized
                  ? _player!.state.position.inMilliseconds / 1000.0
                  : 0.0;
              final bool isWithinFirst10Sec =
                  (currentSec - activeSkip.startTime) <= 10.0;
              final bool shouldShow = _showControls || isWithinFirst10Sec;

              return AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: shouldShow ? 1.0 : 0.0,
                child: IgnorePointer(
                  ignoring: !shouldShow,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.black87,
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white30),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () {
                      _startControlsTimer();
                      _player?.seek(
                        Duration(seconds: activeSkip.endTime.toInt()),
                      );
                    },
                    icon: const Icon(Icons.skip_next),
                    label: Text(
                      activeSkip.skipType == 'op' ||
                              activeSkip.skipType == 'mixed-op'
                          ? context.l10n.skipOpening
                          : activeSkip.skipType == 'ed' ||
                                activeSkip.skipType == 'mixed-ed'
                          ? context.l10n.skipEnding
                          : context.l10n.skipRecap,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isInPip) {
      if (_player != null && _isPlayerInitialized && _videoController != null) {
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            alignment: Alignment.center,
            children: [
              RepaintBoundary(child: _buildVideoDisplay()),
              _buildSubtitleOverlay(isPip: true),
            ],
          ),
        );
      }
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_isControlsLocked) {
          if (!_showControls) {
            _toggleControlsVisibility();
          }
          return;
        }
        final navigator = Navigator.of(context);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);
        navigator.pop(result);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: null,
        body: Center(
          child: _isLoading
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircularProgressIndicator.adaptive(
                      valueColor: AlwaysStoppedAnimation<Color>(
                        Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      _isInitializingStage
                          ? context.l10n.initializingPlayer
                          : context.l10n.resolvingStreamLinks,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ],
                )
              : (_playerFailed || _errorMessage != null)
              ? VideoPlayerErrorView(
                  playerFailed: _playerFailed,
                  errorMessage: _errorMessage,
                  isLocalSource: widget.source.id == -1,
                  episodeUrl: widget.episode.url,
                  onRetry: () {
                    if (_playerFailed) {
                      setState(() {
                        _autoRetryCount = 0;
                        _isAutoRetrying = true;
                        _playerFailed = false;
                        _errorMessage = null;
                      });
                    }
                    _fetchVideoList();
                  },
                )
              : _buildPlayerUI(),
        ),
      ),
    );
  }
}

double? parseEpisodeNumber(ExtEpisode episode) {
  return ProgressService.parseEpisodeNumber(episode.url, episode.name);
}

class _ResolvedStream {
  final String url;
  final String? contentType;
  _ResolvedStream(this.url, this.contentType);
}

ExtEpisode? findNextEpisode(ExtEpisode current, List<ExtEpisode> allEpisodes) {
  final currentIndex = allEpisodes.indexWhere((e) => e.url == current.url);
  if (currentIndex != -1) {
    if (currentIndex + 1 < allEpisodes.length) {
      return allEpisodes[currentIndex + 1];
    }
    return null;
  }

  final currentNum = parseEpisodeNumber(current);
  if (currentNum != null) {
    ExtEpisode? bestMatch;
    double? bestMatchNum;
    for (final ep in allEpisodes) {
      final num = parseEpisodeNumber(ep);
      if (num != null && num > currentNum) {
        if (bestMatchNum == null || num < bestMatchNum) {
          bestMatch = ep;
          bestMatchNum = num;
        }
      }
    }
    return bestMatch;
  }

  return null;
}
