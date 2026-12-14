import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:zenbu/services/anilist/anilist.dart';
import 'package:zenbu/components/global/banner.dart';
import 'package:zenbu/components/global/keep_alive_section.dart';
import 'package:zenbu/components/media_discovery_page/horizontal_list.dart';
import 'package:zenbu/components/media_discovery_page/search_segment.dart';
import 'package:zenbu/components/media_discovery_page/simulcasts_button.dart';
import 'package:zenbu/pages/entire_list_view.dart';
import 'package:zenbu/pages/error_page.dart';
import 'package:zenbu/state_provider.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class MediaDiscoveryPage extends StatefulWidget {
  const MediaDiscoveryPage({super.key, required this.isAnime});
  final bool isAnime;

  @override
  State<MediaDiscoveryPage> createState() => _MediaDiscoveryPageState();
}

class _MediaDiscoveryPageState extends State<MediaDiscoveryPage> {
  late Future<Map<String, dynamic>> _data;
  final PageController _bannerPageController = PageController(
    viewportFraction: 1.0,
  );

  @override
  void dispose() {
    _bannerPageController.dispose();
    super.dispose();
  }

  void _loadData() {
    setState(() {
      _data = widget.isAnime
          ? getAnimeHomePage(1, 10)
          : getMangaHomePage(1, 10);
    });
  }

  @override
  void initState() {
    super.initState();
    final provider = Provider.of<StateProvider>(context, listen: false);
    final providerData = widget.isAnime
        ? provider.animeDiscoveryData
        : provider.mangaDiscoveryData;
    if (providerData.isEmpty) {
      _data = widget.isAnime
          ? getAnimeHomePage(1, 10)
          : getMangaHomePage(1, 10);
    }
  }

  Future<void> _handleRefresh() async {
    try {
      final fetchedData = await (widget.isAnime
          ? getAnimeHomePage(1, 10)
          : getMangaHomePage(1, 10));
      if (mounted) {
        final provider = Provider.of<StateProvider>(context, listen: false);
        if (widget.isAnime) {
          provider.updateDiscoveryData(fetchedData);
        } else {
          provider.updateMangaDiscoveryData(fetchedData);
        }
        setState(() {
          _data = Future.value(fetchedData);
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<StateProvider>(context);
    final providerData = widget.isAnime
        ? provider.animeDiscoveryData
        : provider.mangaDiscoveryData;

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: SafeArea(child: SearchSegment(isAnime: widget.isAnime)),
        toolbarHeight: 85,
      ),
      body: RefreshIndicator(
        onRefresh: _handleRefresh,
        child: providerData.isEmpty
            ? FutureBuilder(
                future: _data,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: CircularProgressIndicator.adaptive(),
                    );
                  }
                  if (snapshot.hasError) {
                    return SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      child: SizedBox(
                        height: MediaQuery.of(context).size.height - 200,
                        child: Center(
                          child: ErrorPage(
                            scaffold: false,
                            message: snapshot.error?.toString(),
                            onReload: _loadData,
                          ),
                        ),
                      ),
                    );
                  }
                  final fetchedData = snapshot.data!;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (widget.isAnime) {
                      Provider.of<StateProvider>(
                        context,
                        listen: false,
                      ).updateDiscoveryData(fetchedData);
                    } else {
                      Provider.of<StateProvider>(
                        context,
                        listen: false,
                      ).updateMangaDiscoveryData(fetchedData);
                    }
                  });
                  return _buildContent(fetchedData);
                },
              )
            : _buildContent(providerData),
      ),
    );
  }

  Widget _buildContent(Map dataMap) {
    final data = dataMap["data"] as Map?;
    final mediaList = widget.isAnime
        ? ((data?["popularSeason"]?["media"] as List?) ?? [])
        : ((data?["trending"]?["media"] as List?) ?? []);

    final List<({String heading, List? mediaArray, PageType pagetype})>
    sections = widget.isAnime
        ? [
            (
              heading: context.l10n.trendingNow,
              mediaArray: (data?["trending"]?["media"] as List?) ?? [],
              pagetype: PageType.trendingAnime,
            ),
            (
              heading: context.l10n.popularThisSeason,
              mediaArray: (data?["popularSeason"]?["media"] as List?) ?? [],
              pagetype: PageType.popularSeasonAnime,
            ),
            (
              heading: context.l10n.upcoming,
              mediaArray: (data?["upcoming"]?["media"] as List?) ?? [],
              pagetype: PageType.upcomingAnime,
            ),
            (
              heading: context.l10n.allTimePopular,
              mediaArray: (data?["allTimePopular"]?["media"] as List?) ?? [],
              pagetype: PageType.popularAllTimeAnime,
            ),
            (
              heading: context.l10n.highestRated,
              mediaArray: (data?["highestRated"]?["media"] as List?) ?? [],
              pagetype: PageType.highestRatedAnime,
            ),
          ]
        : [
            (
              heading: context.l10n.trendingNow,
              mediaArray: (data?["trending"]?["media"] as List?) ?? [],
              pagetype: PageType.trendingManga,
            ),
            (
              heading: context.l10n.allTimePopular,
              mediaArray: (data?["allTimePopular"]?["media"] as List?) ?? [],
              pagetype: PageType.popularAllTimeManga,
            ),
            (
              heading: context.l10n.highestRated,
              mediaArray: (data?["highestRated"]?["media"] as List?) ?? [],
              pagetype: PageType.highestRatedManga,
            ),
          ];

    return SafeArea(
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: 2 + sections.length,
        itemBuilder: (context, index) {
          if (index == 0) {
            return KeepAliveSection(
              key: const ValueKey('discovery_banner'),
              child: SizedBox(
                height: 240,
                child: PageView.builder(
                  itemCount: mediaList.length,
                  controller: _bannerPageController,
                  itemBuilder: (context, bannerIdx) {
                    final media = mediaList[bannerIdx];
                    final List? genresList = media["genres"] as List?;
                    final String tagString = genresList != null
                        ? genresList.map((tag) => tag.toString()).join(" • ")
                        : "";
                    final String displayTags = tagString.length > 20
                        ? "${tagString.substring(0, 20)}..."
                        : tagString;

                    return AiringBanner(
                      id: media["id"],
                      bannerImage: media["bannerImage"]?.toString() ?? '',
                      coverImage:
                          media["coverImage"]?["large"]?.toString() ?? '',
                      title: Provider.of<StateProvider>(
                        context,
                        listen: false,
                      ).resolveTitle(media["title"] as Map?),
                      totalEpisodes: widget.isAnime
                          ? (media["episodes"] != null
                                ? media["episodes"].toString()
                                : "??")
                          : null,
                      airedEpisodes: widget.isAnime
                          ? ((media["nextAiringEpisode"] != null)
                                ? (media["nextAiringEpisode"]["episode"] - 1)
                                      .toString()
                                : "0")
                          : null,
                      tagString: displayTags,
                      type: media["type"].toString().toLowerCase(),
                    );
                  },
                ),
              ),
            );
          }

          if (index == 1) {
            if (widget.isAnime) {
              return KeepAliveSection(
                key: const ValueKey('discovery_simulcasts'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SimulcastsButton(medias: mediaList),
                    const SizedBox(height: 10),
                  ],
                ),
              );
            }
            return const SizedBox(height: 10);
          }

          final section = sections[index - 2];
          return KeepAliveSection(
            key: ValueKey(section.pagetype),
            child: HorizontalList(
              heading: section.heading,
              mediaArray: section.mediaArray,
              pagetype: section.pagetype,
            ),
          );
        },
      ),
    );
  }
}
