import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'l10n.dart';
import 'media_utils.dart';
import 'player_page.dart';
import 'settings.dart';
import 'settings_page.dart';
import 'torrent_page.dart';
import 'torrents/torrent_widgets.dart';
import 'tv/tv_receiver_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.settings});
  final AppSettings settings;

  bool get _isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  void _play(BuildContext context, List<String> sources, [int index = 0]) {
    if (sources.length == 1 && isTorrentSource(sources.first)) {
      _openTorrent(context, sources.first);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(settings: settings, sources: sources, startIndex: index),
    ));
  }

  /// Opens a recent item. On iPhone/iPad the app's folder moves when a new
  /// version is installed and temporary copies get cleaned up, so a saved
  /// path can stop working: find the file at its new place, or explain.
  Future<void> _openRecent(BuildContext context, String uri) async {
    if (isNetwork(uri) || isTorrentSource(uri) || File(uri).existsSync()) {
      _play(context, [uri]);
      return;
    }
    final moved = await _relocate(uri);
    if (!context.mounted) return;
    if (moved != null) {
      settings.savePosition(moved, settings.positionFor(uri));
      settings.removeRecent(uri);
      _play(context, [moved]);
      return;
    }
    final again = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.file_open_outlined, size: 36),
        title: Text(ctx.tr('file_gone_title')),
        content: Text(ctx.tr('file_gone_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('open_files'))),
        ],
      ),
    );
    if (!context.mounted) return;
    settings.removeRecent(uri);
    if (again == true) await _pickFiles(context);
  }

  /// Same file under the app's current container folder (iOS), if it exists.
  static Future<String?> _relocate(String path) async {
    final m = RegExp(r'/Containers/Data/Application/[0-9A-Fa-f-]+/(.+)$').firstMatch(path);
    if (m == null) return null;
    try {
      final home = (await getApplicationDocumentsDirectory()).parent.path;
      final candidate = p.join(home, m.group(1)!);
      return File(candidate).existsSync() ? candidate : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickFiles(BuildContext context) async {
    final r = await FilePicker.platform.pickFiles(allowMultiple: true, type: FileType.any);
    if (r == null) return;
    final paths = r.files.map((f) => f.path).whereType<String>().toList();
    if (paths.isNotEmpty && context.mounted) _play(context, paths);
  }

  void _openTorrent(BuildContext context, String source) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TorrentPage(settings: settings, source: source),
    ));
  }

  Future<void> _torrentDialog(BuildContext context) async {
    final src = await showTorrentInputDialog(context);
    if (src != null && context.mounted) _openTorrent(context, src);
  }

  Future<void> _pickFolder(BuildContext context) async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null) return;
    final files = Directory(dir)
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .map((f) => f.path)
        .where(isMediaFile)
        .toList()
      ..sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
    if (files.isNotEmpty && context.mounted) _play(context, files);
  }

  Future<void> _openUrl(BuildContext context) async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('open_url')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textDirection: TextDirection.ltr,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(hintText: ctx.tr('url_hint')),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(ctx.tr('play'))),
        ],
      ),
    );
    if (url != null && url.trim().isNotEmpty && context.mounted) _play(context, [url.trim()]);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Icon(Icons.play_circle_fill, color: cs.primary, size: 30),
          const SizedBox(width: 8),
          const Text('VMPP', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2)),
        ]),
        actions: [
          IconButton(
            tooltip: context.tr('settings'),
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => SettingsPage(settings: settings))),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final recents = settings.recents;
          return CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('Video And Music Player Premium',
                      style: Theme.of(context).textTheme.titleMedium),
                  Text(context.tr('tagline'),
                      style: TextStyle(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 16),
                  Wrap(spacing: 12, runSpacing: 12, children: [
                    _BigButton(
                      icon: Icons.video_library,
                      label: context.tr('open_files'),
                      onTap: () => _pickFiles(context),
                    ),
                    if (_isDesktop)
                      _BigButton(
                        icon: Icons.folder_open,
                        label: context.tr('open_folder'),
                        onTap: () => _pickFolder(context),
                      ),
                    _BigButton(
                      icon: Icons.link,
                      label: context.tr('open_url'),
                      onTap: () => _openUrl(context),
                    ),
                    _BigButton(
                      icon: Icons.bolt,
                      label: context.tr('torrent'),
                      onTap: () => _torrentDialog(context),
                    ),
                    _BigButton(
                      icon: Icons.connected_tv,
                      label: context.tr('tv_mode'),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => TvReceiverPage(settings: settings))),
                    ),
                  ]),
                  const SizedBox(height: 24),
                  Row(children: [
                    Expanded(
                        child: Text(context.tr('recent'),
                            style: Theme.of(context).textTheme.titleLarge)),
                    if (recents.isNotEmpty)
                      TextButton(
                          onPressed: settings.clearRecents, child: Text(context.tr('clear'))),
                  ]),
                ]),
              ),
            ),
            if (recents.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(context.tr('no_recent'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant)),
                ),
              )
            else
              SliverList.builder(
                itemCount: recents.length,
                itemBuilder: (context, i) {
                  final uri = recents[i];
                  final pos = settings.positionFor(uri);
                  return Dismissible(
                    key: ValueKey(uri),
                    onDismissed: (_) => settings.removeRecent(uri),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: cs.primaryContainer,
                        child: Icon(
                          isTorrentSource(uri)
                              ? Icons.bolt
                              : isNetwork(uri)
                                  ? Icons.wifi
                              : isAudioFile(uri)
                                  ? Icons.music_note
                                  : Icons.movie,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                      title: Text(displayName(uri), maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        pos > Duration.zero ? '${formatDuration(pos)} • $uri' : uri,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                      ),
                      onTap: () => _openRecent(context, uri),
                    ),
                  );
                },
              ),
          ]);
        },
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 170,
      height: 110,
      child: Material(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 36, color: cs.onPrimaryContainer),
              const SizedBox(height: 8),
              Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}
