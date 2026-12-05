import 'package:flutter/material.dart';

import 'l10n.dart';
import 'settings.dart';

const subtitleColors = [
  0xFFFFFFFF, 0xFFFFEB3B, 0xFFFFC107, 0xFF00E5FF, 0xFF76FF03, 0xFFFF80AB, 0xFFB0BEC5,
];

const subtitleEncodings = {
  'auto': 'Auto',
  'utf8': 'UTF-8',
  'cp1255': 'Windows-1255 (עברית)',
  'iso-8859-8': 'ISO-8859-8 (עברית)',
  'cp1256': 'Windows-1256 (عربي)',
  'cp1251': 'Windows-1251 (Кириллица)',
  'cp1252': 'Windows-1252 (Western)',
  'cp1250': 'Windows-1250 (Central EU)',
  'cp1253': 'Windows-1253 (Ελληνικά)',
  'cp1254': 'Windows-1254 (Türkçe)',
  'gb18030': 'GB18030 (中文)',
  'big5': 'Big5 (繁體)',
  'shift_jis': 'Shift-JIS (日本語)',
  'euc-kr': 'EUC-KR (한국어)',
};

/// Subtitle style controls, shared by the settings page and the player sheet.
class SubtitleStyleEditor extends StatelessWidget {
  const SubtitleStyleEditor({super.key, required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 110,
          alignment: Alignment.bottomCenter,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const LinearGradient(
                colors: [Color(0xFF3A6073), Color(0xFF16222A)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(context.tr('preview_text'),
                textAlign: TextAlign.center,
                style: settings.subtitleTextStyle().copyWith(fontSize: settings.subFontSize * 0.6)),
          ),
        ),
        _slider(context, 'font_size', settings.subFontSize, 16, 72,
            (v) => settings.subFontSize = v, settings.subFontSize.round().toString()),
        _slider(context, 'bg_opacity', settings.subBgOpacity, 0, 1,
            (v) => settings.subBgOpacity = v, '${(settings.subBgOpacity * 100).round()}%'),
        _slider(context, 'position', settings.subBottom, 0, 200,
            (v) => settings.subBottom = v, settings.subBottom.round().toString()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text(context.tr('text_color')),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 10, children: [
            for (final c in subtitleColors)
              GestureDetector(
                onTap: () => settings.subColor = c,
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: settings.subColor == c
                      ? Theme.of(context).colorScheme.primary
                      : Colors.transparent,
                  child: CircleAvatar(radius: 12, backgroundColor: Color(c)),
                ),
              ),
          ]),
        ),
        SwitchListTile(
          title: Text(context.tr('bold')),
          value: settings.subBold,
          onChanged: (v) => settings.subBold = v,
        ),
      ]),
    );
  }

  Widget _slider(BuildContext context, String label, double value, double min, double max,
      ValueChanged<double> onChanged, String display) {
    return ListTile(
      title: Text(context.tr(label)),
      subtitle: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
      trailing: Text(display),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('settings'))),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(children: [
          _header(context, 'sub_style'),
          SubtitleStyleEditor(settings: settings),
          ListTile(
            title: Text(context.tr('encoding')),
            subtitle: Text(context.tr('encoding_note')),
            trailing: DropdownButton<String>(
              value: subtitleEncodings.containsKey(settings.subEncoding)
                  ? settings.subEncoding
                  : 'auto',
              items: [
                for (final e in subtitleEncodings.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => settings.subEncoding = v ?? 'auto',
            ),
          ),
          const Divider(),
          _header(context, 'settings'),
          ListTile(
            title: Text(context.tr('language')),
            trailing: DropdownButton<String>(
              value: settings.language,
              items: [
                DropdownMenuItem(value: '', child: Text(context.tr('system'))),
                const DropdownMenuItem(value: 'he', child: Text('עברית')),
                const DropdownMenuItem(value: 'en', child: Text('English')),
              ],
              onChanged: (v) => settings.language = v ?? '',
            ),
          ),
          SwitchListTile(
            title: Text(context.tr('resume')),
            value: settings.autoResume,
            onChanged: (v) => settings.autoResume = v,
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(context.tr('about')),
            subtitle: Text(context.tr('about_text')),
          ),
        ]),
      ),
    );
  }

  Widget _header(BuildContext context, String key) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Text(context.tr(key),
            style: TextStyle(
                color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      );
}
