import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../media_utils.dart';
import 'tv_client.dart';

/// Lets the user pick a VMPP TV on the network (or type its IP address).
class TvPickerDialog extends StatefulWidget {
  const TvPickerDialog({super.key});

  @override
  State<TvPickerDialog> createState() => _TvPickerDialogState();
}

class _TvPickerDialogState extends State<TvPickerDialog> {
  late Future<List<TvDevice>> _future = TvClient.discover();
  final _ip = TextEditingController();
  bool _connecting = false;
  String? _error;

  Future<void> _connectManual() async {
    var text = _ip.text.trim();
    if (text.isEmpty) return;
    var port = tvHttpPort;
    final i = text.lastIndexOf(':');
    if (i > 0) {
      port = int.tryParse(text.substring(i + 1)) ?? tvHttpPort;
      text = text.substring(0, i);
    }
    setState(() {
      _connecting = true;
      _error = null;
    });
    final d = await TvClient.probe(text, port: port);
    if (!mounted) return;
    if (d != null) {
      Navigator.pop(context, d);
    } else {
      setState(() {
        _connecting = false;
        _error = context.tr('connect_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('vmpp_tv')),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FutureBuilder<List<TvDevice>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(context.tr('searching_tv')),
                  ]);
                }
                final list = snap.data ?? const <TvDevice>[];
                if (list.isEmpty) return Text(context.tr('tv_not_found'));
                return Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final d in list)
                    ListTile(
                      leading: const Icon(Icons.connected_tv),
                      title: Text(d.name),
                      subtitle: Text('${d.host}:${d.port}', textDirection: TextDirection.ltr),
                      onTap: () => Navigator.pop(context, d),
                    ),
                ]);
              },
            ),
            const Divider(height: 32),
            TextField(
              controller: _ip,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: context.tr('manual_ip'),
                hintText: '192.168.1.20:$tvHttpPort',
                errorText: _error,
              ),
              onSubmitted: (_) => _connectManual(),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() => _future = TvClient.discover()),
          child: Text(context.tr('search_again')),
        ),
        TextButton(
          onPressed: _connecting ? null : _connectManual,
          child: Text(context.tr('connect')),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
      ],
    );
  }
}

/// Remote control shown on the phone while the TV is playing.
class TvRemoteDialog extends StatefulWidget {
  const TvRemoteDialog({super.key, required this.client, required this.title});
  final TvClient client;
  final String title;

  @override
  State<TvRemoteDialog> createState() => _TvRemoteDialogState();
}

class _TvRemoteDialogState extends State<TvRemoteDialog> {
  Timer? _timer;
  TvStatus? _status;
  double? _dragging;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final s = await widget.client.status();
      if (mounted) setState(() => _status = s);
    } catch (_) {}
  }

  Future<void> _send(String action, {Duration? position}) async {
    try {
      await widget.client.control(action, position: position);
    } catch (_) {}
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final st = _status;
    final dur = st?.duration ?? Duration.zero;
    final pos = st?.position ?? Duration.zero;
    final max = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
    final value = (_dragging ?? pos.inMilliseconds.toDouble()).clamp(0.0, max);
    return AlertDialog(
      icon: const Icon(Icons.connected_tv, size: 40),
      title: Text('${context.tr('casting_to')} ${widget.client.device.name}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 12),
        Slider(
          value: value,
          max: max,
          onChanged: dur > Duration.zero ? (v) => setState(() => _dragging = v) : null,
          onChangeEnd: (v) {
            _dragging = null;
            _send('seek', position: Duration(milliseconds: v.round()));
          },
        ),
        Text('${formatDuration(Duration(milliseconds: value.round()))} / ${formatDuration(dur)}',
            textDirection: TextDirection.ltr),
        const SizedBox(height: 8),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(
              iconSize: 36,
              icon: const Icon(Icons.replay_10),
              onPressed: () => _send('seekBy', position: const Duration(seconds: -10)),
            ),
            IconButton.filled(
              iconSize: 48,
              icon: Icon((st?.playing ?? true) ? Icons.pause : Icons.play_arrow),
              onPressed: () => _send('toggle'),
            ),
            IconButton(
              iconSize: 36,
              icon: const Icon(Icons.forward_10),
              onPressed: () => _send('seekBy', position: const Duration(seconds: 10)),
            ),
          ]),
        ),
      ]),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.stop),
          label: Text(context.tr('stop')),
          onPressed: () async {
            await _send('stop');
            if (context.mounted) Navigator.pop(context);
          },
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('close'))),
      ],
    );
  }
}
