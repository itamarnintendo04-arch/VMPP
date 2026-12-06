import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:b_encode_decode/b_encode_decode.dart' as bencode;
import 'package:dtorrent_task_v2/dtorrent_task_v2.dart' as dt;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../media_server.dart';
import '../media_utils.dart';

/// Serves torrent streams to this device's player and to VMPP TV on the LAN.
final torrentMediaServer = MediaServer();

bool isTorrentSource(String s) =>
    s.toLowerCase().startsWith('magnet:') || extOf(s) == 'torrent';

String formatBytes(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${units[i]}';
}

/// Well-known public trackers, used in addition to the torrent's own ones so
/// peers are found even when the torrent's trackers are down or unreachable.
final List<Uri> fallbackTrackers = [
  'udp://tracker.opentrackr.org:1337/announce',
  'http://tracker.opentrackr.org:1337/announce',
  'udp://open.demonii.com:1337/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker.torrent.eu.org:451/announce',
  'udp://exodus.desync.com:6969/announce',
  'udp://explodie.org:6969/announce',
  'udp://tracker.dler.org:6969/announce',
  'udp://opentracker.io:6969/announce',
  'udp://tracker.openbittorrent.com:6969/announce',
  'udp://tracker.qu.ax:6969/announce',
  'udp://tracker.tiny-vps.com:6969/announce',
].map(Uri.parse).toList();

/// Short stable id for a torrent source (magnet info-hash or file name).
String torrentKey(String source) {
  final m = RegExp(r'btih:([a-zA-Z0-9]+)').firstMatch(source);
  if (m != null) return m.group(1)!.toLowerCase();
  return p.basenameWithoutExtension(source).replaceAll(RegExp(r'[^\w\-. ]'), '_');
}

/// One torrent: fetches metadata (for magnets), downloads in streaming
/// order and exposes its media files as playable URLs.
class TorrentSession extends ChangeNotifier {
  TorrentSession({required this.source, required this.saveDir, this.streaming = true});

  /// Magnet link or path to a .torrent file.
  final String source;

  /// Where the files are written.
  final Directory saveDir;

  /// true: download in playback order so it can be watched while downloading
  /// (VMPP). false: regular full download, watch when finished (VMPP Torrents).
  final bool streaming;

  dt.MetadataDownloader? _meta;
  dt.TorrentTask? _task;
  dt.TorrentModel? model;
  double metaProgress = 0;
  String? error;
  bool paused = false;
  bool _closed = false;
  Timer? _ticker;
  Timer? _dhtTimer;
  StreamSubscription<List<Uri>>? _publicTrackers;

  String get key => torrentKey(source);
  bool get ready => _task != null && model != null;

  String get name {
    if (model != null) return model!.name;
    final dn = RegExp(r'[?&]dn=([^&]+)').firstMatch(source)?.group(1);
    if (dn != null) {
      try {
        return Uri.decodeQueryComponent(dn);
      } catch (_) {}
    }
    return displayName(source);
  }

  double get progress => _task?.progress.clamp(0.0, 1.0) ?? 0;
  bool get complete => ready && progress >= 0.999;
  double get downloadSpeed => (_task?.currentDownloadSpeed ?? 0) * 1000; // bytes/s
  double get uploadSpeed => (_task?.uploadSpeed ?? 0) * 1000;
  int get peers => _task?.connectedPeersNumber ?? 0;
  int get seeds => _task?.seederNumber ?? 0;
  int get downloaded => _task?.downloaded ?? 0;
  int get totalSize => model?.totalSize ?? 0;

  List<dt.TorrentFileModel> get mediaFiles {
    final files = model?.files ?? const <dt.TorrentFileModel>[];
    return files.where((f) => !f.isPaddingFile && isMediaFile(f.name)).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
  }

  Future<void> start() async {
    try {
      await saveDir.create(recursive: true);
      if (source.toLowerCase().startsWith('magnet:')) {
        final magnet = dt.MagnetParser.parse(source);
        if (magnet == null) throw const FormatException('Invalid magnet link');
        final meta = dt.MetadataDownloader(
          magnet.infoHashString,
          trackers: {...magnet.trackers, ...fallbackTrackers}.toList(),
        );
        _meta = meta;
        meta.createListener()
          ..on<dt.MetaDataDownloadProgress>((e) {
            metaProgress = e.progress.toDouble();
            notifyListeners();
          })
          ..on<dt.MetaDataDownloadFailed>((e) {
            error = e.error;
            notifyListeners();
          })
          ..on<dt.MetaDataDownloadComplete>((e) async {
            try {
              final info = bencode.decode(Uint8List.fromList(e.data));
              final m = dt.TorrentParser.parseFromMap(<String, dynamic>{'info': info});
              final task = await _startTask(m, magnet);
              if (task == null) return;
              for (final peer in meta.activePeers) {
                try {
                  task.addPeer(peer.address, dt.PeerSource.manual, type: peer.type);
                } catch (_) {}
              }
            } catch (err) {
              error = '$err';
              notifyListeners();
            }
          });
        await meta.startDownload();
      } else {
        await _startTask(await dt.TorrentModel.parse(source), null);
      }
    } catch (e) {
      error = '$e';
      notifyListeners();
    }
  }

