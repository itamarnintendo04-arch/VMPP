import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../cast.dart';
import '../media_server.dart';

/// VMPP TV protocol: the TV listens for UDP discovery on [tvDiscoveryPort]
/// and serves a small JSON HTTP API on [tvHttpPort].
const tvHttpPort = 47800;
const tvDiscoveryPort = 47801;
const tvDiscoverMessage = 'VMPP_DISCOVER';
const tvReplyPrefix = 'VMPP_TV';

class TvDevice {
  TvDevice(this.name, this.host, this.port);
  final String name;
  final String host;
  final int port;

  Uri uri(String path) => Uri(scheme: 'http', host: host, port: port, path: path);
}

class TvStatus {
  TvStatus(Map<String, dynamic> j)
      : active = j['active'] == true,
        playing = j['playing'] == true,
        position = Duration(milliseconds: (j['position'] as num?)?.toInt() ?? 0),
        duration = Duration(milliseconds: (j['duration'] as num?)?.toInt() ?? 0),
        title = j['title'] as String? ?? '';

  final bool active;
  final bool playing;
  final Duration position;
  final Duration duration;
  final String title;
}

class TvSubtitle {
  TvSubtitle(Map<String, dynamic> j)
      : id = j['id'] as String? ?? '',
        title = j['title'] as String?,
        language = j['language'] as String?;
  final String id;
  final String? title;
  final String? language;
}

class TvTracks {
  TvTracks(Map<String, dynamic> j)
      : subtitles = ((j['subtitles'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TvSubtitle.new)
            .toList(),
        current = j['current'] as String? ?? 'no',
        delay = (j['delay'] as num?)?.toDouble() ?? 0;
  final List<TvSubtitle> subtitles;
  final String current;
  final double delay;
}

/// Phone side: finds VMPP TV receivers and remote-controls them.
class TvClient {
  TvClient(this.device);
  final TvDevice device;

  static Future<List<TvDevice>> discover(
      {Duration timeout = const Duration(seconds: 3)}) async {
    await SystemCast.acquireMulticast();
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final found = <String, TvDevice>{};
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null) return;
      final parts = utf8.decode(dg.data, allowMalformed: true).split('|');
      if (parts.length >= 3 && parts[0] == tvReplyPrefix) {
        final host = dg.address.address;
        found[host] = TvDevice(parts[1], host, int.tryParse(parts[2]) ?? tvHttpPort);
      }
    });
    final targets = await MediaServer.broadcastAddresses();
    for (var i = 0; i < 3; i++) {
      for (final t in targets) {
        try {
          socket.send(utf8.encode(tvDiscoverMessage), InternetAddress(t), tvDiscoveryPort);
        } catch (_) {}
      }
      await Future.delayed(const Duration(milliseconds: 300));
    }
    await Future.delayed(timeout);
    socket.close();
    return found.values.toList();
  }

  /// Connects to a TV by IP address (when discovery is blocked by the router).
  static Future<TvDevice?> probe(String host, {int port = tvHttpPort}) async {
    try {
      final j = await _request('GET', Uri(scheme: 'http', host: host, port: port, path: '/info'));
      if (j['app'] != 'vmpp-tv') return null;
      return TvDevice(j['name'] as String? ?? host, host, port);
    } catch (_) {
      return null;
    }
  }

  /// Starts playback on the TV. The subtitle choice made on the phone is
  /// passed along: an external file ([subtitleUrl]), an embedded track
  /// ([subtitleId] + title/language to match it), or [subtitleOff].
  Future<void> play({
    required String url,
    required String title,
    Duration position = Duration.zero,
    String? subtitleUrl,
    String? subtitleId,
    String? subtitleTitle,
    String? subtitleLanguage,
    bool subtitleOff = false,
    double subtitleDelay = 0,
    Map<String, dynamic>? subtitleStyle,
  }) =>
      _request('POST', device.uri('/play'), {
        'url': url,
        'title': title,
        'position': position.inMilliseconds,
        if (subtitleUrl != null) 'subtitle': subtitleUrl,
        if (subtitleId != null) 'subtitleId': subtitleId,
        if (subtitleTitle != null) 'subtitleTitle': subtitleTitle,
        if (subtitleLanguage != null) 'subtitleLanguage': subtitleLanguage,
        if (subtitleOff) 'subtitleOff': true,
        'subtitleDelay': subtitleDelay,
        if (subtitleStyle != null) 'subtitleStyle': subtitleStyle,
      });

  Future<void> control(String action, {Duration? position, Map<String, dynamic>? extra}) =>
      _request('POST', device.uri('/control'), {
        'action': action,
        if (position != null) 'position': position.inMilliseconds,
        ...?extra,
      });

  /// Subtitle tracks available on the TV for the current video.
  Future<TvTracks> tracks() async => TvTracks(await _request('GET', device.uri('/tracks')));

  Future<TvStatus> status() async => TvStatus(await _request('GET', device.uri('/status')));

  static Future<Map<String, dynamic>> _request(String method, Uri uri,
      [Map<String, dynamic>? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.openUrl(method, uri);
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.set('Content-Type', 'application/json');
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(const Duration(seconds: 8));
      final text = await res.transform(utf8.decoder).join();
      final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
      final map = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
      if (res.statusCode >= 300) {
        throw HttpException(map['error']?.toString() ?? 'HTTP ${res.statusCode}');
      }
      return map;
    } finally {
      client.close(force: true);
    }
  }
}
