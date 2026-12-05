import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';

import 'home_page.dart';
import 'settings.dart';
import 'torrents/torrents_home_page.dart';
import 'tv/tv_receiver_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final settings = await AppSettings.load();
  runApp(VmppApp(settings: settings));
}

class VmppApp extends StatelessWidget {
  const VmppApp({
    super.key,
    required this.settings,
    this.tvMode = false,
    this.torrentsMode = false,
  });
  final AppSettings settings;

  /// VMPP TV: opens straight into the receiver screen.
  final bool tvMode;

  /// VMPP Torrents: opens into the torrent manager.
  final bool torrentsMode;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: tvMode
            ? 'VMPP TV'
            : torrentsMode
                ? 'VMPP Torrents'
                : 'VMPP',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF6D00),
            brightness: Brightness.dark,
          ),
          scaffoldBackgroundColor: const Color(0xFF111318),
        ),
        locale: settings.language.isEmpty ? null : Locale(settings.language),
        supportedLocales: const [Locale('he'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: tvMode
            ? TvReceiverPage(settings: settings, standalone: true)
            : torrentsMode
                ? TorrentsHomePage(settings: settings)
                : HomePage(settings: settings),
      ),
    );
  }
}
