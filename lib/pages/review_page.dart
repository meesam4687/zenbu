import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:zenbu/utils/markdown_style.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' show parseFragment;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:zenbu/utils/player_controller_factory.dart';
import 'package:zenbu/components/global/spoiler.dart';
import 'package:zenbu/components/global/custom_image.dart';
import 'package:zenbu/pages/character_details_page.dart';
import 'package:zenbu/pages/media_details_page.dart';
import 'package:zenbu/pages/staff_details_page.dart';
import 'package:zenbu/pages/user_profile_page.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class ReviewSegment {
  final String type;
  final String content;
  ReviewSegment(this.type, this.content);
}

List<ReviewSegment> _parseReviewBody(String body) {
  final List<ReviewSegment> segments = [];
  final regex = RegExp(r'(img\d*%?|webm|video)\((.*?)\)', caseSensitive: false);

  int lastIndex = 0;
  for (final match in regex.allMatches(body)) {
    if (match.start > lastIndex) {
      final text = body.substring(lastIndex, match.start);
      if (text.trim().isNotEmpty) {
        segments.add(ReviewSegment('text', text));
      }
    }

    final tag = match.group(1)!.toLowerCase();
    final url = match.group(2)!;

    if (tag.startsWith('img')) {
      segments.add(ReviewSegment('image', url));
    } else {
      segments.add(ReviewSegment('video', url));
    }

    lastIndex = match.end;
  }

  if (lastIndex < body.length) {
    final text = body.substring(lastIndex);
    if (text.trim().isNotEmpty) {
      segments.add(ReviewSegment('text', text));
    }
  }

  return segments;
}

String _convertHtmlToMarkdown(String html) {
  var out = html;

  out = out.replaceAll('~~~', '');

  out = out.replaceAllMapped(
    RegExp(r'^(#+)([^\s#])', multiLine: true),
    (match) => '${match.group(1)} ${match.group(2)}',
  );

  out = out.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');

  out = out.replaceAll(RegExp(r'</?i>', caseSensitive: false), '*');
  out = out.replaceAll(RegExp(r'</?em>', caseSensitive: false), '*');

  out = out.replaceAll(RegExp(r'</?b>', caseSensitive: false), '**');
  out = out.replaceAll(RegExp(r'</?strong>', caseSensitive: false), '**');

  final fragment = parseFragment(out);

  for (final element in fragment.querySelectorAll('a')) {
    final url = element.attributes['href'] ?? '';
    final text = element.text;
    if (url.isNotEmpty) {
      element.replaceWith(dom.Text('[${text.isEmpty ? url : text}]($url)'));
    }
  }

  return fragment.text ?? out;
}

void _handleLinkTap(BuildContext context, String href) async {
  final cleanHref = href.trim();
  if (cleanHref.isEmpty) return;

  final uri = Uri.tryParse(cleanHref);
  if (uri == null) return;

  String host = uri.host;
  List<String> pathSegments = uri.pathSegments;

  if (host.isEmpty) {
    final fullUri = Uri.tryParse(
      cleanHref.startsWith('/')
          ? 'https://anilist.co$cleanHref'
          : 'https://anilist.co/$cleanHref',
    );
    if (fullUri != null) {
      host = fullUri.host;
      pathSegments = fullUri.pathSegments;
    }
  }

  if ((host == 'anilist.co' || host == 'www.anilist.co') &&
      pathSegments.isNotEmpty) {
    final type = pathSegments[0].toLowerCase();

    if (pathSegments.length >= 2) {
      if (type == 'user') {
        final username = pathSegments[1];
        if (username.isNotEmpty) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => UserProfilePage(username: username),
            ),
          );
          return;
        }
      } else {
        final id = int.tryParse(pathSegments[1]);
        if (id != null) {
          Widget? page;
          switch (type) {
            case 'anime':
              page = MediaDetailsPage(id: id, isAnime: true);
              break;
            case 'manga':
              page = MediaDetailsPage(id: id, isAnime: false);
              break;
            case 'character':
              page = CharacterDetailsPage(id: id);
              break;
            case 'staff':
              page = StaffDetailsPage(id: id);
              break;
          }

          if (page != null) {
            final targetPage = page;
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (context) => targetPage));
            return;
          }
        }
      }
    }
  }

  final launchUri = uri.hasScheme ? uri : Uri.tryParse('https://$cleanHref');
  if (launchUri != null) {
    try {
      if (await canLaunchUrl(launchUri)) {
        await launchUrl(launchUri, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(launchUri);
      }
    } catch (e) {
      debugPrint('Failed to launch URL $cleanHref: $e');
    }
  }
}

