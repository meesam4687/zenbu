import 'dart:io';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

const MethodChannel _mkChannel = MethodChannel(
  'com.alexmercerind/media_kit_video',
);
bool? _cachedIsAndroidEmulator;

Future<bool> _isAndroidEmulator() async {
  if (!Platform.isAndroid) return false;
  if (_cachedIsAndroidEmulator != null) return _cachedIsAndroidEmulator!;
  try {
    final result = await _mkChannel.invokeMethod<bool>('Utils.IsEmulator');
    _cachedIsAndroidEmulator = result ?? false;
  } catch (_) {
    _cachedIsAndroidEmulator = false;
  }
  return _cachedIsAndroidEmulator!;
}

Future<VideoController> createMediaKitVideoController(Player player) async {
  final isEmulator = await _isAndroidEmulator();
  return VideoController(
    player,
    configuration: isEmulator
        ? const VideoControllerConfiguration(
            vo: 'mediacodec_embed',
            hwdec: 'mediacodec',
          )
        : const VideoControllerConfiguration(),
  );
}
