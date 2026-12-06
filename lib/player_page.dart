import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'cast.dart';
import 'l10n.dart';
import 'media_server.dart';
import 'media_utils.dart';
import 'settings.dart';
import 'settings_page.dart';
import 'tv/tv_client.dart';
import 'tv/tv_remote.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.settings,
    required this.sources,
    this.startIndex = 0,
    this.titles = const {},
    this.remember = true,
  });

  final AppSettings settings;
  final List<String> sources;
  final int startIndex;

  /// Display names for sources whose URL is not readable (e.g. torrent streams).
  final Map<String, String> titles;

  /// Save to recents and remember the position (off for temporary streams).
  final bool remember;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player player = Player(configuration: const PlayerConfiguration(title: 'VMPP'));
  late final VideoController controller = VideoController(player);
  final _subs = <StreamSubscription<dynamic>>[];
  final _caster = DlnaCaster();
  final _media = MediaServer();
  String? _externalSub;
  bool _externalSelected = false;
  Timer? _saveTimer;
  Timer? _sleepTimer;
  String? _current;
  BoxFit _fit = BoxFit.contain;
  double _subDelay = 0;
  double _audioDelay = 0;
  bool _shuffle = false;

  AppSettings get s => widget.settings;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _prop(String key, String value) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(key, value);
      } catch (_) {}
    }
  }

  Future<void> _init() async {
    // Auto-load subtitle files that sit next to the video (movie.srt, movie.he.srt...).
    await _prop('sub-auto', 'fuzzy');
    await _prop('audio-file-auto', 'fuzzy');
    await _prop('volume-max', '200');
    // Prefer Hebrew, then English subtitles / audio when the file has several.
    await _prop('slang', 'he,heb,iw,en,eng');
    if (s.subEncoding != 'auto') await _prop('sub-codepage', s.subEncoding);

    _subs.add(player.stream.playlist.listen((pl) {
      if (pl.medias.isEmpty || pl.index < 0 || pl.index >= pl.medias.length) return;
      final uri = pl.medias[pl.index].uri;
      if (uri == _current) return;
      _current = uri;
      _subDelay = 0;
      _externalSub = null;
      _externalSelected = false;
      if (widget.remember) {
        s.addRecent(uri);
        _resume(uri);
      }
      if (mounted) setState(() {});
    }));
    _subs.add(player.stream.error.listen((e) {
      if (!mounted || e.isEmpty) return;
      final hint = e.toLowerCase().contains('recognize') ? '\n${context.tr('bad_format_hint')}' : '';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${context.tr('error')}: $e$hint'), duration: const Duration(seconds: 8)));
    }));
    _subs.add(player.stream.completed.listen((done) {
      if (done && _current != null && widget.remember) {
        s.savePosition(_current!, Duration.zero);
      }
    }));

    await player.open(Playlist(
      widget.sources.map((e) => Media(e)).toList(),
      index: widget.startIndex.clamp(0, widget.sources.length - 1),
    ));
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveProgress());
  }

  Future<void> _resume(String uri) async {
    if (!s.autoResume) return;
    final pos = s.positionFor(uri);
    if (pos < const Duration(seconds: 10)) return;
    try {
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      return;
    }
    if (_current != uri) return;
    await player.seek(pos);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${context.tr('resumed_from')}${formatDuration(pos)}'),
      action: SnackBarAction(
          label: context.tr('from_start'), onPressed: () => player.seek(Duration.zero)),
    ));
  }

  void _saveProgress() {
    final uri = _current;
    if (uri == null || !widget.remember) return;
    final pos = player.state.position;
    final dur = player.state.duration;
    if (dur <= Duration.zero || pos <= Duration.zero) return;
    // Near the end → forget the position so it starts from the beginning next time.
    if (pos.inMilliseconds > dur.inMilliseconds * 0.95) {
      s.savePosition(uri, Duration.zero);
    } else {
      s.savePosition(uri, pos);
    }
  }

  @override
  void dispose() {
    _saveProgress();
    _saveTimer?.cancel();
    _sleepTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _caster.stop();
    _media.close();
    player.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ UI ----

  String _trackLabel(String id, String? title, String? language) {
    final parts = [title, language].whereType<String>().where((e) => e.isNotEmpty).toList();
    return parts.isEmpty ? '${context.tr('track')} $id' : parts.join(' • ');
  }

  bool _realTrack(String id) => id != 'auto' && id != 'no';

  Future<T?> _sheet<T>(Widget Function(BuildContext ctx) builder) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          child: builder(ctx),
        ),
      ),
    );
  }

  Widget _delayRow(BuildContext ctx, String label, double value, ValueChanged<double> onChange) {
    return ListTile(
      title: Text(ctx.tr(label)),
      subtitle: Text('${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)} s',
          textDirection: TextDirection.ltr),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(icon: const Icon(Icons.remove), onPressed: () => onChange(value - 0.1)),
        IconButton(icon: const Icon(Icons.restart_alt), onPressed: () => onChange(0)),
        IconButton(icon: const Icon(Icons.add), onPressed: () => onChange(value + 0.1)),
      ]),
    );
  }

  Future<void> _loadSubtitleFile() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = r?.files.single.path;
    if (path == null) return;
    _externalSub = path;
    _externalSelected = true;
    await player.setSubtitleTrack(SubtitleTrack.uri(path, title: displayName(path)));
  }

  void _showSubtitles() {
    _sheet<void>((ctx) => StatefulBuilder(builder: (ctx, setSheet) {
          final tracks = player.state.tracks.subtitle.where((t) => _realTrack(t.id)).toList();
          final current = player.state.track.subtitle.id;
          return ListView(shrinkWrap: true, children: [
            ListTile(
              leading: const Icon(Icons.file_open),
              title: Text(ctx.tr('load_sub_file')),
              onTap: () async {
                Navigator.pop(ctx);
                await _loadSubtitleFile();
              },
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(ctx.tr('embedded_subs'),
                  style: TextStyle(color: Theme.of(ctx).colorScheme.primary)),
            ),
            ListTile(
              leading: Icon(current == 'no' ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(ctx.tr('off')),
              onTap: () async {
                _externalSelected = false;
                await player.setSubtitleTrack(SubtitleTrack.no());
                setSheet(() {});
              },
            ),
            if (tracks.isEmpty)
              ListTile(dense: true, title: Text(ctx.tr('no_embedded_subs'))),
            for (final t in tracks)
              ListTile(
                leading: Icon(
                    current == t.id ? Icons.radio_button_checked : Icons.radio_button_off),
                title: Text(_trackLabel(t.id, t.title, t.language)),
                onTap: () async {
                  _externalSelected = false;
                  await player.setSubtitleTrack(t);
                  setSheet(() {});
                },
              ),
            const Divider(),
            _delayRow(ctx, 'sub_delay', _subDelay, (v) {
              _subDelay = double.parse(v.toStringAsFixed(1));
              _prop('sub-delay', _subDelay.toString());
              setSheet(() {});
            }),
            ExpansionTile(
              leading: const Icon(Icons.format_paint),
              title: Text(ctx.tr('sub_style')),
              children: [SubtitleStyleEditor(settings: s)],
            ),
          ]);
        }));
  }

  void _showAudio() {
    _sheet<void>((ctx) => StatefulBuilder(builder: (ctx, setSheet) {
          final tracks = player.state.tracks.audio.where((t) => _realTrack(t.id)).toList();
          final current = player.state.track.audio.id;
          return ListView(shrinkWrap: true, children: [
            for (final t in tracks)
              ListTile(
                leading: Icon(
                    current == t.id ? Icons.radio_button_checked : Icons.radio_button_off),
                title: Text(_trackLabel(t.id, t.title, t.language)),
                onTap: () async {
                  await player.setAudioTrack(t);
                  setSheet(() {});
                },
              ),
            const Divider(),
            _delayRow(ctx, 'audio_delay', _audioDelay, (v) {
              _audioDelay = double.parse(v.toStringAsFixed(1));
              _prop('audio-delay', _audioDelay.toString());
              setSheet(() {});
            }),
            ListTile(
              title: Text(ctx.tr('volume')),
              subtitle: Slider(
                value: player.state.volume.clamp(0, 200).toDouble(),
                min: 0,
                max: 200,
                divisions: 40,
                label: '${player.state.volume.round()}%',
                onChanged: (v) async {
                  await player.setVolume(v);
                  setSheet(() {});
                },
              ),
            ),
          ]);
        }));
  }

  void _showSpeed() {
    const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];
    _sheet<void>((ctx) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(ctx.tr('speed'), style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final sp in speeds)
                ChoiceChip(
                  label: Text('${sp}x'),
                  selected: player.state.rate == sp,
                  onSelected: (_) {
                    player.setRate(sp);
                    Navigator.pop(ctx);
                  },
                ),
            ]),
          ]),
        ));
  }

  void _showFit() {
    final options = {
      BoxFit.contain: 'fit_contain',
      BoxFit.cover: 'fit_cover',
      BoxFit.fill: 'fit_fill',
    };
    _sheet<void>((ctx) => ListView(shrinkWrap: true, children: [
          for (final e in options.entries)
            ListTile(
              leading: Icon(_fit == e.key ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(ctx.tr(e.value)),
              onTap: () {
                setState(() => _fit = e.key);
                Navigator.pop(ctx);
              },
            ),
        ]));
  }

  void _showSleep() {
    _sheet<void>((ctx) => ListView(shrinkWrap: true, children: [
          ListTile(
            leading: const Icon(Icons.timer_off),
            title: Text(ctx.tr('off')),
            onTap: () {
              _sleepTimer?.cancel();
              Navigator.pop(ctx);
            },
          ),
          for (final m in [15, 30, 45, 60, 90, 120])
            ListTile(
              leading: const Icon(Icons.bedtime),
              title: Text('$m ${ctx.tr('minutes')}'),
              onTap: () {
                _sleepTimer?.cancel();
                _sleepTimer = Timer(Duration(minutes: m), () => player.pause());
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('${context.tr('sleep_set')} $m ${context.tr('minutes')}')));
              },
            ),
        ]));
  }

  void _showPlaylist() {
    _sheet<void>((ctx) => StatefulBuilder(builder: (ctx, setSheet) {
          final pl = player.state.playlist;
          final mode = player.state.playlistMode;
          final shuffle = _shuffle;
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              FilterChip(
                avatar: Icon(mode == PlaylistMode.single ? Icons.repeat_one : Icons.repeat),
                label: Text(ctx.tr('repeat')),
                selected: mode != PlaylistMode.none,
                onSelected: (_) async {
                  final next = mode == PlaylistMode.none
                      ? PlaylistMode.loop
                      : mode == PlaylistMode.loop
                          ? PlaylistMode.single
                          : PlaylistMode.none;
                  await player.setPlaylistMode(next);
                  setSheet(() {});
                },
              ),
              const SizedBox(width: 12),
              FilterChip(
                avatar: const Icon(Icons.shuffle),
                label: Text(ctx.tr('shuffle')),
                selected: shuffle,
                onSelected: (v) async {
                  await player.setShuffle(v);
                  _shuffle = v;
                  setSheet(() {});
                },
              ),
            ]),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: pl.medias.length,
                itemBuilder: (_, i) => ListTile(
                  selected: i == pl.index,
                  leading: Icon(i == pl.index ? Icons.play_arrow : Icons.music_video),
                  title: Text(_titleOf(pl.medias[i].uri)),
                  onTap: () {
                    player.jump(i);
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ),
          ]);
        }));
  }

  // -------------------------------------------------------------- Casting ----

  void _showCast() {
    _sheet<void>((ctx) => ListView(shrinkWrap: true, children: [
          ListTile(
            leading: const Icon(Icons.connected_tv),
            title: Text(ctx.tr('vmpp_tv')),
            subtitle: Text(ctx.tr('vmpp_tv_sub')),
            onTap: () {
              Navigator.pop(ctx);
              _castVmppTv();
            },
          ),
          ListTile(
            leading: const Icon(Icons.tv),
            title: Text(ctx.tr('cast_dlna')),
            subtitle: Text(ctx.tr('cast_dlna_sub')),
            onTap: () {
              Navigator.pop(ctx);
              _castDlna();
            },
          ),
          ListTile(
            leading: const Icon(Icons.cast),
            title: Text(ctx.tr('cast_mirror')),
            subtitle: Text(ctx.tr('cast_mirror_sub')),
            onTap: () async {
              Navigator.pop(ctx);
              if (!await SystemCast.openScreenMirroring()) {
                _info(context.tr('mirror_help_title'), context.tr('mirror_help'));
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.bluetooth_audio),
            title: Text(ctx.tr('cast_bt')),
            subtitle: Text(ctx.tr('cast_bt_sub')),
            onTap: () async {
              Navigator.pop(ctx);
              if (!await SystemCast.openBluetooth()) {
                _info(context.tr('cast_bt'), context.tr('bt_help'));
              }
            },
          ),
        ]));
  }

  void _info(String title, String body) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('close')))],
      ),
    );
  }

  String _titleOf(String uri) => widget.titles[uri] ?? displayName(uri);

  Future<String> _getProp(String key) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        return await platform.getProperty(key);
      } catch (_) {}
    }
    return '';
  }

  /// The subtitles actually on screen, in a form VMPP TV can reproduce:
  /// a file (served over the LAN) or the id of a track inside the video.
  /// Asks mpv directly, so automatic choices and subtitle files loaded
  /// next to the video are carried over too.
  Future<({String? url, String? id, String? title, String? language, bool off})>
      _activeSubtitle() async {
    if (_externalSelected && _externalSub != null) {
      return (url: await _media.urlFor(_externalSub!), id: null, title: null, language: null, off: false);
    }
    final cur = player.state.track.subtitle;
    var id = cur.id;
    if (!_realTrack(id)) {
      final sid = (await _getProp('sid')).trim();
      if (sid.isEmpty || sid == 'no' || sid == 'auto') {
        return (url: null, id: null, title: null, language: null, off: id == 'no' || sid == 'no');
      }
      id = sid;
    }
    if (await _getProp('current-tracks/sub/external') == 'yes') {
      final file = await _getProp('current-tracks/sub/external-filename');
      if (file.isNotEmpty) {
        final url = isNetwork(file) ? file : await _media.urlFor(file);
        return (url: url, id: null, title: null, language: null, off: false);
      }
    }
    final track = player.state.tracks.subtitle.where((t) => t.id == id).firstOrNull;
    return (url: null, id: id, title: track?.title, language: track?.language, off: false);
  }

  Future<void> _castVmppTv() async {
    final device = await showDialog<TvDevice>(
      context: context,
      builder: (_) => const TvPickerDialog(),
    );
    final src = _current;
    if (device == null || src == null || !mounted) return;
    final client = TvClient(device);
    try {
      final url = await _media.lanUrlFor(src);
      // Send exactly the subtitles shown on the phone.
      final sub = await _activeSubtitle();
      await player.pause();
      await client.play(
        url: url,
        title: _titleOf(src),
        position: player.state.position,
        subtitleUrl: sub.url,
        subtitleId: sub.id,
        subtitleTitle: sub.title,
        subtitleLanguage: sub.language,
        subtitleOff: sub.off,
        subtitleDelay: _subDelay,
        subtitleStyle: s.subtitleStyleJson(),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${context.tr('cast_failed')}: $e')));
      }
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TvRemoteDialog(client: client, title: _titleOf(src)),
    );
  }

  Future<void> _castDlna() async {
    final device = await showDialog<DlnaDevice>(
      context: context,
      builder: (ctx) => const _DlnaPicker(),
    );
    final src = _current;
    if (device == null || src == null || !mounted) return;
    try {
      await player.pause();
      await _caster.cast(device, src, startAt: player.state.position);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${context.tr('cast_failed')}: $e')));
      }
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.tv, size: 40),
        title: Text('${ctx.tr('casting_to')} ${device.name}'),
        content: Text(_titleOf(src)),
        actions: [
          IconButton(
              tooltip: ctx.tr('play'),
              icon: const Icon(Icons.play_arrow),
              onPressed: () => _caster.play().catchError((_) {})),
          IconButton(
              tooltip: ctx.tr('pause'),
              icon: const Icon(Icons.pause),
              onPressed: () => _caster.pause().catchError((_) {})),
          FilledButton.icon(
            icon: const Icon(Icons.stop),
            label: Text(ctx.tr('stop')),
            onPressed: () {
              _caster.stop();
              Navigator.pop(ctx);
            },
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ seeking ----

  /// Jumps backward (negative) or forward (positive) by [seconds].
  Future<void> _seekBy(int seconds) async {
    final dur = player.state.duration;
    var target = player.state.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (dur > Duration.zero && target > dur) target = dur;
    await player.seek(target);
  }

  /// Player controls with rewind / fast-forward buttons, double-tap seeking
  /// on touch screens and the arrow keys on desktop.
  Widget _withSeekControls(Widget video) {
    final mobile = MaterialVideoControlsThemeData(
      seekOnDoubleTap: true,
      seekGesture: true,
      primaryButtonBar: [
        const Spacer(flex: 2),
        MaterialCustomButton(
          iconSize: 40,
          icon: const Icon(Icons.replay_10),
          onPressed: () => _seekBy(-10),
        ),
        const Spacer(),
        const MaterialPlayOrPauseButton(iconSize: 56),
        const Spacer(),
        MaterialCustomButton(
          iconSize: 40,
          icon: const Icon(Icons.forward_10),
          onPressed: () => _seekBy(10),
        ),
        const Spacer(flex: 2),
      ],
    );
    final desktop = MaterialDesktopVideoControlsThemeData(
      bottomButtonBar: [
        const MaterialDesktopSkipPreviousButton(),
        MaterialDesktopCustomButton(
          icon: const Icon(Icons.replay_10),
          onPressed: () => _seekBy(-10),
        ),
        const MaterialDesktopPlayOrPauseButton(),
        MaterialDesktopCustomButton(
          icon: const Icon(Icons.forward_10),
          onPressed: () => _seekBy(10),
        ),
        const MaterialDesktopSkipNextButton(),
        const MaterialDesktopVolumeButton(),
        const MaterialDesktopPositionIndicator(),
        const Spacer(),
        const MaterialDesktopFullscreenButton(),
      ],
    );
    return MaterialVideoControlsTheme(
      normal: mobile,
      fullscreen: mobile,
      child: MaterialDesktopVideoControlsTheme(
        normal: desktop,
        fullscreen: desktop,
        child: video,
      ),
    );
  }

  // ---------------------------------------------------------------- build ----

  @override
  Widget build(BuildContext context) {
    final title = _current == null ? 'VMPP' : _titleOf(_current!);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              tooltip: context.tr('subtitles'),
              icon: const Icon(Icons.subtitles),
              onPressed: _showSubtitles),
          IconButton(
              tooltip: context.tr('audio_track'),
              icon: const Icon(Icons.audiotrack),
              onPressed: _showAudio),
          IconButton(
              tooltip: context.tr('cast'), icon: const Icon(Icons.cast), onPressed: _showCast),
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'playlist':
                  _showPlaylist();
                case 'speed':
                  _showSpeed();
                case 'fit':
                  _showFit();
                case 'sleep':
                  _showSleep();
                case 'settings':
                  Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => SettingsPage(settings: s)));
              }
            },
            itemBuilder: (ctx) => [
              _menu(ctx, 'playlist', Icons.queue_music),
              _menu(ctx, 'speed', Icons.speed),
              _menu(ctx, 'fit', Icons.aspect_ratio),
              _menu(ctx, 'sleep', Icons.bedtime),
              _menu(ctx, 'settings', Icons.settings),
            ],
          ),
        ],
      ),
      body: Stack(children: [
        Positioned.fill(
          child: ListenableBuilder(
            listenable: s,
            builder: (context, _) => _withSeekControls(Video(
              controller: controller,
              fit: _fit,
              subtitleViewConfiguration: SubtitleViewConfiguration(
                style: s.subtitleTextStyle(),
                textAlign: TextAlign.center,
                padding: EdgeInsets.fromLTRB(16, 16, 16, s.subBottom),
              ),
            )),
          ),
        ),
        // Music mode: show a cover when the file has no video stream.
        Positioned.fill(
          child: IgnorePointer(
            child: StreamBuilder<Tracks>(
              stream: player.stream.tracks,
              initialData: player.state.tracks,
              builder: (context, snap) {
                final t = snap.data;
                final hasVideo = t != null &&
                    t.video.any((v) => _realTrack(v.id));
                final hasAudio = t != null && t.audio.any((a) => _realTrack(a.id));
                if (hasVideo || !hasAudio) return const SizedBox.shrink();
                return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.music_note,
                        size: 140, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(title,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge),
                    ),
                  ]),
                );
              },
            ),
          ),
        ),
      ]),
    );
  }

  PopupMenuItem<String> _menu(BuildContext ctx, String key, IconData icon) => PopupMenuItem(
        value: key,
        child: ListTile(
            leading: Icon(icon), title: Text(ctx.tr(key)), contentPadding: EdgeInsets.zero),
      );
}

class _DlnaPicker extends StatefulWidget {
  const _DlnaPicker();

  @override
  State<_DlnaPicker> createState() => _DlnaPickerState();
}

class _DlnaPickerState extends State<_DlnaPicker> {
  late Future<List<DlnaDevice>> _future = DlnaCaster.discover();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('cast_dlna')),
      content: SizedBox(
        width: 360,
        child: FutureBuilder<List<DlnaDevice>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(context.tr('searching_tv')),
              ]);
            }
            final devices = snap.data ?? const <DlnaDevice>[];
            if (devices.isEmpty) return Text(context.tr('no_tv'));
            return ListView(shrinkWrap: true, children: [
              for (final d in devices)
                ListTile(
                  leading: const Icon(Icons.tv),
                  title: Text(d.name),
                  subtitle: Text(d.controlUrl.host, textDirection: TextDirection.ltr),
                  onTap: () => Navigator.pop(context, d),
                ),
            ]);
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() => _future = DlnaCaster.discover()),
          child: Text(context.tr('search_again')),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
      ],
    );
  }
}
