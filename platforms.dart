import 'package:flutter/material.dart';

/// One streaming destination. Server URLs are editable in the app.
class Destination {
  Destination(this.id, this.name, String defaultUrl, this.hint, {this.enabled = false})
      : url = TextEditingController(text: defaultUrl);

  final String id;
  final String name;
  final String hint;
  bool enabled;
  final TextEditingController url;
  final TextEditingController key = TextEditingController();

  void dispose() {
    url.dispose();
    key.dispose();
  }
}

List<Destination> defaultDestinations() => [
      Destination('youtube', 'YouTube', 'rtmps://a.rtmps.youtube.com:443/live2',
          'Stream key: YouTube Studio > Go live', enabled: true),
      Destination('twitch', 'Twitch', 'rtmp://live.twitch.tv/app',
          'Stream key: Twitch Creator Dashboard > Settings > Stream'),
      Destination('kick', 'Kick', 'rtmps://fa723fc1b171.global-contribute.live-video.net:443/app',
          'Copy both values from Kick: Channel > Stream URL and Key'),
      Destination('custom', 'Custom server', '', 'Any RTMP or RTMPS server'),
    ];
