import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'overlay.dart';
import 'platforms.dart';

void main() => runApp(const ScreenLiveApp());

class ScreenLiveApp extends StatelessWidget {
  const ScreenLiveApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Screen Live',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.deepPurple, brightness: Brightness.dark),
        home: const HomePage(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _channel = MethodChannel('screenlive/streamer');

  final _destinations = defaultDestinations();
  final _text = TextEditingController(text: 'LIVE');
  final _overlay = OverlayConfig();

  bool _portrait = true;
  bool _fullHd = false;
  bool _muted = false;
  String _status = 'idle';
  String _details = '';
  Uint8List? _png;
  Timer? _poll;
  int _renderId = 0;

  int get _longSide => _fullHd ? 1920 : 1280;
  int get _shortSide => _fullHd ? 1080 : 720;
  int get _width => _portrait ? _shortSide : _longSide;
  int get _height => _portrait ? _longSide : _shortSide;
  int get _bitrate => _fullHd ? 5500000 : 3000000;
  List<Destination> get _enabled => _destinations.where((d) => d.enabled).toList();
  bool get _busy => _status == 'connecting' || _status == 'live' || _status == 'reconnecting';

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refreshStatus());
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final d in _destinations) {
      d.dispose();
    }
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final logo = p.getString('logo');
    if (!mounted) return;
    setState(() {
      for (final d in _destinations) {
        d.enabled = p.getBool('${d.id}.enabled') ?? d.enabled;
        d.url.text = p.getString('${d.id}.url') ?? d.url.text;
        d.key.text = p.getString('${d.id}.key') ?? '';
      }
      _text.text = p.getString('text') ?? _text.text;
      _portrait = p.getBool('portrait') ?? true;
      _fullHd = p.getBool('fullHd') ?? false;
      _overlay
        ..text = _text.text
        ..textCorner = Corner.values[p.getInt('textCorner') ?? 0]
        ..logoCorner = Corner.values[p.getInt('logoCorner') ?? 1]
        ..logoBytes = logo == null ? null : base64Decode(logo);
    });
    await _updateOverlay();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    for (final d in _destinations) {
      await p.setBool('${d.id}.enabled', d.enabled);
      await p.setString('${d.id}.url', d.url.text.trim());
      await p.setString('${d.id}.key', d.key.text.trim());
    }
    await p.setString('text', _overlay.text);
    await p.setBool('portrait', _portrait);
    await p.setBool('fullHd', _fullHd);
    await p.setInt('textCorner', _overlay.textCorner.index);
    await p.setInt('logoCorner', _overlay.logoCorner.index);
    final logo = _overlay.logoBytes;
    if (logo == null) {
      await p.remove('logo');
    } else {
      await p.setString('logo', base64Encode(logo));
    }
  }

  /// Redraws the overlay and sends it to the native side. Works while live.
  Future<void> _updateOverlay() async {
    final id = ++_renderId;
    final png = await renderOverlay(_overlay, _width, _height);
    if (!mounted || id != _renderId) return; // a newer edit replaced this one
    setState(() => _png = png);
    await _invoke('setOverlay', png);
  }

  void _change(VoidCallback edit) {
    setState(edit);
    _updateOverlay();
    _save();
  }

  Future<T?> _invoke<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      _toast(e.message ?? e.code);
      return null;
    }
  }

  /// The first line is the overall state, the rest is one line per platform.
  Future<void> _refreshStatus() async {
    final s = await _invoke<String>('status');
    if (!mounted || s == null) return;
    final lines = s.split('\n');
    final details = lines.skip(1).join('\n');
    if (lines.first != _status || details != _details) {
      setState(() {
        _status = lines.first;
        _details = details;
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _start() async {
    final chosen = _enabled;
    if (chosen.isEmpty) {
      _toast('Turn on at least one platform');
      return;
    }
    for (final d in chosen) {
      final url = d.url.text.trim();
      if (!url.startsWith('rtmp://') && !url.startsWith('rtmps://')) {
        _toast('${d.name}: server URL must start with rtmp:// or rtmps://');
        return;
      }
      if (d.key.text.trim().isEmpty) {
        _toast('${d.name}: enter the stream key');
        return;
      }
    }
    await _save();
    await _updateOverlay();
    await _invoke('start', {
      'targets': [
        for (final d in chosen) {'name': d.name, 'url': d.url.text.trim(), 'key': d.key.text.trim()}
      ],
      'portrait': _portrait,
      'longSide': _longSide,
      'shortSide': _shortSide,
      'bitrate': _bitrate,
      'muted': _muted,
    });
  }

  Widget _destinationCard(Destination d) => Card(
        child: Column(
          children: [
            SwitchListTile(
              title: Text(d.name),
              value: d.enabled,
              onChanged: _busy
                  ? null
                  : (v) {
                      setState(() => d.enabled = v);
                      _save();
                    },
            ),
            if (d.enabled)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  children: [
                    TextField(
                      controller: d.url,
                      enabled: !_busy,
                      autocorrect: false,
                      decoration: const InputDecoration(labelText: 'Server URL'),
                    ),
                    TextField(
                      controller: d.key,
                      enabled: !_busy,
                      obscureText: true,
                      decoration: InputDecoration(labelText: 'Stream key', helperText: d.hint, helperMaxLines: 2),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );

  Future<void> _pickLogo() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 512, maxHeight: 512);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    _change(() => _overlay.logoBytes = bytes);
  }

  Widget _cornerMenu(String label, Corner value, ValueChanged<Corner> onChanged) => Row(
        children: [
          Expanded(child: Text(label)),
          DropdownButton<Corner>(
            value: value,
            items: [for (final c in Corner.values) DropdownMenuItem(value: c, child: Text(cornerNames[c]!))],
            onChanged: (c) => onChanged(c!),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Screen Live'),
        actions: [Padding(padding: const EdgeInsets.all(12), child: Chip(label: Text(_status)))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final d in _destinations) _destinationCard(d),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('Upload speed needed: about '
                '${(_enabled.length * _bitrate / 1000000).toStringAsFixed(1)} Mbps, plus some spare.'),
          ),
          if (_details.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(_details)),
          SwitchListTile(
            title: const Text('Portrait video'),
            value: _portrait,
            onChanged: _busy ? null : (v) => _change(() => _portrait = v),
          ),
          SwitchListTile(
            title: const Text('1080p (default is 720p)'),
            value: _fullHd,
            onChanged: _busy ? null : (v) => _change(() => _fullHd = v),
          ),
          SwitchListTile(
            title: const Text('Mute mic'),
            value: _muted,
            onChanged: (v) {
              setState(() => _muted = v);
              _invoke('setMuted', v);
            },
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Show overlay'),
            value: _overlay.visible,
            onChanged: (v) => _change(() => _overlay.visible = v),
          ),
          TextField(
            controller: _text,
            decoration: const InputDecoration(labelText: 'Overlay text'),
            onSubmitted: (v) => _change(() => _overlay.text = v),
            onChanged: (v) => _overlay.text = v,
            onTapOutside: (_) {
              FocusManager.instance.primaryFocus?.unfocus();
              _change(() {});
            },
          ),
          _cornerMenu('Text position', _overlay.textCorner, (c) => _change(() => _overlay.textCorner = c)),
          Row(
            children: [
              OutlinedButton(onPressed: _pickLogo, child: const Text('Choose logo')),
              if (_overlay.logoBytes != null)
                TextButton(
                  onPressed: () => _change(() => _overlay.logoBytes = null),
                  child: const Text('Remove'),
                ),
            ],
          ),
          _cornerMenu('Logo position', _overlay.logoCorner, (c) => _change(() => _overlay.logoCorner = c)),
          const SizedBox(height: 12),
          const Text('Overlay preview'),
          const SizedBox(height: 8),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: AspectRatio(
                aspectRatio: _width / _height,
                child: ColoredBox(
                  color: Colors.black,
                  child: _png == null ? null : Image.memory(_png!, gaplessPlayback: true),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (isIos) ...[
            const Text('In the iOS panel, turn the Microphone on before tapping Start Broadcast. '
                'To stop, tap the button again.'),
            const SizedBox(height: 8),
            FilledButton(onPressed: _start, child: Text(_busy ? 'Stop broadcast' : 'Go live')),
          ] else
            FilledButton(
              onPressed: _busy ? () => _invoke('stop') : _start,
              child: Text(_busy ? 'Stop' : 'Go live'),
            ),
        ],
      ),
    );
  }
}
