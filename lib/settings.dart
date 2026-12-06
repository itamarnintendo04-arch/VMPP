import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistent app settings (subtitle style, language, recents, resume points).
class AppSettings extends ChangeNotifier {
  AppSettings._(this._prefs);
  final SharedPreferences _prefs;

  static Future<AppSettings> load() async =>
      AppSettings._(await SharedPreferences.getInstance());

  // ---- Subtitle style ----
  double get subFontSize => _prefs.getDouble('subFontSize') ?? 34;
  set subFontSize(double v) => _setDouble('subFontSize', v);

  int get subColor => _prefs.getInt('subColor') ?? 0xFFFFFFFF;
  set subColor(int v) => _setInt('subColor', v);

  double get subBgOpacity => _prefs.getDouble('subBgOpacity') ?? 0;
  set subBgOpacity(double v) => _setDouble('subBgOpacity', v);

  bool get subBold => _prefs.getBool('subBold') ?? true;
  set subBold(bool v) => _setBool('subBold', v);

  double get subBottom => _prefs.getDouble('subBottom') ?? 36;
  set subBottom(double v) => _setDouble('subBottom', v);

  /// mpv `sub-codepage` value, or 'auto'.
  String get subEncoding => _prefs.getString('subEncoding') ?? 'auto';
  set subEncoding(String v) => _setString('subEncoding', v);

  TextStyle subtitleTextStyle() => buildSubtitleStyle(
      fontSize: subFontSize, color: subColor, bgOpacity: subBgOpacity, bold: subBold);

  /// Subtitle style as JSON, sent to VMPP TV so the TV looks like the phone.
  Map<String, dynamic> subtitleStyleJson() => {
        'fontSize': subFontSize,
        'color': subColor,
        'bgOpacity': subBgOpacity,
        'bold': subBold,
        'bottom': subBottom,
      };

  static TextStyle buildSubtitleStyle({
    required double fontSize,
    required int color,
    required double bgOpacity,
    required bool bold,
  }) =>
      TextStyle(
        fontSize: fontSize,
        color: Color(color),
        fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        height: 1.35,
        backgroundColor:
            bgOpacity <= 0 ? Colors.transparent : Colors.black.withValues(alpha: bgOpacity),
        // Black outline so subtitles stay readable without a background box.
        shadows: const [
          Shadow(blurRadius: 2, color: Colors.black, offset: Offset(1.5, 1.5)),
          Shadow(blurRadius: 2, color: Colors.black, offset: Offset(-1.5, -1.5)),
          Shadow(blurRadius: 2, color: Colors.black, offset: Offset(1.5, -1.5)),
          Shadow(blurRadius: 2, color: Colors.black, offset: Offset(-1.5, 1.5)),
        ],
      );

  // ---- General ----
  /// '' = system language, otherwise 'he' / 'en'.
  String get language => _prefs.getString('language') ?? '';
  set language(String v) => _setString('language', v);

  bool get autoResume => _prefs.getBool('autoResume') ?? true;
  set autoResume(bool v) => _setBool('autoResume', v);

  /// VMPP TV: fixed subtitle correction (seconds) for this TV, added to the
  /// phone's delay. Negative = subtitles earlier.
  double get tvSubOffset => _prefs.getDouble('tvSubOffset') ?? 0;
  set tvSubOffset(double v) => _setDouble('tvSubOffset', v);

  /// VMPP TV: decode video in software (fixes a black picture on some TVs).
  bool get tvSoftwareDecode => _prefs.getBool('tvSoftwareDecode') ?? false;
  set tvSoftwareDecode(bool v) => _setBool('tvSoftwareDecode', v);

  // ---- Recents ----
  List<String> get recents => _prefs.getStringList('recents') ?? const [];

  void addRecent(String uri) {
    final list = [uri, ...recents.where((e) => e != uri)];
    _prefs.setStringList('recents', list.take(50).toList());
    notifyListeners();
  }

  void removeRecent(String uri) {
    _prefs.setStringList('recents', recents.where((e) => e != uri).toList());
    notifyListeners();
  }

  void clearRecents() {
    _prefs.remove('recents');
    notifyListeners();
  }

  // ---- VMPP Torrents ----
  List<String> get torrentSources => _prefs.getStringList('torrentSources') ?? const [];
  set torrentSources(List<String> v) {
    _prefs.setStringList('torrentSources', v);
    notifyListeners();
  }

  // ---- Resume positions ----
  Duration positionFor(String uri) =>
      Duration(milliseconds: _prefs.getInt('pos:$uri') ?? 0);

  void savePosition(String uri, Duration pos) {
    if (pos <= Duration.zero) {
      _prefs.remove('pos:$uri');
    } else {
      _prefs.setInt('pos:$uri', pos.inMilliseconds);
    }
  }

  // ---- helpers ----
  void _setDouble(String k, double v) {
    _prefs.setDouble(k, v);
    notifyListeners();
  }

  void _setInt(String k, int v) {
    _prefs.setInt(k, v);
    notifyListeners();
  }

  void _setBool(String k, bool v) {
    _prefs.setBool(k, v);
    notifyListeners();
  }

  void _setString(String k, String v) {
    _prefs.setString(k, v);
    notifyListeners();
  }
}
