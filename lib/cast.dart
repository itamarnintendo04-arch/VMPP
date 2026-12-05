import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

import 'media_utils.dart';

/// Native helpers (Android: open Cast / Bluetooth settings, multicast lock).
class SystemCast {
  static const _channel = MethodChannel('vmpp/system');

  /// Opens the OS screen-mirroring screen. Returns false if not available.
  static Future<bool> openScreenMirroring() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openCast') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openBluetooth() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openBluetooth') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> acquireMulticast() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('multicastLock');
    } catch (_) {}
  }
}

class DlnaDevice {
  DlnaDevice(this.name, this.controlUrl);
  final String name;
  final Uri controlUrl;
}

const _avt = 'urn:schemas-upnp-org:service:AVTransport:1';

/// Minimal DLNA / UPnP AV "media controller": discovers renderers (smart TVs)
/// and pushes media to them. Local files are served by a tiny HTTP server.
class DlnaCaster {
  HttpServer? _server;
  String? _servedPath;
  DlnaDevice? device;

  static Future<List<DlnaDevice>> discover(
      {Duration timeout = const Duration(seconds: 4)}) async {
    await SystemCast.acquireMulticast();
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final locations = <String>{};
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null) return;
      final text = utf8.decode(dg.data, allowMalformed: true);
      final m = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true)
          .firstMatch(text);
      if (m != null) locations.add(m.group(1)!.trim());
    });
    const msg = 'M-SEARCH * HTTP/1.1\r\n'
        'HOST: 239.255.255.250:1900\r\n'
        'MAN: "ssdp:discover"\r\n'
        'MX: 2\r\n'
        'ST: $_avt\r\n\r\n';
    final group = InternetAddress('239.255.255.250');
    for (var i = 0; i < 3; i++) {
      socket.send(utf8.encode(msg), group, 1900);
      await Future.delayed(const Duration(milliseconds: 300));
    }
    await Future.delayed(timeout);
    socket.close();

    final results = await Future.wait(locations.map(_describe));
    final devices = <String, DlnaDevice>{};
    for (final d in results.whereType<DlnaDevice>()) {
      devices[d.controlUrl.toString()] = d;
    }
    return devices.values.toList();
  }

  static Future<DlnaDevice?> _describe(String location) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client.getUrl(Uri.parse(location));
      final res = await req.close().timeout(const Duration(seconds: 4));
      final body = await res.transform(utf8.decoder).join();
      final doc = XmlDocument.parse(body);
      final name = doc.findAllElements('friendlyName').firstOrNull?.innerText ??
          Uri.parse(location).host;
      for (final s in doc.findAllElements('service')) {
        final type = s.findElements('serviceType').firstOrNull?.innerText ?? '';
        if (!type.contains('AVTransport')) continue;
        final ctrl = s.findElements('controlURL').firstOrNull?.innerText.trim();
        if (ctrl == null || ctrl.isEmpty) continue;
        final baseText = doc.findAllElements('URLBase').firstOrNull?.innerText.trim();
        final base = (baseText != null && baseText.isNotEmpty)
            ? Uri.parse(baseText)
            : Uri.parse(location);
        return DlnaDevice(name.trim(), base.resolve(ctrl));
      }
    } catch (_) {
      // ignore unreachable / malformed devices
    } finally {
      client.close(force: true);
    }
    return null;
  }

  /// Sends [source] (local path or URL) to [target] and starts playback.
  Future<void> cast(DlnaDevice target, String source,
      {Duration startAt = Duration.zero}) async {
    device = target;
    final url = isNetwork(source) ? source : await _serve(source);
    final title = _esc(displayName(source));
    final mime = mimeFor(source);
    final cls = isAudioFile(source) ? 'object.item.audioItem.musicTrack' : 'object.item.videoItem';
    final didl = '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
        '<item id="0" parentID="-1" restricted="1"><dc:title>$title</dc:title>'
        '<upnp:class>$cls</upnp:class>'
        '<res protocolInfo="http-get:*:$mime:*">${_esc(url)}</res></item></DIDL-Lite>';
    try {
      await _soap('Stop', '');
    } catch (_) {}
    await _soap('SetAVTransportURI',
        '<CurrentURI>${_esc(url)}</CurrentURI><CurrentURIMetaData>${_esc(didl)}</CurrentURIMetaData>');
    await play();
    if (startAt > const Duration(seconds: 5)) {
      // Many TVs need a moment before they accept a seek.
      await Future.delayed(const Duration(seconds: 2));
      try {
        await seek(startAt);
      } catch (_) {}
    }
  }

  Future<void> play() => _soap('Play', '<Speed>1</Speed>');
  Future<void> pause() => _soap('Pause', '');
  Future<void> seek(Duration d) => _soap('Seek',
      '<Unit>REL_TIME</Unit><Target>${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}</Target>');

  Future<void> stop() async {
    if (device != null) {
      try {
        await _soap('Stop', '');
      } catch (_) {}
    }
    device = null;
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _soap(String action, String args) async {
    final d = device;
    if (d == null) return;
    final body = '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
        '<u:$action xmlns:u="$_avt"><InstanceID>0</InstanceID>$args</u:$action>'
        '</s:Body></s:Envelope>';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.postUrl(d.controlUrl);
      req.headers.set('Content-Type', 'text/xml; charset="utf-8"');
      req.headers.set('SOAPAction', '"$_avt#$action"');
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
      if (res.statusCode >= 300) {
        throw HttpException('$action failed (${res.statusCode})');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _serve(String path) async {
    _servedPath = path;
    if (_server == null) {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server!.listen(_handle);
    }
    final ip = await _localIp();
    final ext = extOf(path);
    return 'http://$ip:${_server!.port}/media${ext.isEmpty ? '' : '.$ext'}';
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final path = _servedPath;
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
      // TV closed the connection (normal when seeking).
    }
  }

  static Future<String> _localIp() async {
    final candidates = <String>[];
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (!a.isLoopback) candidates.add(a.address);
      }
    }
    bool private(String ip) =>
        ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
    return candidates.firstWhere(private,
        orElse: () => candidates.isNotEmpty ? candidates.first : '127.0.0.1');
  }

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