  Future<dt.TorrentTask?> _startTask(dt.TorrentModel m, dt.MagnetLink? magnet) async {
    if (_closed) return null;
    final task = dt.TorrentTask.newTask(
      m,
      saveDir.path,
      streaming, // streaming: pieces in playback order
      magnet != null && magnet.webSeeds.isNotEmpty ? magnet.webSeeds : null,
      magnet != null && magnet.acceptableSources.isNotEmpty ? magnet.acceptableSources : null,
      streaming ? dt.SequentialConfig.forVideoStreaming() : null,
    );
    _task = task;
    await task.start();
    // Find peers everywhere we can: the magnet's trackers, well-known public
    // trackers, fresh public tracker lists from the internet, and DHT.
    final announced = <String>{...m.announces.map((u) => '$u')};
    void announce(Uri t) {
      if (_closed || !announced.add('$t')) return;
      try {
        task.startAnnounceUrl(t, m.infoHashBuffer);
      } catch (_) {}
    }

    magnet?.trackers.forEach(announce);
    fallbackTrackers.forEach(announce);
    _publicTrackers = dt.findPublicTrackers().listen((list) => list.forEach(announce),
        onError: (_) {});
    for (final node in m.nodes) {
      try {
        task.addDHTNode(node);
      } catch (_) {}
    }
    _dhtTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_closed || complete) return;
      try {
        task.requestPeersFromDHT();
      } catch (_) {}
    });
    if (streaming) {
      try {
        // Prepares the files for reading while downloading. Its own HTTP server
        // uses a fixed port, so a failure there is fine: we serve the bytes.
        await task.startStreaming();
      } catch (_) {}
    }
    model = m;
    if (paused) task.pause();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => notifyListeners());
    notifyListeners();
    return task;
  }

  /// Local path of [f] once it is fully downloaded (null before that).
  String? localPathIfComplete(dt.TorrentFileModel f) {
    if (!complete) return null;
    final path = p.joinAll([saveDir.path, ...f.path.split('/')]);
    return File(path).existsSync() ? path : null;
  }

  /// A URL (or local path) the player — or VMPP TV — can open for [f].
  Future<String> urlFor(dt.TorrentFileModel f) async {
    final local = localPathIfComplete(f);
    if (local != null) return local;
    if (!streaming) throw StateError('The download has not finished yet');
    return torrentMediaServer.streamUrl(
      '$key/${f.path}',
      f.name,
      f.length,
      (start, end) => _read(f, start, end),
    );
  }

  /// Bytes [start, end) of [f], read straight from the file on disk as soon as
  /// the pieces holding them are downloaded and verified. Unlike the library's
  /// own createStream (one stream per file; a new one closes the previous), any
  /// number of these can run at once - the player opens several requests
  /// (start, end of the file, seeks) to recognise the format.
  Stream<List<int>> _read(dt.TorrentFileModel f, int start, int end) async* {
    final task = _task!;
    final pieceLen = model!.pieceLength;
    String path() {
      for (final d in task.fileManager?.files ?? const []) {
        if (d.originalFileName == f.path || d.originalFileName == f.name) return d.filePath;
      }
      return p.joinAll([saveDir.path, ...f.path.split('/')]);
    }

    bool have(int piece) {
      if (complete) return true;
      try {
        return task.fileManager?.localHave(piece) ?? false;
      } catch (_) {
        return false;
      }
    }

    const chunk = 256 * 1024;
    var pos = start;
    var lastPriority = -1;
    RandomAccessFile? raf;
    try {
      while (pos < end && !_closed) {
        final piece = (f.offset + pos) ~/ pieceLen;
        if (!have(piece)) {
          if (piece != lastPriority) {
            lastPriority = piece;
            // Ask the downloader for exactly what the player is waiting for.
            try {
              task.pieceManager?.pieceSelector
                  .setPriorityPieces({for (var i = piece; i < piece + 8; i++) i});
            } catch (_) {}
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
          continue;
        }
        final pieceEnd = (piece + 1) * pieceLen - f.offset;
        var stop = pos + chunk;
        if (stop > pieceEnd) stop = pieceEnd;
        if (stop > end) stop = end;
        try {
          raf ??= await File(path()).open();
          await raf.setPosition(pos);
          final data = await raf.read(stop - pos);
          if (data.isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            continue;
          }
          pos += data.length;
          yield data;
        } on FileSystemException {
          await raf?.close();
          raf = null;
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    } finally {
      await raf?.close();
    }
  }

  void pause() {
    paused = true;
    _task?.pause();
    notifyListeners();
  }

  void resume() {
    paused = false;
    _task?.resume();
    notifyListeners();
  }

  /// Stops the torrent; with [deleteFiles] the downloaded data is removed.
  Future<void> close({bool deleteFiles = false}) async {
    _closed = true;
    _ticker?.cancel();
    _dhtTimer?.cancel();
    await _publicTrackers?.cancel();
    torrentMediaServer.removeStreams('$key/');
    try {
      await _meta?.stop();
    } catch (_) {}
    try {
      await _task?.stop();
      await _task?.dispose();
    } catch (_) {}
    if (deleteFiles) {
      try {
        await saveDir.delete(recursive: true);
      } catch (_) {}
    }
  }
}
