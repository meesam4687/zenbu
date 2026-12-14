import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:zenbu/components/video_player_page/custom_subtitle_view.dart';
import 'package:zenbu/components/video_player_page/subtitle_customization_sheet.dart';
import 'package:zenbu/services/mangayomi/models/extensions_models.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

enum _SettingsSubMenu {
  main,
  quality,
  audio,
  subtitles,
  speed,
  customizeSubtitles,
}

class VideoPlayerSettingsModal extends StatefulWidget {
  final List<ExtVideo> videos;
  final ExtVideo? selectedVideo;
  final ValueChanged<ExtVideo> onQualitySelected;

  final List<AudioTrack> audioTracks;
  final AudioTrack? selectedAudioTrack;
  final ValueChanged<AudioTrack>? onAudioTrackSelected;

  final List<ExtSubtitle> subtitles;
  final ExtSubtitle? selectedSubtitle;
  final ValueChanged<ExtSubtitle?> onSubtitleSelected;

  final double currentSpeed;
  final ValueChanged<double> onSpeedSelected;

  final SubtitleConfig subtitleConfig;
  final ValueChanged<SubtitleConfig> onSubtitleConfigChanged;
  final String? previewImageUrl;

  const VideoPlayerSettingsModal({
    super.key,
    required this.videos,
    required this.selectedVideo,
    required this.onQualitySelected,
    this.audioTracks = const [],
    this.selectedAudioTrack,
    this.onAudioTrackSelected,
    required this.subtitles,
    required this.selectedSubtitle,
    required this.onSubtitleSelected,
    required this.currentSpeed,
    required this.onSpeedSelected,
    required this.subtitleConfig,
    required this.onSubtitleConfigChanged,
    this.previewImageUrl,
  });

  @override
  State<VideoPlayerSettingsModal> createState() =>
      _VideoPlayerSettingsModalState();
}

class _VideoPlayerSettingsModalState extends State<VideoPlayerSettingsModal> {
  _SettingsSubMenu _activeSubMenu = _SettingsSubMenu.main;

  static const List<double> _availableSpeeds = [
    0.25,
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
  ];

  bool _isGoingBack = false;

  Key _getCurrentKey() {
    switch (_activeSubMenu) {
      case _SettingsSubMenu.main:
        return const ValueKey('main_menu');
      case _SettingsSubMenu.customizeSubtitles:
        return const ValueKey('customize_subs_menu');
      case _SettingsSubMenu.quality:
      case _SettingsSubMenu.audio:
      case _SettingsSubMenu.subtitles:
      case _SettingsSubMenu.speed:
        return ValueKey('sub_menu_${_activeSubMenu.name}');
    }
  }

  void _navigateToSubMenu(_SettingsSubMenu subMenu) {
    setState(() {
      _isGoingBack = false;
      _activeSubMenu = subMenu;
    });
  }

  void _navigateBackToMain() {
    setState(() {
      _isGoingBack = true;
      _activeSubMenu = _SettingsSubMenu.main;
    });
  }

