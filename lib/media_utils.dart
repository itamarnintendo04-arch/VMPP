import 'package:path/path.dart' as p;

const videoExtensions = {
  'mp4', 'mkv', 'avi', 'mov', 'wmv', 'flv', 'webm', 'm4v', 'mpg', 'mpeg',
  'ts', 'm2ts', 'mts', '3gp', '3g2', 'ogv', 'vob', 'rm', 'rmvb', 'asf',
  'divx', 'f4v', 'mxf', 'hevc', 'h264', 'y4m',
};

const audioExtensions = {
  'mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg', 'oga', 'opus', 'wma', 'alac',
  'aiff', 'aif', 'ape', 'wv', 'mka', 'ac3', 'dts', 'amr', 'mid', 'midi',
};

const subtitleExtensions = {'srt', 'ass', 'ssa', 'vtt', 'sub', 'idx', 'smi', 'sup', 'txt'};

String extOf(String uri) {
  final clean = uri.split('?').first;
  final e = p.extension(clean);
  return e.isEmpty ? '' : e.substring(1).toLowerCase();
}

bool isMediaFile(String path) {
  final e = extOf(path);
  return videoExtensions.contains(e) || audioExtensions.contains(e);
}

bool isAudioFile(String path) => audioExtensions.contains(extOf(path));

bool isNetwork(String uri) => RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(uri) &&
    !uri.startsWith('file://');

String displayName(String uri) {
  try {
    return p.basename(Uri.decodeFull(uri.split('?').first));
  } catch (_) {
    return p.basename(uri);
  }
}

String mimeFor(String path) {
  final e = extOf(path);
  const map = {
    'mp4': 'video/mp4', 'm4v': 'video/mp4', 'mkv': 'video/x-matroska',
    'webm': 'video/webm', 'avi': 'video/x-msvideo', 'mov': 'video/quicktime',
    'wmv': 'video/x-ms-wmv', 'ts': 'video/mp2t', 'm2ts': 'video/mp2t',
    'mpg': 'video/mpeg', 'mpeg': 'video/mpeg', '3gp': 'video/3gpp',
    'flv': 'video/x-flv', 'mp3': 'audio/mpeg', 'flac': 'audio/flac',
    'wav': 'audio/wav', 'aac': 'audio/aac', 'm4a': 'audio/mp4',
    'ogg': 'audio/ogg', 'opus': 'audio/ogg', 'wma': 'audio/x-ms-wma',
    'srt': 'application/x-subrip', 'vtt': 'text/vtt', 'ass': 'text/x-ssa',
    'ssa': 'text/x-ssa', 'sub': 'text/plain', 'smi': 'text/plain', 'txt': 'text/plain',
  };
  return map[e] ?? (isAudioFile(path) ? 'audio/mpeg' : 'video/mp4');
}

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}
