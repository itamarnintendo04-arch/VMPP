// End-to-end check that VMPP Torrents really downloads (needs internet).
// Run with TEST_TORRENT=/path/to/file.torrent; skipped otherwise.
@Timeout(Duration(minutes: 15))
library;

import 'dart:async';
import 'dart:io';

import 'package:dtorrent_task_v2/dtorrent_task_v2.dart' as dt;
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:vmpp/torrents/torrent_session.dart';

Future<void> _downloadSome(String source, String label) async {
  final dir = await Directory.systemTemp.createTemp('vmpp_$label');
  final s = TorrentSession(source: source, saveDir: dir, streaming: false);
  unawaited(s.start());
  final sw = Stopwatch()..start();
  try {
    while (sw.elapsed < const Duration(minutes: 4)) {
      await Future<void>.delayed(const Duration(seconds: 5));
      // ignore: avoid_print
      print('[$label ${sw.elapsed.inSeconds}s] ready=${s.ready} meta=${s.metaProgress} '
          'progress=${(s.progress * 100).toStringAsFixed(2)}% '
          'downloaded=${formatBytes(s.downloaded)} peers=${s.peers} '
          'speed=${formatBytes(s.downloadSpeed)}/s error=${s.error}');
      expect(s.error, isNull);
      if (s.downloaded > 3 * 1024 * 1024) return; // it really downloads
    }
    fail('$label: nothing downloaded in 4 minutes');
  } finally {
    await s.close(deleteFiles: true);
  }
}

void main() {
  Logger.root.level = Level.WARNING;
  // ignore: avoid_print
  Logger.root.onRecord.listen((r) => print('LOG ${r.loggerName} ${r.level.name}: ${r.message} ${r.error ?? ''}'));
  final torrent = Platform.environment['TEST_TORRENT'];

  test('downloads from a .torrent file', () async {
    await _downloadSome(torrent!, 'file');
  }, skip: torrent == null);

  test('downloads from a magnet link', () async {
    final m = await dt.TorrentModel.parse(torrent!);
    final trackers = m.announces.map((u) => '&tr=${Uri.encodeComponent('$u')}').join();
    await _downloadSome('magnet:?xt=urn:btih:${m.infoHash}&dn=test$trackers', 'magnet');
  }, skip: torrent == null);
}
