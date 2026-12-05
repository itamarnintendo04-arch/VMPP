import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'main.dart';
import 'settings.dart';

/// Entry point of the VMPP TV app (install on the TV / TV box).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final settings = await AppSettings.load();
  runApp(VmppApp(settings: settings, tvMode: true));
}
