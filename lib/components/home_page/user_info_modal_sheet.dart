import 'package:zenbu/pages/authentication_page.dart';
import 'package:zenbu/pages/notification_page.dart';
import 'package:zenbu/state_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenbu/authentication_token_controller.dart';
import 'package:provider/provider.dart';
import 'package:zenbu/components/global/custom_image.dart';
import 'package:zenbu/pages/settings_page.dart';
import 'package:zenbu/pages/user_profile_page.dart';
import 'package:zenbu/l10n/l10n_extension.dart';

class UserInfoModalSheet extends StatelessWidget {
  const UserInfoModalSheet({
    super.key,
    required this.profileImage,
    required this.username,
    required this.userId,
  });
  final String profileImage;
  final String username;
  final int userId;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.only(bottom: 30),
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 50, left: 20, right: 20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => UserProfilePage(userId: userId),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Row(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).colorScheme.onSecondary,
                            ),
                            borderRadius: const BorderRadius.all(
                              Radius.circular(360),
                            ),
                          ),
                          child: CustomImage(
                            height: 70,
                            width: 70,
                            fit: BoxFit.fill,
                            imageUrl: profileImage,
                            borderRadius: BorderRadius.circular(360),
                          ),
                        ),
                        const Padding(padding: EdgeInsets.all(10)),
                        Expanded(
                          child: Text(
                            username,
                            style: const TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const Padding(padding: EdgeInsets.all(15)),
              InkWell(
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (context) => NotificationPage()),
                  );
                },
                child: Container(
                  height: 60,
                  margin: const EdgeInsets.only(left: 45),
                  width: double.infinity,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(Icons.notifications),
                      const Padding(padding: EdgeInsets.only(left: 20)),
                      Text(
                        context.l10n.notifications,
                        style: const TextStyle(fontSize: 18),
                      ),
                    ],
                  ),
                ),
              ),

              InkWell(
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => const SettingsPage(),
                    ),
                  );
                },
                child: Container(
                  height: 60,
                  margin: const EdgeInsets.only(left: 45),
                  width: double.infinity,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(Icons.settings),
                      const Padding(padding: EdgeInsets.only(left: 20)),
                      Text(
                        context.l10n.settings,
                        style: const TextStyle(fontSize: 18),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: () {
                  showDialog(
                    context: context,
                    builder: (context) {
                      return AlertDialog(
                        title: Text(context.l10n.logout),
                        content: Text(context.l10n.doYouWantToLogout),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: Text(context.l10n.cancel),
                          ),
                          FilledButton(
                            onPressed: () {
                              Navigator.of(context).pop();
                              TokenStorage.clearTokens();
                              Provider.of<StateProvider>(
                                context,
                                listen: false,
                              ).alData = {};
                              Provider.of<StateProvider>(
                                context,
                                listen: false,
                              ).mangaDiscoveryData = {};
                              Provider.of<StateProvider>(
                                context,
                                listen: false,
                              ).animeDiscoveryData = {};
                              Navigator.of(context).pop();
                              Navigator.of(context).pushReplacement(
                                MaterialPageRoute(
                                  builder: (context) => AuthenticationPage(),
                                ),
                              );
                            },
                            child: Text(context.l10n.yes),
                          ),
                        ],
                      );
                    },
                  );
                },
                child: Container(
                  height: 60,
                  margin: const EdgeInsets.only(left: 45),
                  width: double.infinity,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(Icons.logout),
                      const Padding(padding: EdgeInsets.only(left: 20)),
                      Text(
                        context.l10n.logout,
                        style: const TextStyle(fontSize: 18),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