class LoopVideoPlayer extends StatefulWidget {
  const LoopVideoPlayer({super.key, required this.url});
  final String url;

  @override
  State<LoopVideoPlayer> createState() => _LoopVideoPlayerState();
}

class _LoopVideoPlayerState extends State<LoopVideoPlayer> {
  late final Player _player;
  VideoController? _videoController;
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _isInitialized = false;
  bool _hasError = false;
  double _aspectRatio = 16 / 9;

  @override
  void initState() {
    super.initState();
    _player = Player(configuration: const PlayerConfiguration(muted: true));
    _subs.add(
      _player.stream.width.listen((w) {
        final h = _player.state.height;
        if (mounted && w != null && w > 0) {
          setState(() {
            _isInitialized = true;
            if (h != null && h > 0) _aspectRatio = w / h;
          });
        }
      }),
    );
    _subs.add(
      _player.stream.duration.listen((d) {
        if (mounted && d > Duration.zero && !_isInitialized) {
          setState(() => _isInitialized = true);
        }
      }),
    );
    _subs.add(
      _player.stream.error.listen((_) {
        if (mounted && !_isInitialized) {
          setState(() => _hasError = true);
        }
      }),
    );
    () async {
      try {
        _videoController = await createMediaKitVideoController(_player);
        await _player.setPlaylistMode(PlaylistMode.single);
        await _player.setVolume(0.0);
        await _player.open(Media(widget.url), play: true);
      } catch (_) {
        if (mounted) {
          setState(() => _hasError = true);
        }
      }
    }();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) {
      return Container(
        height: 120,
        color: Colors.black12,
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.grey, size: 36),
            const SizedBox(height: 8),
            Text(
              context.l10n.failedToLoadVideoClip,
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ],
        ),
      );
    }

    if (!_isInitialized || _videoController == null) {
      return Container(
        height: 200,
        color: Colors.black12,
        alignment: Alignment.center,
        child: const CircularProgressIndicator.adaptive(),
      );
    }

    return AspectRatio(
      aspectRatio: _aspectRatio,
      child: Video(
        controller: _videoController!,
        controls: NoVideoControls,
        wakelock: false,
      ),
    );
  }
}

class ReviewPage extends StatelessWidget {
  const ReviewPage({
    super.key,
    required this.summary,
    required this.body,
    required this.score,
    this.username,
    this.avatarUrl,
  });

  final String summary;
  final String body;
  final int score;
  final String? username;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context) {
    final segments = _parseReviewBody(body);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.review)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 12.0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text(
                          context.l10n.writtenBy,
                          style: const TextStyle(
                            fontSize: 14,
                            color: Colors.grey,
                          ),
                        ),
                        if (username != null)
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (context) =>
                                      UserProfilePage(username: username),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4.0,
                                vertical: 2.0,
                              ),
                              child: Row(
                                children: [
                                  if (avatarUrl != null) ...[
                                    CustomImage(
                                      imageUrl: avatarUrl!,
                                      width: 24,
                                      height: 24,
                                      fit: BoxFit.cover,
                                      borderRadius: BorderRadius.circular(360),
                                      errorWidget: const Icon(
                                        Icons.account_circle,
                                        size: 24,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Text(
                                    username!,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          Text(
                            context.l10n.anonymous,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                      ],
                    ),
                    const Divider(height: 32),
                    ...segments.map((segment) {
                      if (segment.type == 'image') {
                        return Container(
                          margin: const EdgeInsets.symmetric(vertical: 12.0),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: CustomImage(
                            imageUrl: segment.content,
                            fit: BoxFit.contain,
                            errorWidget: Container(
                              height: 100,
                              color: Colors.black12,
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.broken_image,
                                color: Colors.grey,
                              ),
                            ),
                          ),
                        );
                      } else if (segment.type == 'video') {
                        return Container(
                          margin: const EdgeInsets.symmetric(vertical: 12.0),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: LoopVideoPlayer(url: segment.content),
                        );
                      } else {
                        return SelectionArea(
                          child: MarkdownBody(
                            data: preprocessSpoilers(
                              _convertHtmlToMarkdown(segment.content),
                            ),
                            selectable: false,
                            onTapLink: (text, href, title) {
                              if (href != null) {
                                _handleLinkTap(context, href);
                              }
                            },
                            styleSheet: buildAppMarkdownStyleSheet(
                              context,
                              p: const TextStyle(fontSize: 16, height: 1.5),
                            ),
                            inlineSyntaxes: [SpoilerSyntax()],
                            builders: {'spoiler': SpoilerBuilder()},
                          ),
                        );
                      }
                    }),
                  ],
                ),
              ),
            ),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Text(
                context.l10n.scoreWithMax(score),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
