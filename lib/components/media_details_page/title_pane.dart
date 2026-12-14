import 'dart:ui';
import 'package:zenbu/l10n/l10n_extension.dart';
import 'package:zenbu/components/media_details_page/list_editor_bottom_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:zenbu/services/anilist/anilist.dart';
import 'package:zenbu/components/global/custom_image.dart';
import 'package:provider/provider.dart';
import 'package:zenbu/state_provider.dart';

class TitlePane extends StatefulWidget {
  const TitlePane({
    super.key,
    required this.id,
    required this.title,
    required this.fullTitle,
    required this.progress,
    required this.cover,
    required this.banner,
    required this.mediaState,
    required this.mediaListEntry,
    required this.totalEpisodes,
    required this.isAnime,
    required this.isFavourite,
    this.isTablet = false,
  });

  final String title;
  final int id;
  final String progress;
  final String cover;
  final String? banner;
  final String mediaState;
  final Map? mediaListEntry;
  final String totalEpisodes;
  final String fullTitle;
  final bool isAnime;
  final bool isFavourite;
  final bool isTablet;

  @override
  State<TitlePane> createState() => _TitlePaneState();
}

class _TitlePaneState extends State<TitlePane> {
  late String mediaState;
  late String progress;
  late Map? mediaListEntry;
  late bool isFavourite;
  bool _isIncrementing = false;
  bool _isTogglingFavourite = false;

  @override
  void initState() {
    super.initState();
    mediaState = widget.mediaState;
    progress = widget.progress;
    mediaListEntry = widget.mediaListEntry;
    isFavourite = widget.isFavourite;
  }

  Future<void> _incrementProgress() async {
    if (_isIncrementing) return;
    setState(() {
      _isIncrementing = true;
    });

    try {
      final currentProg = mediaListEntry?["progress"] ?? 0;
      final newProgress = currentProg + 1;
      final total = int.tryParse(widget.totalEpisodes);

      String newStatus = mediaState;
      Map newEndDate = (mediaListEntry?["completedAt"]?["day"] == null)
          ? {"day": null, "month": null, "year": null}
          : mediaListEntry?["completedAt"] ??
                {"day": null, "month": null, "year": null};

      if (total != null && newProgress >= total) {
        newStatus = 'COMPLETED';
        final now = DateTime.now();
        newEndDate = {"day": now.day, "month": now.month, "year": now.year};
      }

      final response = await updateListItem(
        widget.id,
        newStatus,
        newProgress,
        (mediaListEntry?["startedAt"]?["day"] == null)
            ? {"day": null, "month": null, "year": null}
            : mediaListEntry?["startedAt"] ??
                  {"day": null, "month": null, "year": null},
        newEndDate,
        (mediaListEntry?["score"] is num)
            ? (mediaListEntry?["score"] as num).toDouble()
            : 0.0,
        mediaListEntry?["repeat"] ?? 0,
      );

      if (response["data"] != null &&
          response["data"]["SaveMediaListEntry"] != null) {
        final savedEntry = response["data"]["SaveMediaListEntry"];
        setState(() {
          mediaState = savedEntry["status"];
          progress = context.l10n.progressWithValues(
            savedEntry["progress"],
            widget.totalEpisodes,
          );
          mediaListEntry = savedEntry;
          _isIncrementing = false;
        });

        if (mounted) {
          final stateProvider = Provider.of<StateProvider>(
            context,
            listen: false,
          );
          getHomePageData()
              .then((newAlData) {
                stateProvider.updateData(newAlData);
              })
              .catchError((_) {});
        }
      }
    } catch (_) {
    } finally {
      if (mounted && _isIncrementing) {
        setState(() {
          _isIncrementing = false;
        });
      }
    }
  }

