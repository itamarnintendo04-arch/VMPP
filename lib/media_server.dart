import 'dart:io';

import 'media_utils.dart';

/// Tiny HTTP file server (with Range support) used to stream local files
/// from this device to a TV (DLNA or VMPP TV).
class MediaServer {
  HttpServer? _server;
  final _files = <String, String>{}; // token -> local path

  /// Returns a LAN URL that serves [path].
  Future<String> urlFor(String path) async {
    _server ??= await _start();
    final existing = _files.entries.where((e) => e.value == path).firstOrNull;
    final token = existing?.key ?? '${_files.length}';
    _files[token] = path;
    final ip = await localIp();
    final ext = extOf(path);
    return 'http://$ip:${_server!.port}/f/$token${ext.isEmpty ? '' : '.$ext'}';
  }

  Future<HttpServer> _start() async {
    final s = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    s.listen(_handle);
    return s;
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    _files.clear();
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final seg = req.uri.pathSegments;
    final token = seg.length == 2 && seg[0] == 'f' ? seg[1].split('.').first : null;
    final path = token == null ? null : _files[token];
    if (path == null || !File(path).existsSync()) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    final file = File(path);
    final len = await file.length();
    var start = 0;
    var end = len - 1;
    res.headers.set('Content-Type', mimeFor(path));
    res.headers.set('Accept-Ranges', 'bytes');
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('transferMode.dlna.org', 'Streaming');
    res.headers.set('contentFeatures.dlna.org',
        'DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000');
    final range = req.headers.value('range');
    if (range != null) {
      final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
      if (m != null) {
        final a = m.group(1)!, b = m.group(2)!;
        if (a.isEmpty && b.isNotEmpty) {
          start = len - int.parse(b);
        } else {
          if (a.isNotEmpty) start = int.parse(a);
          if (b.isNotEmpty) end = int.parse(b);
        }
        if (start < 0) start = 0;
        if (end >= len) end = len - 1;
        res.statusCode = HttpStatus.partialContent;
        res.headers.set('Content-Range', 'bytes $start-$end/$len');
      }
    }
    res.contentLength = end - start + 1;
    try {
      if (req.method != 'HEAD') await res.addStream(file.openRead(start, end + 1));
      await res.close();
    } catch (_) {
      // Receiver closed the connection (normal when seeking).
    }
  }

  /// Best guess of this device's LAN IPv4 address.
  static Future<String> localIp() async {
    final candidates = <String>[];
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (!a.isLoopback) candidates.add(a.address);
      }
    }
    bool private(String ip) =>
        ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
    return candidates.firstWhere(private,
        orElse: () => candidates.isNotEmpty ? candidates.first : '127.0.0.1');
  }

  /// Directed broadcast addresses (x.y.z.255) of the local IPv4 networks.
  static Future<Set<String>> broadcastAddresses() async {
    final out = <String>{'255.255.255.255'};
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (a.isLoopback) continue;
        final p = a.address.split('.');
        if (p.length == 4) out.add('${p[0]}.${p[1]}.${p[2]}.255');
      }
    }
    return out;
  }
}
