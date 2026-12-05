import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:b_encode_decode/b_encode_decode.dart' as bencode;
import 'package:dtorrent_task_v2/dtorrent_task_v2.dart' as dt;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'l10n.dart';
import 'media_utils.dart';
import 'player_page.dart';
import 'settings.dart';

bool isTorrentSource(String s) =>
    s.toLowerCase().startsWith('magnet:') || extOf(s) == 'torrent';

/// Port of the torrent engine's built-in streaming HTTP server.
const _streamPort = 9090;

String _fmtBytes(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${units[i]}';
}

/// Streams a video straight out of a magnet link or .torrent file:
/// fetches the metadata, lets the user pick a file and plays it while it
/// downloads (pieces are fetched in playback order).
class TorrentPage extends StatefulWidget {
  const TorrentPage({super.key, required this.settings, required this.source});
  final AppSettings settings;

  /// Magnet link or path to a .torrent file.
  final String source;

  @override
  State<TorrentPage> createState() => _TorrentPageState();
}

class _TorrentPageState extends State<TorrentPage> {
  dt.MetadataDownloader? _meta;
  dt.TorrentTask? _task;
  dt.TorrentModel? _model;
  Directory? _dir;
  Timer? _timer;
  double _metaProgress = 0;
  String? _error;
  bool _autoStarted = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final src = widget.source.trim();
    try {
      widget.settings.addRecent(src);
      if (src.toLowerCase().startsWith('magnet:')) {
        final magnet = dt.MagnetParser.parse(src);
        if (magnet == null) throw const FormatException('Invalid magnet link');
        final meta = dt.MetadataDownloader.fromMagnet(src);
        _meta = meta;
        meta.createListener()
          ..on<dt.MetaDataDownloadProgress>((e) {
            if (mounted) setState(() => _metaProgress = e.progress.toDouble());
          })
          ..on<dt.MetaDataDownloadFailed>((e) {
            if (mounted) setState(() => _error = e.error);
          })
          ..on<dt.MetaDataDownloadComplete>((e) async {
            try {
              final info = bencode.decode(Uint8List.fromList(e.data));
              final model = dt.TorrentParser.parseFromMap(<String, dynamic>{'info': info});
              final task = await _startTask(model, magnet);
              if (task == null) return;
              // Reuse the peers that served the metadata.
              for (final peer in meta.activePeers) {
                try {
                  task.addPeer(peer.address, dt.PeerSource.manual, type: peer.type);
                } catch (_) {}
              }
            } catch (err) {
              if (mounted) setState(() => _error = '$err');
            }
          });
        await meta.startDownload();
      } else {
        await _startTask(await dt.TorrentModel.parse(src), null);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<dt.TorrentTask?> _startTask(dt.TorrentModel model, dt.MagnetLink? magnet) async {
    if (_disposed) return null;
    final dir = Directory(p.join(Directory.systemTemp.path, 'vmpp_torrent',
        DateTime.now().millisecondsSinceEpoch.toString()));
    await dir.create(recursive: true);
    _dir = dir;
    final task = dt.TorrentTask.newTask(
      model,
      dir.path,
      true, // streaming mode
      magnet != null && magnet.webSeeds.isNotEmpty ? magnet.webSeeds : null,
      magnet != null && magnet.acceptableSources.isNotEmpty ? magnet.acceptableSources : null,
      dt.SequentialConfig.forVideoStreaming(),
    );
    _task = task;
    await task.start();
    if (magnet != null && magnet.trackers.isNotEmpty) {
      final hex = magnet.infoHashString;
      final hash = Uint8List.fromList(List.generate(
          hex.length ~/ 2, (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16)));
      for (final t in magnet.trackers) {
        try {
          task.startAnnounceUrl(t, hash);
        } catch (_) {}
      }
    }
    await task.startStreaming();
    if (_disposed) return task;
    setState(() => _model = model);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _maybeAutoPlay();
    return task;
  }

  List<dt.TorrentFileModel> get _media {
    final files = _model?.files ?? const <dt.TorrentFileModel>[];
    return files.where((f) => !f.isPaddingFile && isMediaFile(f.name)).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
  }

  /// One video in the torrent (the usual case) → start playing right away.
  void _maybeAutoPlay() {
    if (_autoStarted) return;
    final media = _media;
    if (media.length == 1) {
      _autoStarted = true;
      _play(media.first);
    }
  }

  Future<void> _play(dt.TorrentFileModel f) async {
    final url = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _streamPort,
      pathSegments: f.path.split('/'),
    ).toString();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(
        settings: widget.settings,
        sources: [url],
        titles: {url: f.name},
        remember: false,
      ),
    ));
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    final meta = _meta, task = _task, dir = _dir;
    () async {
      try {
        await meta?.stop();
      } catch (_) {}
      try {
        await task?.stop();
        await task?.dispose();
      } catch (_) {}
      try {
        await dir?.delete(recursive: true); // temporary download
      } catch (_) {}
    }();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final task = _task;
    final model = _model;
    final ready = task != null && model != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(model?.name ?? context.tr('torrent'),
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
                          ready
                              ? '${(task.progress * 100).toStringAsFixed(1)}%'
                              : context.tr('torrent_metadata'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: ready
                          ? task.progress.clamp(0.0, 1.0)
                          : (_metaProgress > 0 ? _metaProgress.clamp(0.0, 1.0) : null),
                      minHeight: 6,
                    ),
                    const SizedBox(height: 12),
                    if (ready)
                      Wrap(spacing: 16, runSpacing: 4, children: [
                        _stat(Icons.south, '${_fmtBytes(task.currentDownloadSpeed * 1000)}/s'),
                        _stat(Icons.north, '${_fmtBytes(task.uploadSpeed * 1000)}/s'),
                        _stat(Icons.people,
                            '${task.connectedPeersNumber} (${task.seederNumber} seeds)'),
                        _stat(Icons.save_alt,
                            '${_fmtBytes(task.downloaded ?? 0)} / ${_fmtBytes(model.totalSize)}'),
                      ]),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              Text(context.tr('torrent_hint'), style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 16),
              if (ready) ...[
                Text(context.tr('torrent_files'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                for (final f in _media)
                  Card(
                    child: ListTile(
                      leading: Icon(isAudioFile(f.name) ? Icons.music_note : Icons.movie,
                          color: cs.primary),
                      title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(_fmtBytes(f.length)),
                      trailing: const Icon(Icons.play_circle_fill, size: 36),
                      onTap: () => _play(f),
                    ),
                  ),
                if (_media.isEmpty) Text(context.tr('torrent_no_media')),
              ],
            ]),
    );
  }

  Widget _stat(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16),
        const SizedBox(width: 4),
        Text(text, textDirection: TextDirection.ltr),
      ]);
}
