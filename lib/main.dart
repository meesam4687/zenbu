import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:zenbu/state_provider.dart';
import 'package:zenbu/theme/custom_themes.dart';
import 'package:zenbu/main_page_view.dart';
import 'package:zenbu/pages/authentication_page.dart';
import 'package:zenbu/authentication_token_controller.dart';
import 'package:zenbu/deep_link_controller.dart';
import 'package:flutter/services.dart';
import 'package:zenbu/l10n/app_localizations.dart';

String? token;
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      statusBarColor: Colors.transparent,
    ),
  );
  token = await TokenStorage.getAccessToken();
  runApp(const MyApp());
}

Locale resolveAppLocale(Locale? locale, Iterable<Locale> supportedLocales) {
  if (locale != null) {
    for (final supportedLocale in supportedLocales) {
      if (supportedLocale.languageCode == locale.languageCode &&
          supportedLocale.countryCode == locale.countryCode) {
        return supportedLocale;
      }
    }
  }
  return const Locale('en', 'GB');
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final DeepLinkController _deepLinkController;

  @override
  void initState() {
    super.initState();
    _deepLinkController = DeepLinkController(navigatorKey: _navigatorKey);
    _deepLinkController.init();
  }

  @override
  void dispose() {
    _deepLinkController.dispose();
    super.dispose();
  }

  static final _defaultLightScheme = ColorScheme.fromSeed(
    seedColor: Colors.deepPurple,
  );
  static final _defaultDarkScheme = ColorScheme.fromSeed(
    seedColor: Colors.deepPurple,
    brightness: Brightness.dark,
  );

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => StateProvider(),
      child: Consumer<StateProvider>(
        builder: (context, provider, _) {
          return DynamicColorBuilder(
            builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
              final seedColor = provider.seedColor;

              ColorScheme lightScheme = seedColor != null
                  ? ColorScheme.fromSeed(seedColor: seedColor)
                  : lightDynamic ?? _defaultLightScheme;
              ColorScheme darkScheme = seedColor != null
                  ? ColorScheme.fromSeed(
                      seedColor: seedColor,
                      brightness: Brightness.dark,
                    )
                  : darkDynamic ?? _defaultDarkScheme;

              final customTheme = provider.selectedCustomTheme != null
                  ? customThemes.firstWhere(
                      (t) => t.name == provider.selectedCustomTheme,
                      orElse: () => customThemes[0],
                    )
                  : null;

              if (customTheme != null) {
                if (customTheme.isLightOnly) {
                  lightScheme = customTheme.colorScheme;
                } else if (customTheme.isDarkOnly) {
                  darkScheme = customTheme.colorScheme;
                } else {
                  if (customTheme.colorScheme.brightness == Brightness.dark) {
                    darkScheme = customTheme.colorScheme;
                  } else {
                    lightScheme = customTheme.colorScheme;
                  }
                }
              }

              final isDark =
                  (provider.themeMode == ThemeMode.dark) ||
                  (provider.themeMode == ThemeMode.system &&
                      MediaQuery.platformBrightnessOf(context) ==
                          Brightness.dark);

              SystemChrome.setSystemUIOverlayStyle(
                SystemUiOverlayStyle(
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarDividerColor: Colors.transparent,
                  systemNavigationBarIconBrightness: isDark
                      ? Brightness.light
                      : Brightness.dark,
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: isDark
                      ? Brightness.light
                      : Brightness.dark,
                ),
              );

              return MaterialApp(
                navigatorKey: _navigatorKey,
                debugShowCheckedModeBanner: false,
                onGenerateTitle: (context) =>
                    AppLocalizations.of(context)!.appTitle,
                locale: provider.locale,
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                localeResolutionCallback: resolveAppLocale,
                builder: (context, child) {
                  final mediaQuery = MediaQuery.of(context);
                  return MediaQuery(
                    data: mediaQuery.copyWith(
                      textScaler: mediaQuery.textScaler.clamp(
                        minScaleFactor: 1.0,
                        maxScaleFactor: 1.2,
                      ),
                    ),
                    child: child!,
                  );
                },
                theme: ThemeData(
                  colorScheme: lightScheme,
                  canvasColor: (customTheme != null && customTheme.isLightOnly)
                      ? customTheme.scaffoldBackgroundColor
                      : lightScheme.surface,
                  scaffoldBackgroundColor:
                      (customTheme != null && customTheme.isLightOnly)
                      ? customTheme.scaffoldBackgroundColor
                      : null,
                  useMaterial3: true,
                ),
                darkTheme: ThemeData(
                  colorScheme: darkScheme,
                  canvasColor: (customTheme != null && customTheme.isDarkOnly)
                      ? customTheme.scaffoldBackgroundColor
                      : darkScheme.surface,
                  scaffoldBackgroundColor:
                      (customTheme != null && customTheme.isDarkOnly)
                      ? customTheme.scaffoldBackgroundColor
                      : null,
                  useMaterial3: true,
                ),
                themeMode: provider.themeMode,
                home: (token == null) ? AuthenticationPage() : MainPageView(),
              );
            },
          );
        },
      ),
    );
  }
}
