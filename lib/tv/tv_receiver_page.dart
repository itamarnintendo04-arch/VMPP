import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../cast.dart';
import '../l10n.dart';
import '../media_server.dart';
import '../media_utils.dart';
import '../settings.dart';
import 'tv_client.dart';

/// VMPP TV: runs on the TV (or any computer connected to one) and plays
/// whatever a phone running VMPP sends to it over the local network.
class TvReceiverPage extends StatefulWidget {
  const TvReceiverPage({super.key, required this.settings, this.standalone = false});
  final AppSettings settings;

  /// True when this is the home screen of the VMPP TV app.
  final bool standalone;

  @override
  State<TvReceiverPage> createState() => _TvReceiverPageState();
}

class _TvReceiverPageState extends State<TvReceiverPage> {
  late final Player player = Player(configuration: const PlayerConfiguration(title: 'VMPP TV'));
  late final VideoController controller = VideoController(player);
  final _focus = FocusNode();
  HttpServer? _server;
  RawDatagramSocket? _udp;
  String _name = 'VMPP TV';
  String _address = '';
  String _title = '';
  bool _active = false;
  bool _overlay = false;
  double _subDelay = 0;

  /// Subtitle style sent by the phone (null = use this device's settings).
  Map<String, dynamic>? _phoneStyle;
  Timer? _overlayTimer;
  String? _notice;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _prop(String key, String value) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(key, value);
      } catch (_) {}
    }
  }

  Future<void> _start() async {
    await _prop('slang', 'he,heb,iw,en,eng');
    if (widget.settings.tvSoftwareDecode) await _prop('hwdec', 'no');
    if (widget.settings.subEncoding != 'auto') {
      await _prop('sub-codepage', widget.settings.subEncoding);
    }
    try {
      _name = 'VMPP TV (${Platform.localHostname})';
    } catch (_) {}
    await SystemCast.acquireMulticast();
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, tvHttpPort);
    } catch (_) {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server!.listen(_handle);
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, tvDiscoveryPort);
      _udp!.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = _udp!.receive();
        if (dg == null) return;
        if (utf8.decode(dg.data, allowMalformed: true).trim() == tvDiscoverMessage) {
          _udp!.send(utf8.encode('$tvReplyPrefix|$_name|${_server!.port}'), dg.address, dg.port);
        }
      });
    } catch (_) {
      // Discovery port busy: phones can still connect by IP.
    }
    final ip = await MediaServer.localIp();
    if (mounted) setState(() => _address = '$ip:${_server!.port}');
  }

  @override
  void dispose() {
    _overlayTimer?.cancel();
    _noticeTimer?.cancel();
    _server?.close(force: true);
    _udp?.close();
    _focus.dispose();
    player.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ HTTP API ----

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Content-Type', 'application/json; charset=utf-8');
    Object? out = {'ok': true};
    try {
      var body = <String, dynamic>{};
      if (req.method == 'POST') {
        final text = await utf8.decoder.bind(req).join();
        if (text.isNotEmpty) body = jsonDecode(text) as Map<String, dynamic>;
      }
      switch (req.uri.path) {
        case '/info':
          out = {'app': 'vmpp-tv', 'name': _name};
        case '/play':
          await _play(body);
        case '/control':
          await _control(body);
        case '/tracks':
          out = {
            'subtitles': [
              for (final t in player.state.tracks.subtitle)
                if (t.id != 'auto' && t.id != 'no')
                  {'id': t.id, 'title': t.title, 'language': t.language},
            ],
            'current': player.state.track.subtitle.id,
            'delay': _subDelay,
          };
        case '/status':
          out = {
            'active': _active,
            'playing': player.state.playing,
            'position': player.state.position.inMilliseconds,
            'duration': player.state.duration.inMilliseconds,
            'title': _title,
          };
        default:
          res.statusCode = HttpStatus.notFound;
          out = {'error': 'not found'};
      }
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
      out = {'error': '$e'};
    }
    res.write(jsonEncode(out));
    await res.close();
  }

  Future<void> _waitForDuration() async {
    try {
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 20));
    } catch (_) {}
  }

  Future<void> _play(Map<String, dynamic> body) async {
    final url = body['url'] as String?;
    if (url == null || url.isEmpty) throw ArgumentError('url is required');
    final style = body['subtitleStyle'];
    setState(() {
      _title = body['title'] as String? ?? displayName(url);
      _active = true;
      _phoneStyle = style is Map<String, dynamic> ? style : null;
    });
    _focus.requestFocus();
    _subDelay = (body['subtitleDelay'] as num?)?.toDouble() ?? 0;
    await _applySubDelay();
    await player.open(Media(url), play: true);
    final pos = Duration(milliseconds: (body['position'] as num?)?.toInt() ?? 0);
    unawaited(() async {
      await _waitForDuration();
      if (pos > Duration.zero) await player.seek(pos);
      await _applyPhoneSubtitle(body);
    }());
    _poke();
  }

  /// Selects the same subtitles that were chosen on the phone.
  Future<void> _applyPhoneSubtitle(Map<String, dynamic> body) async {
    final url = body['subtitle'] as String?;
    if (url != null) {
      await player.setSubtitleTrack(SubtitleTrack.uri(url, title: displayName(url)));
      return;
    }
    if (body['subtitleOff'] == true) {
      await player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final id = body['subtitleId'] as String?;
    if (id == null) return; // phone was on "auto" → same automatic choice here
    await _selectSubtitle(id,
        title: body['subtitleTitle'] as String?, language: body['subtitleLanguage'] as String?);
  }

  Future<void> _selectSubtitle(String id, {String? title, String? language}) async {
    if (id == 'no') {
      await player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    // Track list can arrive a while after the file opens (big files over Wi-Fi).
    for (var i = 0; i < 100; i++) {
      final list = player.state.tracks.subtitle;
      SubtitleTrack? match;
      for (final t in list) {
        if (t.id == id && (title == null || t.title == title) &&
            (language == null || t.language == language)) {
          match = t;
        }
      }
      match ??= list.where((t) => t.id == id).firstOrNull;
      match ??= list
          .where((t) => t.id != 'auto' && t.id != 'no' && title != null && t.title == title &&
              t.language == language)
          .firstOrNull;
      if (match != null) {
        await player.setSubtitleTrack(match);
        return;
      }
      await Future.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<void> _control(Map<String, dynamic> body) async {
    final ms = (body['position'] as num?)?.toInt();
    switch (body['action']) {
      case 'play':
        await player.play();
      case 'pause':
        await player.pause();
      case 'toggle':
        await player.playOrPause();
      case 'seek':
        if (ms != null) await player.seek(Duration(milliseconds: ms));
      case 'seekBy':
        if (ms != null) await _seekBy(Duration(milliseconds: ms));
      case 'subtitle':
        await _selectSubtitle(body['id'] as String? ?? 'no');
      case 'subDelay':
        _subDelay = (body['delay'] as num?)?.toDouble() ?? 0;
        await _applySubDelay();
      case 'subOffset':
        await _nudgeSubOffset((body['delta'] as num?)?.toDouble() ?? 0);
      case 'stop':
        await _stop();
        return;
      case 'compat':
        await _toggleCompat();
    }
    _poke();
  }

  /// Phone's delay + this TV's own saved correction.
  Future<void> _applySubDelay() =>
      _prop('sub-delay', (_subDelay + widget.settings.tvSubOffset).toStringAsFixed(2));

  /// Up/Down on the remote: move subtitles 0.1 s earlier/later, remembered on this TV.
  Future<void> _nudgeSubOffset(double delta) async {
    final v = ((widget.settings.tvSubOffset + delta) * 10).round() / 10;
    widget.settings.tvSubOffset = v;
    await _applySubDelay();
    final txt = v == 0 ? '0' : '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)}';
    _showNotice('${context.tr('tv_sub_sync')}: $txt s');
  }

  /// Switches between hardware and software video decoding (some TVs show a
  /// black picture with hardware decoding).
  Future<void> _toggleCompat() async {
    final sw = !widget.settings.tvSoftwareDecode;
    widget.settings.tvSoftwareDecode = sw;
    await _prop('hwdec', sw ? 'no' : 'auto-safe');
    // Re-open the video output at the current position.
    await player.seek(player.state.position);
    _showNotice(context.tr(sw ? 'compat_on' : 'compat_off'));
  }

  void _showNotice(String text) {
    if (!mounted) return;
    setState(() => _notice = text);
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  Future<void> _seekBy(Duration delta) async {
    var t = player.state.position + delta;
    if (t < Duration.zero) t = Duration.zero;
    final d = player.state.duration;
    if (d > Duration.zero && t > d) t = d;
    await player.seek(t);
  }

  Future<void> _stop() async {
    await player.stop();
    if (mounted) setState(() => _active = false);
  }

  void _poke() {
    if (!mounted) return;
    setState(() => _overlay = true);
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _overlay = false);
    });
  }

  // -------------------------------------------------------- TV remote keys ----

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!_active || (e is! KeyDownEvent && e is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.mediaPlayPause) {
      player.playOrPause();
    } else if (k == LogicalKeyboardKey.mediaPlay) {
      player.play();
    } else if (k == LogicalKeyboardKey.mediaPause) {
      player.pause();
    } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seekBy(const Duration(seconds: -10));
    } else if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(const Duration(seconds: 10));
    } else if (k == LogicalKeyboardKey.mediaStop) {
      _stop();
    } else if (k == LogicalKeyboardKey.contextMenu ||
        k == LogicalKeyboardKey.info ||
        k == LogicalKeyboardKey.f1) {
      _toggleCompat();
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _nudgeSubOffset(-0.1); // subtitles earlier
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _nudgeSubOffset(0.1); // subtitles later
    } else {
      return KeyEventResult.ignored;
    }
    _poke();
    return KeyEventResult.handled;
  }

  // ------------------------------------------------------------------ UI ----

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return PopScope(
      canPop: !_active && !widget.standalone,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _active) _stop();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: _active
              ? Stack(children: [
                  Positioned.fill(
                    child: Video(
                      controller: controller,
                      controls: NoVideoControls,
                      subtitleViewConfiguration: SubtitleViewConfiguration(
                        style: _subtitleStyle(s),
                        textAlign: TextAlign.center,
                        padding: EdgeInsets.fromLTRB(16, 16, 16,
                            (_phoneStyle?['bottom'] as num?)?.toDouble() ?? s.subBottom),
                      ),
                    ),
                  ),
                  if (_overlay) Positioned(left: 0, right: 0, bottom: 0, child: _infoBar()),
                  if (_notice != null)
                    Positioned(
                      top: 40,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                          decoration: BoxDecoration(
                              color: Colors.black87, borderRadius: BorderRadius.circular(12)),
                          child: Text(_notice!,
                              style: const TextStyle(color: Colors.white, fontSize: 22)),
                        ),
                      ),
                    ),
                ])
              : _idle(context),
        ),
      ),
    );
  }

  TextStyle _subtitleStyle(AppSettings s) {
    final p = _phoneStyle;
    if (p == null) return s.subtitleTextStyle();
    return AppSettings.buildSubtitleStyle(
      fontSize: (p['fontSize'] as num?)?.toDouble() ?? s.subFontSize,
      color: (p['color'] as num?)?.toInt() ?? s.subColor,
      bgOpacity: (p['bgOpacity'] as num?)?.toDouble() ?? s.subBgOpacity,
      bold: p['bold'] as bool? ?? s.subBold,
    );
  }

  Widget _infoBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(40, 60, 40, 32),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      child: StreamBuilder<Duration>(
        stream: player.stream.position,
        builder: (context, _) {
          final pos = player.state.position;
          final dur = player.state.duration;
          final v = dur.inMilliseconds > 0 ? pos.inMilliseconds / dur.inMilliseconds : 0.0;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(player.state.playing ? Icons.play_arrow : Icons.pause,
                  color: Colors.white, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(_title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 24)),
              ),
            ]),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: v.clamp(0.0, 1.0), minHeight: 6),
            const SizedBox(height: 8),
            Row(children: [
              Text('${formatDuration(pos)} / ${formatDuration(dur)}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white70, fontSize: 18)),
              const Spacer(),
              Flexible(
                child: Text(context.tr('compat_hint'),
                    textAlign: TextAlign.end,
                    style: const TextStyle(color: Colors.white54, fontSize: 16)),
              ),
            ]),
          ]);
        },
      ),
    );
  }

  Widget _idle(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.connected_tv, size: 120, color: cs.primary),
          const SizedBox(height: 16),
          const Text('VMPP TV',
              style: TextStyle(fontSize: 48, fontWeight: FontWeight.w900, letterSpacing: 4)),
          const SizedBox(height: 16),
          Text(context.tr('tv_waiting'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 24)),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(children: [
              Text(_name, style: TextStyle(fontSize: 20, color: cs.onPrimaryContainer)),
              const SizedBox(height: 6),
              Text(_address.isEmpty ? '...' : _address,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                      fontSize: 32, fontWeight: FontWeight.bold, color: cs.onPrimaryContainer)),
            ]),
          ),
          const SizedBox(height: 24),
          Text(context.tr('tv_hint'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
