import 'package:flutter/material.dart';

import '../l10n.dart';
import '../settings.dart';
import '../settings_page.dart';
import 'torrent_manager.dart';
import 'torrent_session.dart';
import 'torrent_widgets.dart';

/// Home screen of the VMPP Torrents app.
class TorrentsHomePage extends StatefulWidget {
  const TorrentsHomePage({super.key, required this.settings});
  final AppSettings settings;

  @override
  State<TorrentsHomePage> createState() => _TorrentsHomePageState();
}

class _TorrentsHomePageState extends State<TorrentsHomePage> {
  late final TorrentManager manager = TorrentManager(widget.settings);

  @override
  void initState() {
    super.initState();
    manager.load();
  }

  Future<void> _add() async {
    final src = await showTorrentInputDialog(context);
    if (src == null) return;
    try {
      final session = await manager.add(src);
      if (mounted) _openDetails(session);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${context.tr('error')}: $e')));
      }
    }
  }

  void _openDetails(TorrentSession s) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _TorrentDetailsPage(session: s, settings: widget.settings),
    ));
  }

  /// Watch / cast: one media file → straight away, several → details page.
  void _quick(TorrentSession s, {required bool tv}) {
    final media = s.mediaFiles;
    if (media.length != 1) {
      _openDetails(s);
      return;
    }
    if (tv) {
      castTorrentFile(context, s, media.first);
    } else {
      playTorrentFile(context, widget.settings, s, media.first);
    }
  }

  Future<void> _delete(TorrentSession s) async {
    var deleteFiles = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(ctx.tr('delete_confirm')),
          content: CheckboxListTile(
            value: deleteFiles,
            onChanged: (v) => set(() => deleteFiles = v ?? false),
            title: Text(ctx.tr('delete_files')),
            contentPadding: EdgeInsets.zero,
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('delete'))),
          ],
        ),
      ),
    );
    if (ok == true) await manager.remove(s, deleteFiles: deleteFiles);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Icon(Icons.bolt, color: cs.primary, size: 30),
          const SizedBox(width: 6),
          const Text('VMPP Torrents', style: TextStyle(fontWeight: FontWeight.w900)),
        ]),
        actions: [
          IconButton(
            tooltip: context.tr('settings'),
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SettingsPage(settings: widget.settings))),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: Text(context.tr('add_torrent')),
      ),
      body: ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          if (manager.sessions.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.bolt, size: 96, color: cs.primary),
                  const SizedBox(height: 16),
                  Text(context.tr('torrents_empty'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(context.tr('torrents_bg_note'),
                      textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                ]),
              ),
            );
          }
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
            for (final s in manager.sessions)
              ListenableBuilder(
                listenable: s,
                builder: (context, _) => Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _openDetails(s),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text(s.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium),
                          ),
                          PopupMenuButton<String>(
                            onSelected: (v) {
                              if (v == 'pause') s.pause();
                              if (v == 'resume') s.resume();
                              if (v == 'delete') _delete(s);
                            },
                            itemBuilder: (ctx) => [
                              if (s.paused)
                                PopupMenuItem(value: 'resume', child: Text(ctx.tr('resume_dl')))
                              else
                                PopupMenuItem(value: 'pause', child: Text(ctx.tr('pause_dl'))),
                              PopupMenuItem(value: 'delete', child: Text(ctx.tr('delete'))),
                            ],
                          ),
                        ]),
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: s.error != null
                              ? Text('${context.tr('error')}: ${s.error}',
                                  style: TextStyle(color: cs.error))
                              : TorrentStatusCard(session: s, compact: true),
                        ),
                        if (s.ready && s.mediaFiles.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          // Watching is available once the download is complete.
                          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                            FilledButton.icon(
                              icon: const Icon(Icons.play_arrow),
                              label: Text(context.tr('watch')),
                              onPressed: s.complete ? () => _quick(s, tv: false) : null,
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.connected_tv),
                              label: const Text('VMPP TV'),
                              onPressed: s.complete ? () => _quick(s, tv: true) : null,
                            ),
                            if (!s.complete)
                              Text(context.tr('wait_download_short'),
                                  style: TextStyle(color: cs.onSurfaceVariant)),
                          ]),
                        ],
                      ]),
                    ),
                  ),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

class _TorrentDetailsPage extends StatelessWidget {
  const _TorrentDetailsPage({required this.session, required this.settings});
  final TorrentSession session;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: session,
          builder: (context, _) =>
              Text(session.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
      body: TorrentSessionView(
        session: session,
        settings: settings,
        hint: '${context.tr('saved_to')} ${session.saveDir.path}',
      ),
    );
  }
}
