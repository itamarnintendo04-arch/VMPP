import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'l10n.dart';
import 'settings.dart';
import 'torrents/torrent_session.dart';
import 'torrents/torrent_widgets.dart';

export 'torrents/torrent_session.dart' show isTorrentSource;

/// Quick "watch a torrent" screen of VMPP: streams a magnet link or .torrent
/// file while it downloads. Files are temporary and removed on exit
/// (VMPP Torrents is the app for keeping downloads).
class TorrentPage extends StatefulWidget {
  const TorrentPage({super.key, required this.settings, required this.source});
  final AppSettings settings;

  /// Magnet link or path to a .torrent file.
  final String source;

  @override
  State<TorrentPage> createState() => _TorrentPageState();
}

class _TorrentPageState extends State<TorrentPage> {
  late final TorrentSession session = TorrentSession(
    source: widget.source.trim(),
    saveDir: Directory(p.join(Directory.systemTemp.path, 'vmpp_torrent',
        DateTime.now().millisecondsSinceEpoch.toString())),
  );
  bool _autoStarted = false;

  @override
  void initState() {
    super.initState();
    widget.settings.addRecent(widget.source.trim());
    session.addListener(_maybeAutoPlay);
    session.start();
  }

  /// One video in the torrent (the usual case) → start playing right away.
  void _maybeAutoPlay() {
    if (_autoStarted || !session.ready || !mounted) return;
    final media = session.mediaFiles;
    if (media.length == 1) {
      _autoStarted = true;
      playTorrentFile(context, widget.settings, session, media.first);
    }
  }

  @override
  void dispose() {
    session.removeListener(_maybeAutoPlay);
    session.close(deleteFiles: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: session,
          builder: (context, _) => Text(
              session.ready ? session.name : context.tr('torrent'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ),
      ),
      body: TorrentSessionView(
        session: session,
        settings: widget.settings,
        hint: context.tr('torrent_hint'),
      ),
    );
  }
}
