import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:zenbu/services/mangayomi/models/extensions_models.dart';
import 'package:zenbu/services/repo_service.dart';
import 'package:zenbu/components/global/custom_image.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class ExtensionsPage extends StatefulWidget {
  const ExtensionsPage({super.key});

  @override
  State<ExtensionsPage> createState() => _ExtensionsPageState();
}

class _ExtensionsPageState extends State<ExtensionsPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedType = 'anime';
  List<ExtRepo> _repos = [];
  List<ExtSource> _allExtensions = [];
  List<ExtSource> _installedExtensions = [];
  Set<int> _installedIds = {};
  final Set<int> _installingIds = {};
  Map<int, ExtSource> _allById = {};
  List<_ExtListItem> _items = [];
  Map<int, int?> _defaultSourceIds = {};
  bool _isLoadingRepos = false;
  bool _isLoadingExtensions = true;
  bool _isRefreshingExtensions = false;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadRepos();
    _loadExtensions();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadRepos() async {
    setState(() => _isLoadingRepos = true);
    try {
      final repos = await RepoService.getRepos();
      setState(() {
        _repos = repos;
      });
    } catch (e) {
      if (mounted) {
        Fluttertoast.showToast(
          msg: context.l10n.errorLoadingRepos(e.toString()),
        );
      }
    } finally {
      setState(() => _isLoadingRepos = false);
    }
  }

  void _rebuildExtensionList() {
    final query = _searchQuery.toLowerCase();
    bool filterMatch(ExtSource ext) {
      if (_selectedType == 'anime' && !ext.isAnime) return false;
      if (_selectedType == 'manga' && !ext.isManga) return false;
      if (_selectedType == 'novel' && !ext.isNovel) return false;
      if (query.isEmpty) return true;
      return ext.name.toLowerCase().contains(query) ||
          ext.lang.toLowerCase().contains(query) ||
          ext.appLabel.toLowerCase().contains(query) ||
          (ext.isNovel ? 'novel' : (ext.isManga ? 'manga' : 'anime')).contains(
            query,
          );
    }

    final installed = _installedExtensions.where(filterMatch).toList();
    final grouped = <String, List<ExtSource>>{};
    for (final ext in _allExtensions) {
      if (_installedIds.contains(ext.id)) continue;
      if (!filterMatch(ext)) continue;
      final lang = ext.lang.toUpperCase();
      grouped.putIfAbsent(lang, () => []).add(ext);
    }

    final List<_ExtListItem> items = [];
    if (installed.isNotEmpty) {
      items.add(_ExtListItem.header('installed'));
      for (final ext in installed) {
        items.add(_ExtListItem.extension(ext));
      }
    }

    final sortedLangs = grouped.keys.toList()..sort();
    for (final lang in sortedLangs) {
      items.add(_ExtListItem.header(lang));
      for (final ext in grouped[lang]!) {
        items.add(_ExtListItem.extension(ext));
      }
    }

    _items = items;
  }

  Future<void> _reloadInstalledOnly() async {
    final results = await Future.wait([
      RepoService.getInstalledExtensions(),
      RepoService.getDefaultSourceId(1),
      RepoService.getDefaultSourceId(0),
      RepoService.getDefaultSourceId(2),
    ]);
    if (!mounted) return;
    final installed = results[0] as List<ExtSource>;
    setState(() {
      _installedExtensions = installed;
      _installedIds = installed.map((e) => e.id).toSet();
      _defaultSourceIds = {
        1: results[1] as int?,
        0: results[2] as int?,
        2: results[3] as int?,
      };
      _rebuildExtensionList();
    });
  }

  Future<void> _loadExtensions({bool forceRefresh = false}) async {
    if (_allExtensions.isEmpty &&
        _installedExtensions.isEmpty &&
        !_isLoadingExtensions) {
      setState(() => _isLoadingExtensions = true);
    }

    if (!forceRefresh && _allExtensions.isEmpty) {
      final cachedFuture = RepoService.getCachedAllExtensions();
      final installedFuture = RepoService.getInstalledExtensions();
      final d1Future = RepoService.getDefaultSourceId(1);
      final d0Future = RepoService.getDefaultSourceId(0);
      final d2Future = RepoService.getDefaultSourceId(2);
      final results = await Future.wait([
        cachedFuture,
        installedFuture,
        d1Future,
        d0Future,
        d2Future,
      ]);
      if (!mounted) return;
      final cached = results[0] as List<ExtSource>;
      final installed = results[1] as List<ExtSource>;
      if (cached.isNotEmpty || installed.isNotEmpty) {
        setState(() {
          _allExtensions = cached;
          _allById = {for (final e in cached) e.id: e};
          _installedExtensions = installed;
          _installedIds = installed.map((e) => e.id).toSet();
          _defaultSourceIds = {
            1: results[2] as int?,
            0: results[3] as int?,
            2: results[4] as int?,
          };
          _isLoadingExtensions = false;
          _isRefreshingExtensions = true;
          _rebuildExtensionList();
        });
      }
    }

    if (mounted) {
      setState(() {
        if (_allExtensions.isEmpty && _installedExtensions.isEmpty) {
          _isLoadingExtensions = true;
        } else {
          _isRefreshingExtensions = true;
        }
      });
    }

    try {
      final results = await Future.wait([
        RepoService.fetchAllExtensions(forceRefresh: forceRefresh),
        RepoService.getInstalledExtensions(),
        RepoService.getDefaultSourceId(1),
        RepoService.getDefaultSourceId(0),
        RepoService.getDefaultSourceId(2),
      ]);
      if (!mounted) return;
      final all = results[0] as List<ExtSource>;
      final installed = results[1] as List<ExtSource>;
      setState(() {
        _installedExtensions = installed;
        _installedIds = installed.map((e) => e.id).toSet();
        _allExtensions = all;
        _allById = {for (final e in all) e.id: e};
        _defaultSourceIds = {
          1: results[2] as int?,
          0: results[3] as int?,
          2: results[4] as int?,
        };
        _rebuildExtensionList();
      });
    } catch (e) {
      if (mounted) {
        Fluttertoast.showToast(
          msg: context.l10n.errorLoadingExtensions(e.toString()),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingExtensions = false;
          _isRefreshingExtensions = false;
        });
      }
    }
  }

  Future<void> _addRepository(String url) async {
    try {
      await RepoService.addRepo(url);
      if (mounted) {
        Fluttertoast.showToast(msg: context.l10n.repositoryAddedSuccessfully);
      }
      _loadRepos();
      _loadExtensions(forceRefresh: false);
    } catch (e) {
      if (mounted) {
        Fluttertoast.showToast(
          msg: context.l10n.failedToAddRepository(e.toString()),
          toastLength: Toast.LENGTH_LONG,
        );
      }
    }
  }

  Future<void> _deleteRepository(String url) async {
    try {
      await RepoService.deleteRepo(url);
      if (mounted) {
        Fluttertoast.showToast(msg: context.l10n.repositoryRemoved);
      }
      _loadRepos();
      _loadExtensions(forceRefresh: false);
    } catch (e) {
      if (mounted) {
        Fluttertoast.showToast(
          msg: context.l10n.errorRemovingRepository(e.toString()),
        );
      }
    }
  }

  Future<void> _installExtension(ExtSource ext) async {
    if (_installingIds.contains(ext.id)) return;
    setState(() => _installingIds.add(ext.id));
    try {
      Fluttertoast.showToast(msg: context.l10n.installingExtension(ext.name));
      await RepoService.installExtension(ext);
      if (!mounted) return;
      Fluttertoast.showToast(
        msg: context.l10n.extensionInstalledSuccessfully(ext.name),
      );
      await _reloadInstalledOnly();
    } catch (e) {
      if (!mounted) return;
      final msg = context.l10n.failedToInstallExtension(ext.name, e.toString());
      Fluttertoast.showToast(msg: msg, toastLength: Toast.LENGTH_LONG);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 5)),
      );
    } finally {
      if (mounted) {
        setState(() => _installingIds.remove(ext.id));
      }
    }
  }

  Future<void> _uninstallExtension(ExtSource ext) async {
    try {
      await RepoService.uninstallExtension(ext);
      if (!mounted) return;
      Fluttertoast.showToast(msg: context.l10n.extensionUninstalled(ext.name));
      _reloadInstalledOnly();
    } catch (e) {
      if (!mounted) return;
      Fluttertoast.showToast(
        msg: context.l10n.failedToUninstallExtension(ext.name, e.toString()),
      );
    }
  }

  Future<void> _showExtensionSettings(ExtSource ext) async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _ExtensionSettingsSheet(ext: ext),
    );
  }

  void _showAddRepoDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) {
        bool isAdding = false;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(context.l10n.addExtensionRepo),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.l10n.addExtensionRepoDescription,
                    style: const TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                  const SizedBox(height: 15),
                  TextField(
                    controller: controller,
                    decoration: InputDecoration(
                      labelText: context.l10n.repositoryUrl,
                      hintText:
                          'https://example.com/index.min.json or index.pb',
                      border: const OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.url,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isAdding
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: Text(context.l10n.cancel),
                ),
                FilledButton(
                  onPressed: isAdding
                      ? null
                      : () async {
                          final url = controller.text.trim();
                          if (url.isEmpty) {
                            Fluttertoast.showToast(
                              msg: context.l10n.urlCannotBeEmpty,
                            );
                            return;
                          }
                          setDialogState(() => isAdding = true);
                          await _addRepository(url);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                  child: isAdding
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Colors.white,
                            ),
                          ),
                        )
                      : Text(context.l10n.add),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.extensionsManager),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: context.l10n.extensions),
            Tab(text: context.l10n.repositories),
          ],
        ),
      ),
      body: SafeArea(
        child: TabBarView(
          controller: _tabController,
          children: [_buildExtensionsTab(), _buildReposTab()],
        ),
      ),
    );
  }

  Widget _buildExtensionsTab() {
    if (_isLoadingExtensions) {
      return Center(
        child: CircularProgressIndicator.adaptive(
          valueColor: AlwaysStoppedAnimation<Color>(
            Theme.of(context).colorScheme.primary,
          ),
        ),
      );
    }

    if (_allExtensions.isEmpty && _installedExtensions.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.extension_off_outlined,
              size: 64,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.noExtensionsAvailable,
              style: const TextStyle(
                fontSize: 18,
                color: Colors.grey,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.repoPromptNextTab,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () {
                launchUrl(
                  Uri.parse('https://zenbu.meesam.app/guide/'),
                  mode: LaunchMode.externalApplication,
                );
              },
              child: Text(context.l10n.needHelp),
            ),
          ],
        ),
      );
    }

    final items = _items;

    return Column(
      children: [
        if (_isRefreshingExtensions)
          const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: SearchBar(
            controller: _searchController,
            hintText: context.l10n.searchExtensions,
            elevation: const WidgetStatePropertyAll(1.0),
            backgroundColor: WidgetStatePropertyAll(
              Theme.of(context).colorScheme.onInverseSurface,
            ),
            leading: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8.0),
              child: Icon(Icons.search),
            ),
            trailing: [
              if (_searchQuery.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _searchDebounce?.cancel();
                    setState(() {
                      _searchController.clear();
                      _searchQuery = '';
                      _rebuildExtensionList();
                    });
                  },
                ),
            ],
            onChanged: (value) {
              _searchDebounce?.cancel();
              _searchDebounce = Timer(const Duration(milliseconds: 100), () {
                if (!mounted) return;
                setState(() {
                  _searchQuery = value.trim();
                  _rebuildExtensionList();
                });
              });
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _TypeChip(
                  label: context.l10n.anime,
                  icon: Icons.tv_rounded,
                  selected: _selectedType == 'anime',
                  onTap: () => setState(() {
                    _selectedType = 'anime';
                    _rebuildExtensionList();
                  }),
                ),
                const SizedBox(width: 16),
                _TypeChip(
                  label: context.l10n.manga,
                  icon: Icons.menu_book_rounded,
                  selected: _selectedType == 'manga',
                  onTap: () => setState(() {
                    _selectedType = 'manga';
                    _rebuildExtensionList();
                  }),
                ),
                const SizedBox(width: 16),
                _TypeChip(
                  label: context.l10n.novel,
                  icon: Icons.auto_stories_rounded,
                  selected: _selectedType == 'novel',
                  onTap: () => setState(() {
                    _selectedType = 'novel';
                    _rebuildExtensionList();
                  }),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? (_isRefreshingExtensions
                    ? Center(
                        child: CircularProgressIndicator.adaptive(
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      )
                    : Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _searchQuery.isNotEmpty
                                  ? Icons.search_off_outlined
                                  : Icons.extension_off_outlined,
                              size: 64,
                              color: Colors.grey.shade400,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _searchQuery.isNotEmpty
                                  ? context.l10n.noExtensionsFound
                                  : context.l10n.noTypeExtensionsAvailable(
                                      _selectedType.toUpperCase(),
                                    ),
                              style: const TextStyle(
                                fontSize: 16,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      ))
              : RefreshIndicator(
                  onRefresh: () => _loadExtensions(forceRefresh: true),
                  child: ListView.builder(
                    itemCount: items.length,
                    addAutomaticKeepAlives: false,
                    padding: const EdgeInsets.only(bottom: 16),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      if (item.isHeader) {
                        return _buildLanguageHeader(item.lang!);
                      }
                      final ext = item.ext!;
                      final isInst = _installedIds.contains(ext.id);
                      final repoExt = _allById[ext.id];
                      final needsUpdate =
                          isInst &&
                          repoExt != null &&
                          repoExt.version != ext.version;
                      final displayExt = needsUpdate ? repoExt : ext;
                      return _buildExtensionCard(
                        displayExt,
                        isInst,
                        needsUpdate,
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildLanguageHeader(String lang) {
    final langDisplay = _langDisplayName(lang);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 16, 6),
      child: Row(
        children: [
          Text(
            langDisplay,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Divider(
              color: Theme.of(context).colorScheme.primary.withAlpha(60),
              thickness: 1,
            ),
          ),
        ],
      ),
    );
  }

  String _langDisplayName(String lang) {
    switch (lang) {
      case 'installed':
        return context.l10n.installed;
      case 'all':
        return context.l10n.all;
      case 'multi':
        return context.l10n.langMulti;
      case 'en':
        return context.l10n.langEnglish;
      case 'ja':
        return context.l10n.langJapanese;
      case 'zh':
        return context.l10n.langChinese;
      case 'ko':
        return context.l10n.langKorean;
      case 'fr':
        return context.l10n.langFrench;
      case 'de':
        return context.l10n.langGerman;
      case 'es':
        return context.l10n.langSpanish;
      case 'pt':
        return context.l10n.langPortuguese;
      case 'pt-br':
        return context.l10n.langPortugueseBrazil;
      case 'it':
        return context.l10n.langItalian;
      case 'ru':
        return context.l10n.langRussian;
      case 'ar':
        return context.l10n.langArabic;
      case 'tr':
        return context.l10n.langTurkish;
      case 'pl':
        return context.l10n.langPolish;
      case 'uk':
        return context.l10n.langUkrainian;
      case 'id':
        return context.l10n.langIndonesian;
      case 'th':
        return context.l10n.langThai;
      case 'vi':
        return context.l10n.langVietnamese;
      case 'unknown':
        return context.l10n.unknown;
      default:
        return lang.toUpperCase();
    }
  }

  Widget _buildExtensionCard(ExtSource ext, bool isInst, bool needsUpdate) {
    final bool isInstalling = _installingIds.contains(ext.id);
    final actionButtons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isInst) ...[
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: context.l10n.settings,
            onPressed: () => _showExtensionSettings(ext),
          ),
          const SizedBox(width: 4),
        ],
        if (isInstalling)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator.adaptive(strokeWidth: 2),
            ),
          )
        else if (!isInst)
          ElevatedButton.icon(
            onPressed: () => _installExtension(ext),
            icon: const Icon(Icons.download, size: 16),
            label: Text(context.l10n.install),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.transparent,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            ),
          )
        else if (needsUpdate)
          FilledButton.icon(
            onPressed: () => _installExtension(ext),
            icon: const Icon(Icons.update, size: 16),
            label: Text(context.l10n.update),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.orange,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            ),
          )
        else
          OutlinedButton.icon(
            onPressed: () => _uninstallExtension(ext),
            icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
            label: Text(
              context.l10n.uninstall,
              style: const TextStyle(color: Colors.red),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: Colors.red.shade200),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            ),
          ),
      ],
    );

    final leadingIcon = Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(8),
      ),
      child: ext.iconUrl.isNotEmpty
          ? ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CustomImage(
                imageUrl: ext.iconUrl,
                fit: BoxFit.cover,
                borderRadius: BorderRadius.circular(8),
                errorWidget: const Icon(
                  Icons.extension,
                  color: Colors.blueGrey,
                  size: 28,
                ),
              ),
            )
          : const Icon(Icons.extension, color: Colors.blueGrey, size: 28),
    );

    final subtitleWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                ext.lang.toUpperCase(),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            _buildEcosystemChip(context, ext.appLabel),
            if (ext.isNsfw)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.red.shade100,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '18+',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Colors.red.shade900,
                  ),
                ),
              ),
            Text(
              'v${ext.version}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            if (isInst && !needsUpdate)
              Text(
                context.l10n.installed,
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.green,
                  fontWeight: FontWeight.bold,
                ),
              ),
          ],
        ),
      ],
    );

    final type = RepoService.getSourceType(ext);
    final isDefault = _defaultSourceIds[type] == ext.id;

    final defaultButton = TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        disabledForegroundColor: Theme.of(context).disabledColor,
      ),
      onPressed: isDefault
          ? null
          : () async {
              await RepoService.setDefaultSourceId(type, ext.id);
              if (mounted) {
                setState(() {
                  _defaultSourceIds[type] = ext.id;
                });
                Fluttertoast.showToast(
                  msg: context.l10n.setAsDefaultSuccess(ext.name),
                );
              }
            },
      child: Text(
        isDefault ? context.l10n.defaultOption : context.l10n.setAsDefault,
        style: TextStyle(
          fontSize: 13,
          fontWeight: isDefault ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
    );

    return Card(
      color: Theme.of(context).colorScheme.onInverseSurface,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final double textScale = MediaQuery.textScalerOf(context).scale(1.0);
          final bool wrapToNextLine =
              constraints.maxWidth < 380 ||
              (textScale > 1.15 && constraints.maxWidth < 440);

          if (wrapToNextLine) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      leadingIcon,
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ext.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            subtitleWidget,
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: isInst
                        ? MainAxisAlignment.spaceBetween
                        : MainAxisAlignment.end,
                    children: [if (isInst) defaultButton, actionButtons],
                  ),
                ],
              ),
            );
          }

          if (isInst) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  leading: leadingIcon,
                  title: Text(
                    ext.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  subtitle: subtitleWidget,
                  trailing: actionButtons,
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 8),
                  child: defaultButton,
                ),
              ],
            );
          }

          return ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 8,
            ),
            leading: leadingIcon,
            title: Text(
              ext.name,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            subtitle: subtitleWidget,
            trailing: actionButtons,
          );
        },
      ),
    );
  }

  Widget _buildEcosystemChip(BuildContext context, String label) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }

  Widget _buildReposTab() {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddRepoDialog,
        icon: const Icon(Icons.add),
        label: Text(context.l10n.addRepository),
      ),
      body: _isLoadingRepos
          ? Center(
              child: CircularProgressIndicator.adaptive(
                valueColor: AlwaysStoppedAnimation<Color>(
                  Theme.of(context).colorScheme.primary,
                ),
              ),
            )
          : _repos.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.cloud_off_outlined,
                    size: 64,
                    color: Colors.grey.shade400,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.l10n.noRepositoriesAdded,
                    style: const TextStyle(
                      fontSize: 18,
                      color: Colors.grey,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.repoPromptAdd,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: () {
                      launchUrl(
                        Uri.parse('https://zenbu.meesam.app/guide/'),
                        mode: LaunchMode.externalApplication,
                      );
                    },
                    child: Text(context.l10n.needHelp),
                  ),
                ],
              ),
            )
          : ListView.builder(
              itemCount: _repos.length,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
              itemBuilder: (context, index) {
                final repo = _repos[index];
                return Card(
                  color: Theme.of(context).colorScheme.onInverseSurface,
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  elevation: 1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(
                            repo.name,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _buildEcosystemChip(context, repo.ecosystemLabel),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text(
                          repo.jsonUrl,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text(context.l10n.removeRepository),
                            content: Text(
                              context.l10n.removeRepoConfirm(repo.name),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: Text(context.l10n.cancel),
                              ),
                              TextButton(
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  _deleteRepository(repo.jsonUrl);
                                },
                                child: Text(
                                  context.l10n.remove,
                                  style: const TextStyle(color: Colors.red),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _ExtensionSettingsSheet extends StatefulWidget {
  final ExtSource ext;

  const _ExtensionSettingsSheet({required this.ext});

  @override
  State<_ExtensionSettingsSheet> createState() =>
      _ExtensionSettingsSheetState();
}

class _ExtensionSettingsSheetState extends State<_ExtensionSettingsSheet> {
  List<dynamic> _preferences = [];
  Map<String, dynamic> _savedValues = {};
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getKeys();
      final prefix = 'ext_pref_${widget.ext.id}_';
      final saved = <String, dynamic>{};
      for (final key in keys) {
        if (key.startsWith(prefix)) {
          final prefKey = key.substring(prefix.length);
          final raw = prefs.getString(key);
          if (raw != null) {
            try {
              saved[prefKey] = json.decode(raw);
            } catch (_) {}
          }
        }
      }

      final definitions = await RepoService.getExtensionPreferences(widget.ext);

      setState(() {
        _preferences = definitions;
        _savedValues = saved;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _updateValue(String key, dynamic value) async {
    final prefs = await SharedPreferences.getInstance();
    final prefKey = 'ext_pref_${widget.ext.id}_$key';
    await prefs.setString(prefKey, json.encode(value));
    setState(() {
      _savedValues[key] = value;
    });
  }

  dynamic _getCurrentValue(Map<String, dynamic> pref) {
    final key = pref['key'] as String;
    if (_savedValues.containsKey(key)) {
      return _savedValues[key];
    }
    if (pref['checkBoxPreference'] != null) {
      return pref['checkBoxPreference']['value'] ?? false;
    }
    if (pref['switchPreferenceCompat'] != null) {
      return pref['switchPreferenceCompat']['value'] ?? false;
    }
    if (pref['editTextPreference'] != null) {
      return pref['editTextPreference']['value'] ?? '';
    }
    if (pref['listPreference'] != null) {
      final lp = pref['listPreference'];
      final valueIndex = lp['valueIndex'] as int? ?? 0;
      final entryValues = List<String>.from(lp['entryValues'] ?? []);
      if (valueIndex >= 0 && valueIndex < entryValues.length) {
        return entryValues[valueIndex];
      }
      return '';
    }
    if (pref['multiSelectListPreference'] != null) {
      return List<String>.from(
        pref['multiSelectListPreference']['values'] ?? [],
      );
    }
    return null;
  }

  void _showTextDialog(String key, Map<String, dynamic> p, String currVal) {
    final controller = TextEditingController(text: currVal);
    final dialogTitle =
        p['dialogTitle'] as String? ??
        p['title'] as String? ??
        context.l10n.editSetting;
    final dialogMessage =
        p['dialogMessage'] as String? ?? p['summary'] as String? ?? '';
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(dialogTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (dialogMessage.isNotEmpty) ...[
              Text(
                dialogMessage,
                style: const TextStyle(fontSize: 14, color: Colors.grey),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: controller,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              autofocus: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () {
              _updateValue(key, controller.text.trim());
              Navigator.pop(context);
            },
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
  }

  void _showListDialog(
    String key,
    String title,
    String summary,
    List<String> entries,
    List<String> entryValues,
    String currVal,
  ) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final val = entryValues[index];
              final label = entries[index];
              return RadioListTile<String>(
                title: Text(label),
                value: val,
                // ignore: deprecated_member_use
                groupValue: currVal,
                // ignore: deprecated_member_use
                onChanged: (newVal) {
                  if (newVal != null) {
                    _updateValue(key, newVal);
                  }
                  Navigator.pop(context);
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
        ],
      ),
    );
  }

  void _showMultiSelectDialog(
    String key,
    String title,
    List<String> entries,
    List<String> entryValues,
    List<String> currVals,
  ) {
    final selected = List<String>.from(currVals);
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final val = entryValues[index];
                final label = entries[index];
                final isChecked = selected.contains(val);
                return CheckboxListTile(
                  title: Text(label),
                  value: isChecked,
                  onChanged: (checked) {
                    setDialogState(() {
                      if (checked == true) {
                        selected.add(val);
                      } else {
                        selected.remove(val);
                      }
                    });
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                _updateValue(key, selected);
                Navigator.pop(context);
              },
              child: Text(context.l10n.ok),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade400,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: widget.ext.iconUrl.isNotEmpty
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: CustomImage(
                                imageUrl: widget.ext.iconUrl,
                                fit: BoxFit.cover,
                                borderRadius: BorderRadius.circular(8),
                                errorWidget: const Icon(
                                  Icons.extension,
                                  color: Colors.blueGrey,
                                  size: 28,
                                ),
                              ),
                            )
                          : const Icon(
                              Icons.extension,
                              color: Colors.blueGrey,
                              size: 28,
                            ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.ext.name,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            context.l10n.versionWithLang(
                              widget.ext.version,
                              widget.ext.lang.toUpperCase(),
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 24),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.5,
                ),
                child: _buildBody(),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator.adaptive(),
              const SizedBox(height: 16),
              Text(
                context.l10n.readingSettings,
                style: const TextStyle(color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 16),
              Text(
                context.l10n.failedToLoadSettings(_error!),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red),
              ),
            ],
          ),
        ),
      );
    }

    if (_preferences.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.tune, size: 48, color: Colors.grey),
              const SizedBox(height: 16),
              Text(
                context.l10n.thisExtensionHasNoSettings,
                style: const TextStyle(color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      itemCount: _preferences.length,
      itemBuilder: (context, index) {
        final Map<String, dynamic> pref = Map<String, dynamic>.from(
          _preferences[index],
        );
        final key = pref['key'] as String? ?? '';
        if (key.isEmpty) return const SizedBox.shrink();

        if (pref['checkBoxPreference'] != null ||
            pref['switchPreferenceCompat'] != null) {
          final isCompat = pref['switchPreferenceCompat'] != null;
          final p = isCompat
              ? pref['switchPreferenceCompat']
              : pref['checkBoxPreference'];
          final title = p['title'] as String? ?? '';
          final summary = p['summary'] as String? ?? '';
          final currValue = _getCurrentValue(pref) as bool? ?? false;
          return SwitchListTile.adaptive(
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: summary.isNotEmpty ? Text(summary) : null,
            value: currValue,
            onChanged: (val) => _updateValue(key, val),
          );
        }

        if (pref['editTextPreference'] != null) {
          final p = pref['editTextPreference'];
          final title = p['title'] as String? ?? '';
          final summary = p['summary'] as String? ?? '';
          final currValue = _getCurrentValue(pref) as String? ?? '';
          return ListTile(
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              currValue.isEmpty
                  ? (summary.isNotEmpty ? summary : context.l10n.notConfigured)
                  : currValue,
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _showTextDialog(key, p, currValue),
          );
        }

        if (pref['listPreference'] != null) {
          final p = pref['listPreference'];
          final title = p['title'] as String? ?? '';
          final summary = p['summary'] as String? ?? '';
          final entries = List<String>.from(p['entries'] ?? []);
          final entryValues = List<String>.from(p['entryValues'] ?? []);
          final currValue = _getCurrentValue(pref) as String? ?? '';

          String displayVal = currValue;
          final idx = entryValues.indexOf(currValue);
          if (idx != -1 && idx < entries.length) {
            displayVal = entries[idx];
          }

          return ListTile(
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              displayVal.isEmpty
                  ? (summary.isNotEmpty ? summary : context.l10n.chooseSetting)
                  : displayVal,
            ),
            trailing: const Icon(Icons.arrow_drop_down),
            onTap: () => _showListDialog(
              key,
              title,
              summary,
              entries,
              entryValues,
              currValue,
            ),
          );
        }

        if (pref['multiSelectListPreference'] != null) {
          final p = pref['multiSelectListPreference'];
          final title = p['title'] as String? ?? '';
          final summary = p['summary'] as String? ?? '';
          final entries = List<String>.from(p['entries'] ?? []);
          final entryValues = List<String>.from(p['entryValues'] ?? []);
          final currValues = List<String>.from(_getCurrentValue(pref) ?? []);

          final List<String> displayVals = [];
          for (final val in currValues) {
            final idx = entryValues.indexOf(val);
            if (idx != -1 && idx < entries.length) {
              displayVals.add(entries[idx]);
            } else {
              displayVals.add(val);
            }
          }
          final displayString = displayVals.isEmpty
              ? (summary.isNotEmpty ? summary : context.l10n.noneSelected)
              : displayVals.join(', ');

          return ListTile(
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(displayString),
            trailing: const Icon(Icons.arrow_drop_down),
            onTap: () => _showMultiSelectDialog(
              key,
              title,
              entries,
              entryValues,
              currValues,
            ),
          );
        }

        return const SizedBox.shrink();
      },
    );
  }
}

class _ExtListItem {
  final bool isHeader;
  final String? lang;
  final ExtSource? ext;

  const _ExtListItem._({required this.isHeader, this.lang, this.ext});

  factory _ExtListItem.header(String lang) =>
      _ExtListItem._(isHeader: true, lang: lang);

  factory _ExtListItem.extension(ExtSource ext) =>
      _ExtListItem._(isHeader: false, ext: ext);
}

class _TypeChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _TypeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(
        color: selected
            ? colorScheme.primary
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: selected ? colorScheme.primary : colorScheme.outlineVariant,
          width: 1.2,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected
                      ? colorScheme.onPrimary
                      : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? colorScheme.onPrimary
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