  void _navigateBackToSubtitles() {
    setState(() {
      _isGoingBack = true;
      _activeSubMenu = _SettingsSubMenu.subtitles;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primaryColor = theme.colorScheme.primary;

    final String qualityText =
        widget.selectedVideo?.quality ?? context.l10n.defaultOption;
    final String audioText = widget.selectedAudioTrack != null
        ? _formatAudioTrackLabel(widget.selectedAudioTrack!, context)
        : context.l10n.defaultOption;
    final String subtitleText =
        widget.selectedSubtitle?.label ?? context.l10n.off;
    final String speedText = '${widget.currentSpeed}x';

    const double maxHeight = 320.0;

    return ClipRect(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.only(top: 26, bottom: 12),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder:
                (Widget? currentChild, List<Widget> previousChildren) {
                  return Stack(
                    alignment: Alignment.topCenter,
                    children: <Widget>[...previousChildren, ?currentChild],
                  );
                },
            transitionBuilder: (Widget child, Animation<double> animation) {
              final isIncoming = child.key == _getCurrentKey();
              final inOffset = _isGoingBack
                  ? (isIncoming
                        ? const Offset(-1.0, 0.0)
                        : const Offset(1.0, 0.0))
                  : (isIncoming
                        ? const Offset(1.0, 0.0)
                        : const Offset(-1.0, 0.0));

              return SlideTransition(
                position: Tween<Offset>(
                  begin: inOffset,
                  end: Offset.zero,
                ).animate(animation),
                child: Align(alignment: Alignment.topCenter, child: child),
              );
            },
            child: _activeSubMenu == _SettingsSubMenu.main
                ? _buildMainMenu(
                    context,
                    theme,
                    qualityText,
                    audioText,
                    subtitleText,
                    speedText,
                  )
                : _activeSubMenu == _SettingsSubMenu.customizeSubtitles
                ? _buildCustomizeSubtitlesView()
                : _buildSubMenu(context, primaryColor),
          ),
        ),
      ),
    );
  }

  Widget _buildCustomizeSubtitlesView() {
    return Container(
      key: const ValueKey('customize_subs_menu'),
      child: SubtitleCustomizationSheet(
        initialConfig: widget.subtitleConfig,
        onConfigChanged: widget.onSubtitleConfigChanged,
        previewImageUrl: widget.previewImageUrl,
        onBackPressed: _navigateBackToSubtitles,
      ),
    );
  }

  Widget _buildMainMenu(
    BuildContext context,
    ThemeData theme,
    String qualityText,
    String audioText,
    String subtitleText,
    String speedText,
  ) {
    return SingleChildScrollView(
      key: const ValueKey('main_menu'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Text(
              context.l10n.playbackSettings,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.high_quality),
            title: Text(context.l10n.quality),
            subtitle: Text(
              qualityText,
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _navigateToSubMenu(_SettingsSubMenu.quality),
          ),
          if (widget.audioTracks.isNotEmpty &&
              widget.onAudioTrackSelected != null)
            ListTile(
              leading: const Icon(Icons.audiotrack),
              title: const Text('Audio'),
              subtitle: Text(
                audioText,
                style: TextStyle(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _navigateToSubMenu(_SettingsSubMenu.audio),
            ),
          ListTile(
            leading: const Icon(Icons.subtitles),
            title: Text(context.l10n.subtitles),
            subtitle: Text(
              subtitleText,
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _navigateToSubMenu(_SettingsSubMenu.subtitles),
          ),
          ListTile(
            leading: const Icon(Icons.speed),
            title: Text(context.l10n.playbackSpeed),
            subtitle: Text(
              speedText,
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _navigateToSubMenu(_SettingsSubMenu.speed),
          ),
        ],
      ),
    );
  }

  Widget _buildSubMenu(BuildContext context, Color primaryColor) {
    return Column(
      key: ValueKey('sub_menu_${_activeSubMenu.name}'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: _navigateBackToMain,
              ),
              Text(
                _getSubMenuTitle(),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: _buildSubMenuOptions(primaryColor),
            ),
          ),
        ),
      ],
    );
  }

  String _getSubMenuTitle() {
    switch (_activeSubMenu) {
      case _SettingsSubMenu.quality:
        return context.l10n.selectQuality;
      case _SettingsSubMenu.audio:
        return 'Select Audio';
      case _SettingsSubMenu.subtitles:
        return context.l10n.selectSubtitles;
      case _SettingsSubMenu.customizeSubtitles:
        return context.l10n.customizeSubtitles;
      case _SettingsSubMenu.speed:
        return context.l10n.playbackSpeed;
      case _SettingsSubMenu.main:
        return context.l10n.settings;
    }
  }

  List<Widget> _buildSubMenuOptions(Color primaryColor) {
    switch (_activeSubMenu) {
      case _SettingsSubMenu.quality:
        return widget.videos.map((video) {
          final isSel = video == widget.selectedVideo;
          return ListTile(
            title: Text(
              video.quality,
              style: TextStyle(
                fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                color: isSel ? primaryColor : null,
              ),
            ),
            trailing: isSel ? Icon(Icons.check, color: primaryColor) : null,
            onTap: () {
              Navigator.of(context).pop();
              if (!isSel) widget.onQualitySelected(video);
            },
          );
        }).toList();

      case _SettingsSubMenu.audio:
        return widget.audioTracks.map((track) {
          final isSel =
              widget.selectedAudioTrack?.id == track.id &&
              widget.selectedAudioTrack?.uri == track.uri;
          return ListTile(
            title: Text(
              _formatAudioTrackLabel(track, context),
              style: TextStyle(
                fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                color: isSel ? primaryColor : null,
              ),
            ),
            trailing: isSel ? Icon(Icons.check, color: primaryColor) : null,
            onTap: () {
              Navigator.of(context).pop();
              widget.onAudioTrackSelected?.call(track);
            },
          );
        }).toList();

      case _SettingsSubMenu.subtitles:
        return [
          ListTile(
            leading: const Icon(Icons.tune),
            title: Text(context.l10n.customizeSubtitles),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                _navigateToSubMenu(_SettingsSubMenu.customizeSubtitles),
          ),
          const Divider(height: 1),
          ListTile(
            title: Text(
              context.l10n.off,
              style: TextStyle(
                fontWeight: widget.selectedSubtitle == null
                    ? FontWeight.bold
                    : FontWeight.normal,
                color: widget.selectedSubtitle == null ? primaryColor : null,
              ),
            ),
            trailing: widget.selectedSubtitle == null
                ? Icon(Icons.check, color: primaryColor)
                : null,
            onTap: () {
              Navigator.of(context).pop();
              widget.onSubtitleSelected(null);
            },
          ),
          ...widget.subtitles.map((sub) {
            final isSel = widget.selectedSubtitle?.file == sub.file;
            return ListTile(
              title: Text(
                sub.label,
                style: TextStyle(
                  fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                  color: isSel ? primaryColor : null,
                ),
              ),
              trailing: isSel ? Icon(Icons.check, color: primaryColor) : null,
              onTap: () {
                Navigator.of(context).pop();
                if (!isSel) widget.onSubtitleSelected(sub);
              },
            );
          }),
        ];

      case _SettingsSubMenu.speed:
        return _availableSpeeds.map((speed) {
          final isSel = speed == widget.currentSpeed;
          return ListTile(
            title: Text(
              '${speed}x',
              style: TextStyle(
                fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                color: isSel ? primaryColor : null,
              ),
            ),
            trailing: isSel ? Icon(Icons.check, color: primaryColor) : null,
            onTap: () {
              Navigator.of(context).pop();
              if (!isSel) widget.onSpeedSelected(speed);
            },
          );
        }).toList();

      case _SettingsSubMenu.customizeSubtitles:
      case _SettingsSubMenu.main:
        return [];
    }
  }

  String _formatAudioTrackLabel(AudioTrack track, BuildContext context) {
    if (track.id == 'no') return context.l10n.off;
    if (track.id == 'auto') return context.l10n.defaultOption;
    final parts = <String>[];
    final title = track.title?.trim() ?? '';
    final lang = track.language?.trim() ?? '';
    final codec = track.codec?.trim() ?? '';
    if (title.isNotEmpty) {
      parts.add(title);
    } else if (lang.isNotEmpty && lang != 'auto') {
      parts.add(lang.toUpperCase());
    } else {
      parts.add('Track ${track.id}');
    }
    if (lang.isNotEmpty &&
        lang != 'auto' &&
        title.isNotEmpty &&
        !title.toLowerCase().contains(lang.toLowerCase())) {
      parts.add(lang.toUpperCase());
    }
    if (codec.isNotEmpty) {
      parts.add(codec);
    }
    return parts.join(' • ');
  }
}
