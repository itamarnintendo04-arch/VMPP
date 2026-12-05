import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../settings.dart';
import 'torrent_session.dart';

/// VMPP Torrents: keeps a list of torrents that download (and stay) on the
/// device, restored when the app starts again.
class TorrentManager extends ChangeNotifier {
  TorrentManager(this.settings);
  final AppSettings settings;
  final List<TorrentSession> sessions = [];
  Directory? _base;

  /// Folder that holds all downloads.
  Future<Directory> baseDir() async {
    if (_base != null) return _base!;
    Directory? d;
    try {
      if (Platform.isAndroid) {
        d = await getExternalStorageDirectory();
      } else if (Platform.isIOS) {
        d = await getApplicationDocumentsDirectory(); // visible in the Files app
      } else {
        d = await getDownloadsDirectory();
      }
    } catch (_) {}
    d ??= await getApplicationDocumentsDirectory();
    _base = Directory(p.join(d.path, 'VMPP Torrents'));
    await _base!.create(recursive: true);
    return _base!;
  }

  Future<void> load() async {
    for (final src in settings.torrentSources) {
      await _open(src);
    }
  }

  /// Adds a magnet link or .torrent file. Returns the (possibly existing) torrent.
  Future<TorrentSession> add(String source) async {
    var src = source.trim();
    final existing = sessions.where((s) => s.key == torrentKey(src)).firstOrNull;
    if (existing != null) return existing;
    if (!src.toLowerCase().startsWith('magnet:')) {
      // Keep our own copy: picked files may live in a temporary cache.
      final dir = Directory(p.join((await baseDir()).path, '.torrents'));
      await dir.create(recursive: true);
      final copy = File(p.join(dir.path, p.basename(src)));
      if (copy.path != src) await File(src).copy(copy.path);
      src = copy.path;
    }
    final session = await _open(src);
    settings.torrentSources = [...settings.torrentSources, src];
    return session;
  }

  Future<TorrentSession> _open(String src) async {
    final base = await baseDir();
    final session = TorrentSession(
      source: src,
      saveDir: Directory(p.join(base.path, torrentKey(src))),
      streaming: false, // VMPP Torrents: watch once the download is complete
    );
    sessions.add(session);
    notifyListeners();
    session.start();
    return session;
  }

  Future<void> remove(TorrentSession session, {bool deleteFiles = false}) async {
    sessions.remove(session);
    settings.torrentSources = settings.torrentSources.where((s) => s != session.source).toList();
    notifyListeners();
    await session.close(deleteFiles: deleteFiles);
    if (deleteFiles && !session.source.toLowerCase().startsWith('magnet:')) {
      try {
        await File(session.source).delete();
      } catch (_) {}
    }
  }
}
