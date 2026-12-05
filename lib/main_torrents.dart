import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'main.dart';
import 'settings.dart';

/// Entry point of the VMPP Torrents app.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final settings = await AppSettings.load();
  runApp(VmppApp(settings: settings, torrentsMode: true));
}
