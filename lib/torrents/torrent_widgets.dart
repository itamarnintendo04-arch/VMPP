import 'package:dtorrent_task_v2/dtorrent_task_v2.dart' as dt;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n.dart';
import '../media_utils.dart';
import '../player_page.dart';
import '../settings.dart';
import '../tv/tv_remote.dart';
import 'torrent_session.dart';

/// Asks for a magnet link or a .torrent file. Returns the source or null.
Future<String?> showTorrentInputDialog(BuildContext context) async {
  final ctrl = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.bolt, size: 36),
      title: Text(ctx.tr('torrent')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctrl,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: ctx.tr('magnet_label'),
              hintText: 'magnet:?xt=urn:btih:...',
              suffixIcon: IconButton(
                tooltip: ctx.tr('paste'),
                icon: const Icon(Icons.content_paste),
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  if (data?.text != null) ctrl.text = data!.text!.trim();
                },
              ),
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.upload_file),
            label: Text(ctx.tr('torrent_file')),
            onPressed: () async {
              final r = await FilePicker.platform.pickFiles(type: FileType.any);
              final path = r?.files.single.path;
              if (path != null && ctx.mounted) Navigator.pop(ctx, path);
            },
          ),
          const SizedBox(height: 12),
          Text(ctx.tr('torrent_legal'),
              style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(ctx.tr('ok'))),
      ],
    ),
  );
  final src = result?.trim() ?? '';
  if (src.isEmpty || !context.mounted) return null;
  if (!isTorrentSource(src)) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.tr('torrent_invalid'))));
    return null;
  }
  return src;
}

/// Plays a torrent file on this device.
Future<void> playTorrentFile(BuildContext context, AppSettings settings, TorrentSession session,
    dt.TorrentFileModel f) async {
  try {
    final url = await session.urlFor(f);
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(
        settings: settings,
        sources: [url],
        titles: {url: f.name},
        remember: false,
      ),
    ));
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${context.tr('error')}: $e')));
    }
  }
}

/// Sends a torrent file straight to VMPP TV (keeps downloading on this device).
Future<void> castTorrentFile(
    BuildContext context, TorrentSession session, dt.TorrentFileModel f) async {
  try {
    final url = await session.urlFor(f);
    if (!context.mounted) return;
    await castToVmppTv(context, source: url, title: f.name, media: torrentMediaServer);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${context.tr('cast_failed')}: $e')));
    }
  }
}

/// Status card + list of media files with Watch / VMPP TV buttons.
class TorrentSessionView extends StatelessWidget {
  const TorrentSessionView({super.key, required this.session, required this.settings, this.hint});
  final TorrentSession session;
  final AppSettings settings;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (session.error != null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('${context.tr('error')}: ${session.error}', textAlign: TextAlign.center),
            ),
          );
        }
        final media = session.mediaFiles;
        // VMPP Torrents: files become playable only once fully downloaded.
        final canPlay = session.streaming || session.complete;
        return ListView(padding: const EdgeInsets.all(16), children: [
          TorrentStatusCard(session: session),
          if (hint != null) ...[
            const SizedBox(height: 8),
            Text(hint!, style: TextStyle(color: cs.onSurfaceVariant)),
          ],
          const SizedBox(height: 16),
          if (session.ready) ...[
            Text(context.tr('torrent_files'), style: Theme.of(context).textTheme.titleLarge),
            if (!canPlay)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(context.tr('wait_download'),
                    style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            const SizedBox(height: 8),
            for (final f in media)
              Card(
                child: ListTile(
                  leading:
                      Icon(isAudioFile(f.name) ? Icons.music_note : Icons.movie, color: cs.primary),
                  title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(formatBytes(f.length)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: context.tr('vmpp_tv'),
                      icon: const Icon(Icons.connected_tv),
                      onPressed: canPlay ? () => castTorrentFile(context, session, f) : null,
                    ),
                    IconButton.filled(
                      tooltip: context.tr('play'),
                      icon: const Icon(Icons.play_arrow),
                      onPressed:
                          canPlay ? () => playTorrentFile(context, settings, session, f) : null,
                    ),
                  ]),
                  onTap: canPlay ? () => playTorrentFile(context, settings, session, f) : null,
                ),
              ),
            if (media.isEmpty) Text(context.tr('torrent_no_media')),
          ],
        ]);
      },
    );
  }
}

/// Progress, speeds and peers of a torrent.
class TorrentStatusCard extends StatelessWidget {
  const TorrentStatusCard({super.key, required this.session, this.compact = false});
  final TorrentSession session;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final label = !s.ready
        ? context.tr('torrent_metadata')
        : s.complete
            ? context.tr('torrent_done')
            : s.paused
                ? context.tr('torrent_paused')
                : '${(s.progress * 100).toStringAsFixed(1)}%';
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (!compact)
        Row(children: [
          Icon(s.complete ? Icons.check_circle : Icons.downloading),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: Theme.of(context).textTheme.titleMedium)),
        ]),
      if (!compact) const SizedBox(height: 12),
      LinearProgressIndicator(
        value: s.ready ? s.progress : (s.metaProgress > 0 ? s.metaProgress.clamp(0.0, 1.0) : null),
        minHeight: 6,
      ),
      const SizedBox(height: 8),
      if (s.ready)
        Wrap(spacing: 16, runSpacing: 4, children: [
          if (compact) Text(label),
          _stat(Icons.south, '${formatBytes(s.downloadSpeed)}/s'),
          _stat(Icons.north, '${formatBytes(s.uploadSpeed)}/s'),
          _stat(Icons.people, '${s.peers} (${s.seeds} seeds)'),
          _stat(Icons.save_alt, '${formatBytes(s.downloaded)} / ${formatBytes(s.totalSize)}'),
        ])
      else if (compact)
        Text(label),
    ]);
    if (compact) return body;
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: body));
  }

  Widget _stat(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16),
        const SizedBox(width: 4),
        Text(text, textDirection: TextDirection.ltr),
      ]);
}
