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
  Timer? _overlayTimer;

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
    setState(() {
      _title = body['title'] as String? ?? displayName(url);
      _active = true;
    });
    _focus.requestFocus();
    await player.open(Media(url), play: true);
    final sub = body['subtitle'] as String?;
    final pos = Duration(milliseconds: (body['position'] as num?)?.toInt() ?? 0);
    if (sub != null || pos > Duration.zero) {
      unawaited(() async {
        await _waitForDuration();
        if (sub != null) {
          await player.setSubtitleTrack(SubtitleTrack.uri(sub, title: displayName(sub)));
        }
        if (pos > Duration.zero) await player.seek(pos);
      }());
    }
    _poke();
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
      case 'stop':
        await _stop();
        return;
    }
    _poke();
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
    } else if (k != LogicalKeyboardKey.arrowUp && k != LogicalKeyboardKey.arrowDown) {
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
                        style: s.subtitleTextStyle(),
                        textAlign: TextAlign.center,
                        padding: EdgeInsets.fromLTRB(16, 16, 16, s.subBottom),
                      ),
                    ),
                  ),
                  if (_overlay) Positioned(left: 0, right: 0, bottom: 0, child: _infoBar()),
                ])
              : _idle(context),
        ),
      ),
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
            Text('${formatDuration(pos)} / ${formatDuration(dur)}',
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white70, fontSize: 18)),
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