  Future<void> _toggleFavourite() async {
    if (_isTogglingFavourite) return;
    setState(() {
      _isTogglingFavourite = true;
    });

    try {
      final response = await toggleFavourite(
        animeId: widget.isAnime ? widget.id : null,
        mangaId: !widget.isAnime ? widget.id : null,
      );

      if (response["errors"] != null) {
        if (mounted) {
          final errMsg =
              response["errors"][0]?["message"] ??
              context.l10n.unknownGraphQLError;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.l10n.failedToToggleFavorite(errMsg)),
            ),
          );
        }
      }

      if (response["errors"] == null) {
        setState(() {
          isFavourite = !isFavourite;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.errorPrefix(e.toString()))),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isTogglingFavourite = false;
        });
      }
    }
  }

  void updateMediaDetails(
    String newStatus,
    int newProgress,
    Map newMediaListData,
  ) {
    setState(() {
      mediaState = newStatus;
      progress = context.l10n.progressWithValues(
        newProgress,
        widget.totalEpisodes,
      );
      mediaListEntry = newMediaListData;
    });
  }

  @override
  Widget build(BuildContext context) {
    final surfaceColor = Theme.of(context).colorScheme.surface;
    List<Widget> elementList = [];
    if (mediaState == 'CURRENT') {
      elementList = [
        const Icon(Icons.edit),
        Flexible(
          child: Text(
            " ${widget.isAnime ? context.l10n.watching : context.l10n.reading}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ];
    } else if (mediaState == 'COMPLETED') {
      elementList = [
        const Icon(Icons.check),
        Flexible(
          child: Text(
            " ${context.l10n.completed}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ];
    } else if (mediaState == 'PLANNING') {
      elementList = [
        const Icon(Icons.schedule),
        Flexible(
          child: Text(
            " ${context.l10n.planning}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ];
    } else if (mediaState == 'DROPPED') {
      elementList = [
        const Icon(Icons.cancel),
        Flexible(
          child: Text(
            " ${context.l10n.dropped}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ];
    } else if (mediaState == 'PAUSED') {
      elementList = [
        const Icon(Icons.pause),
        Flexible(
          child: Text(
            " ${context.l10n.paused}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ];
    } else if (mediaState == 'REPEATING') {
      elementList = [
        const Icon(Icons.loop),
        Flexible(
          child: Text(
            " ${widget.isAnime ? context.l10n.rewatching : context.l10n.rereading}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ];
    } else {
      elementList = [
        const Icon(Icons.add),
        Flexible(
          child: Text(
            " ${context.l10n.addToList}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ];
    }

    if (widget.isTablet) {
      return RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: (widget.banner == null)
                  ? Container(color: surfaceColor)
                  : RepaintBoundary(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
                        child: CustomImage(
                          imageUrl: widget.banner as String,
                          fit: BoxFit.cover,
                          memCacheWidth: 400,
                        ),
                      ),
                    ),
            ),
            Container(color: surfaceColor.withAlpha(160)),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Colors.transparent, surfaceColor],
                ),
              ),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const SizedBox(height: 20),
                  Center(
                    child: SizedBox(
                      height: 220,
                      width: 155.68,
                      child: Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        clipBehavior: Clip.antiAlias,
                        elevation: 6,
                        child: CustomImage(
                          imageUrl: widget.cover,
                          fit: BoxFit.cover,
                          memCacheWidth: 420,
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  GestureDetector(
                    onLongPress: () {
                      Clipboard.setData(ClipboardData(text: widget.fullTitle));
                      HapticFeedback.mediumImpact();
                    },
                    child: Text(
                      widget.title,
                      style: const TextStyle(fontSize: 22),
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(progress, style: const TextStyle(fontSize: 14)),
                      if (mediaState == 'CURRENT' ||
                          mediaState == 'REPEATING') ...[
                        const SizedBox(width: 8),
                        ClipOval(
                          child: Material(
                            color: _isIncrementing
                                ? Colors.grey.shade600
                                : Theme.of(
                                    context,
                                  ).colorScheme.primaryContainer,
                            child: InkWell(
                              onTap: _isIncrementing
                                  ? null
                                  : _incrementProgress,
                              child: SizedBox(
                                width: 32,
                                height: 32,
                                child: Center(
                                  child: _isIncrementing
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            valueColor:
                                                AlwaysStoppedAnimation<Color>(
                                                  Colors.white,
                                                ),
                                          ),
                                        )
                                      : Text(
                                          "+1",
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onPrimaryContainer,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      ClipOval(
                        child: Material(
                          color: _isTogglingFavourite
                              ? Colors.grey.shade600
                              : (isFavourite
                                    ? Colors.red.shade600
                                    : Theme.of(
                                        context,
                                      ).colorScheme.primaryContainer),
                          child: InkWell(
                            onTap: _isTogglingFavourite
                                ? null
                                : _toggleFavourite,
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: _isTogglingFavourite
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          valueColor:
                                              AlwaysStoppedAnimation<Color>(
                                                Colors.white,
                                              ),
                                        ),
                                      )
                                    : Icon(
                                        isFavourite
                                            ? Icons.favorite
                                            : Icons.favorite_border,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onPrimaryContainer,
                                        size: 20,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () {
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.surface,
                              useSafeArea: true,
                              builder: (context) {
                                return Padding(
                                  padding: EdgeInsets.only(
                                    bottom: MediaQuery.of(
                                      context,
                                    ).viewInsets.bottom,
                                  ),
                                  child: ListEditorBottomSheet(
                                    isAnime: widget.isAnime,
                                    status: mediaListEntry?["status"] ?? "NONE",
                                    progress: mediaListEntry?["progress"] ?? 0,
                                    startDate:
                                        (mediaListEntry?["startedAt"]?["day"] ==
                                            null)
                                        ? {"day": -1}
                                        : mediaListEntry?["startedAt"] ??
                                              {"day": -1},
                                    endDate:
                                        (mediaListEntry?["completedAt"]?["day"] ==
                                            null)
                                        ? {"day": -1}
                                        : mediaListEntry?["completedAt"] ??
                                              {"day": -1},
                                    score: (mediaListEntry?["score"] is int)
                                        ? (mediaListEntry?["score"] as int)
                                              .toDouble()
                                        : mediaListEntry?["score"] ?? 0.0,
                                    repeatCount: mediaListEntry?["repeat"] ?? 0,
                                    mediaId: widget.id,
                                    entryId: mediaListEntry?["id"],
                                    onUpdate: updateMediaDetails,
                                  ),
                                );
                              },
                            );
                          },
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            spacing: 5,
                            children: elementList,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: SafeArea(
                child: BackButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final topPadding = MediaQuery.of(context).padding.top;
    final double headerHeight = topPadding + kToolbarHeight + 6 + 210;

    return RepaintBoundary(
      child: SizedBox(
        height: headerHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: (widget.banner == null)
                  ? Container()
                  : RepaintBoundary(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                        child: CustomImage(
                          imageUrl: widget.banner as String,
                          fit: BoxFit.cover,
                          memCacheWidth: 400,
                        ),
                      ),
                    ),
            ),
            Container(color: surfaceColor.withAlpha(120)),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, surfaceColor],
                ),
              ),
            ),
            Container(
              margin: EdgeInsets.only(top: topPadding + kToolbarHeight + 6),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          margin: const EdgeInsets.only(left: 10),
                          decoration: const BoxDecoration(
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                          ),
                          height: 180,
                          width: 127.38,
                          child: Card(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: CustomImage(
                              imageUrl: widget.cover,
                              fit: BoxFit.cover,
                              height: 180,
                              width: 127.38,
                              memCacheWidth: 420,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Container(
                            margin: const EdgeInsets.only(left: 10, right: 10),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                GestureDetector(
                                  onLongPress: () {
                                    Clipboard.setData(
                                      ClipboardData(text: widget.fullTitle),
                                    );
                                    HapticFeedback.mediumImpact();
                                  },
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 550,
                                    ),
                                    child: Text(
                                      widget.title,
                                      style: const TextStyle(fontSize: 27),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        progress,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (mediaState == 'CURRENT' ||
                                        mediaState == 'REPEATING') ...[
                                      const SizedBox(width: 8),
                                      ClipOval(
                                        child: Material(
                                          color: _isIncrementing
                                              ? Colors.grey.shade600
                                              : Theme.of(
                                                  context,
                                                ).colorScheme.primaryContainer,
                                          child: InkWell(
                                            onTap: _isIncrementing
                                                ? null
                                                : _incrementProgress,
                                            child: SizedBox(
                                              width: 32,
                                              height: 32,
                                              child: Center(
                                                child: _isIncrementing
                                                    ? const SizedBox(
                                                        width: 16,
                                                        height: 16,
                                                        child: CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          valueColor:
                                                              AlwaysStoppedAnimation<
                                                                Color
                                                              >(Colors.white),
                                                        ),
                                                      )
                                                    : Text(
                                                        "+1",
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          fontSize: 14,
                                                          color: Theme.of(context)
                                                              .colorScheme
                                                              .onPrimaryContainer,
                                                        ),
                                                      ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      margin: const EdgeInsets.only(
                        left: 12,
                        right: 12,
                        top: 10,
                      ),
                      child: Row(
                        children: [
                          ClipOval(
                            child: Material(
                              color: _isTogglingFavourite
                                  ? Colors.grey.shade600
                                  : (isFavourite
                                        ? Colors.red.shade600
                                        : Theme.of(
                                            context,
                                          ).colorScheme.primaryContainer),
                              child: InkWell(
                                onTap: _isTogglingFavourite
                                    ? null
                                    : _toggleFavourite,
                                child: SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: Center(
                                    child: _isTogglingFavourite
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              valueColor:
                                                  AlwaysStoppedAnimation<Color>(
                                                    Colors.white,
                                                  ),
                                            ),
                                          )
                                        : Icon(
                                            isFavourite
                                                ? Icons.favorite
                                                : Icons.favorite_border,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onPrimaryContainer,
                                            size: 20,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                showModalBottomSheet(
                                  context: context,
                                  isScrollControlled: true,
                                  useSafeArea: true,
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.surface,
                                  builder: (context) {
                                    return Padding(
                                      padding: EdgeInsets.only(
                                        bottom: MediaQuery.of(
                                          context,
                                        ).viewInsets.bottom,
                                      ),
                                      child: ListEditorBottomSheet(
                                        isAnime: widget.isAnime,
                                        status:
                                            mediaListEntry?["status"] ?? "NONE",
                                        progress:
                                            mediaListEntry?["progress"] ?? 0,
                                        startDate:
                                            (mediaListEntry?["startedAt"]?["day"] ==
                                                null)
                                            ? {"day": -1}
                                            : mediaListEntry?["startedAt"] ??
                                                  {"day": -1},
                                        endDate:
                                            (mediaListEntry?["completedAt"]?["day"] ==
                                                null)
                                            ? {"day": -1}
                                            : mediaListEntry?["completedAt"] ??
                                                  {"day": -1},
                                        score: (mediaListEntry?["score"] is int)
                                            ? (mediaListEntry?["score"] as int)
                                                  .toDouble()
                                            : mediaListEntry?["score"] ?? 0.0,
                                        repeatCount:
                                            mediaListEntry?["repeat"] ?? 0,
                                        mediaId: widget.id,
                                        entryId: mediaListEntry?["id"],
                                        onUpdate: updateMediaDetails,
                                      ),
                                    );
                                  },
                                );
                              },
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                spacing: 5,
                                children: elementList,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
