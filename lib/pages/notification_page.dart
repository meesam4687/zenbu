import 'package:provider/provider.dart';
import 'package:zenbu/services/anilist/anilist.dart';
import 'package:zenbu/components/notification_page/notification_card.dart';
import 'package:zenbu/pages/error_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenbu/state_provider.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class NotificationPage extends StatefulWidget {
  const NotificationPage({super.key});

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage> {
  List<Map> items = [];
  int page = 1;
  int _unreadCount = 0;
  bool _clearedUnread = false;
  final ScrollController _scrollController = ScrollController();
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final viewer = Provider.of<StateProvider>(
      context,
      listen: false,
    ).alData["data"]?["Viewer"];
    if (viewer != null && viewer["unreadNotificationCount"] != null) {
      _unreadCount = (viewer["unreadNotificationCount"] as num).toInt();
    }
    _loadMore();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 100 &&
        !_isLoading) {
      _loadMore();
    }
  }

  void _loadMore() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      Map data = await getNotifications(page, 10);
      if (!_clearedUnread && mounted) {
        if (_unreadCount == 0) {
          final viewer = Provider.of<StateProvider>(
            context,
            listen: false,
          ).alData["data"]?["Viewer"];
          if (viewer != null && viewer["unreadNotificationCount"] != null) {
            _unreadCount = (viewer["unreadNotificationCount"] as num).toInt();
          }
        }
      }

      setState(() {
        for (var item in (data["data"]["Page"]["notifications"] as List)) {
          if (item.isNotEmpty) {
            items.add(item);
          }
        }
        page++;
        _isLoading = false;
      });

      if (!_clearedUnread && mounted) {
        Provider.of<StateProvider>(context, listen: false).clearNotifications();
        _clearedUnread = true;
      }
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  void _reload() {
    setState(() {
      items.clear();
      page = 1;
      _errorMessage = null;
    });
    _loadMore();
  }

  Future<void> _handleRefresh() async {
    try {
      Map data = await getNotifications(1, 10);
      if (mounted) {
        setState(() {
          items.clear();
          for (var item in (data["data"]["Page"]["notifications"] as List)) {
            if (item.isNotEmpty) {
              items.add(item);
            }
          }
          page = 2;
          _unreadCount = 0;
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
        });
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.notifications)),
      body: RefreshIndicator(
        onRefresh: _handleRefresh,
        child: _errorMessage != null
            ? SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: SizedBox(
                  height: MediaQuery.of(context).size.height - 120,
                  child: Center(
                    child: Error(reload: _reload, message: _errorMessage),
                  ),
                ),
              )
            : (items.isEmpty)
            ? (_isLoading
                  ? const SingleChildScrollView(
                      physics: AlwaysScrollableScrollPhysics(),
                      child: SizedBox(
                        height: 400,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    )
                  : SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      child: SizedBox(
                        height: MediaQuery.of(context).size.height - 120,
                        child: Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.notifications_off_outlined,
                                size: 48,
                                color: Theme.of(context).colorScheme.outline,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                context.l10n.noNotifications,
                                style: TextStyle(
                                  fontSize: 16,
                                  color: Theme.of(context).colorScheme.outline,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ))
            : Container(
                margin: const EdgeInsets.only(left: 10, right: 10, top: 10),
                child: SafeArea(
                  child: Column(
                    children: [
                      Expanded(
                        child: GridView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          controller: _scrollController,
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                childAspectRatio: 16 / 8,
                                maxCrossAxisExtent: 410,
                              ),
                          itemCount: _isLoading
                              ? items.length + 1
                              : items.length,
                          itemBuilder: (context, index) {
                            if (index == items.length && _isLoading == true) {
                              return const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(8.0),
                                  child: CircularProgressIndicator(),
                                ),
                              );
                            }
                            return NotificationCard(
                              notificationData: items[index],
                              isUnread: index < _unreadCount,
                            );
                          },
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
