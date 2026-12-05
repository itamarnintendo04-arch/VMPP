import 'dart:async';

import 'package:flutter/material.dart';
import 'package:libtorrent_flutter/libtorrent_flutter.dart' as lt;

import 'l10n.dart';
import 'media_utils.dart';
import 'player_page.dart';
import 'settings.dart';

bool isTorrentSource(String s) =>
    s.toLowerCase().startsWith('magnet:') || extOf(s) == 'torrent';

/// Streams a video straight out of a magnet link or .torrent file:
/// downloads the metadata, lets the user pick a file and plays it while
/// it downloads (pieces are fetched in the order the player needs them).
class TorrentPage extends StatefulWidget {
  const TorrentPage({super.key, required this.settings, required this.source});
  final AppSettings settings;

  /// Magnet link or path to a .torrent file.
  final String source;

  @override
  State<TorrentPage> createState() => _TorrentPageState();
}

class _TorrentPageState extends State<TorrentPage> {
  lt.LibtorrentFlutter? _engine;
  int? _id;
  lt.TorrentInfo? _info;
  List<lt.FileInfo> _files = const [];
  StreamSubscription<Map<int, lt.TorrentInfo>>? _sub;
  String? _error;
  bool _autoStarted = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      await lt.LibtorrentFlutter.init();
      final engine = lt.LibtorrentFlutter.instance;
      _engine = engine;
      final src = widget.source.trim();
      final id = src.toLowerCase().startsWith('magnet:')
          ? engine.addMagnet(src)
          : engine.addTorrentFile(src);
      _id = id;
      widget.settings.addRecent(src);
      _sub = engine.torrentUpdates.listen((all) {
        final t = all[id];
        if (t == null || !mounted) return;
        if (t.hasMetadata && _files.isEmpty) {
          _files = engine.getFiles(id);
        }
        setState(() => _info = t);
        _maybeAutoPlay();
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  List<lt.FileInfo> get _media =>
      _files.where((f) => f.isStreamable || isMediaFile(f.name)).toList()
        ..sort((a, b) => b.size.compareTo(a.size));

  /// One video in the torrent (the usual case) → start playing right away.
  void _maybeAutoPlay() {
    if (_autoStarted || _files.isEmpty) return;
    final media = _media;
    if (media.length == 1) {
      _autoStarted = true;
      _play(media.first);
    }
  }

  Future<void> _play(lt.FileInfo f) async {
    final engine = _engine, id = _id;
    if (engine == null || id == null) return;
    try {
      final stream = engine.startStream(id, fileIndex: f.index, maxCacheBytes: 512 * 1024 * 1024);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PlayerPage(
          settings: widget.settings,
          sources: [stream.url],
          titles: {stream.url: f.name},
          remember: false,
        ),
      ));
      engine.stopStream(stream.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${context.tr('error')}: $e')));
      }
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    final id = _id;
    if (id != null) {
      try {
        _engine?.disposeTorrent(id); // stops streams and deletes the temp files
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = _info;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(t?.name.isNotEmpty == true ? t!.name : context.tr('torrent'),
            maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: _error != null
          ? Center(
              child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('${context.tr('error')}: $_error', textAlign: TextAlign.center),
            ))
          : ListView(padding: const EdgeInsets.all(16), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Icon(Icons.downloading),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t == null || !t.hasMetadata
                              ? context.tr('torrent_metadata')
                              : _stateLabel(context, t),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                        value: t == null || !t.hasMetadata ? null : t.progress, minHeight: 6),
                    const SizedBox(height: 12),
                    if (t != null)
                      Wrap(spacing: 16, runSpacing: 4, children: [
                        _stat(Icons.south, lt.formatSpeed(t.downloadRate)),
                        _stat(Icons.north, lt.formatSpeed(t.uploadRate)),
                        _stat(Icons.people, '${t.numPeers} (${t.numSeeds} seeds)'),
                        if (t.totalWanted > 0)
                          _stat(Icons.save_alt,
                              '${lt.formatBytes(t.totalDone)} / ${lt.formatBytes(t.totalWanted)}'),
                      ]),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              Text(context.tr('torrent_hint'), style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 16),
              if (_files.isNotEmpty) ...[
                Text(context.tr('torrent_files'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                for (final f in _media)
                  Card(
                    child: ListTile(
                      leading: Icon(isAudioFile(f.name) ? Icons.music_note : Icons.movie,
                          color: cs.primary),
                      title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(lt.formatBytes(f.size)),
                      trailing: const Icon(Icons.play_circle_fill, size: 36),
                      onTap: () => _play(f),
                    ),
                  ),
                if (_media.isEmpty) Text(context.tr('torrent_no_media')),
              ],
            ]),
    );
  }

  String _stateLabel(BuildContext context, lt.TorrentInfo t) {
    if (t.state == lt.TorrentState.error && t.errorMsg.isNotEmpty) return t.errorMsg;
    return '${t.state.label} • ${(t.progress * 100).toStringAsFixed(1)}%';
  }

  Widget _stat(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16),
        const SizedBox(width: 4),
        Text(text, textDirection: TextDirection.ltr),
      ]);
}
