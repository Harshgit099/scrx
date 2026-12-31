import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

enum Corner { topLeft, topRight, bottomLeft, bottomRight }

const cornerNames = {
  Corner.topLeft: 'Top left',
  Corner.topRight: 'Top right',
  Corner.bottomLeft: 'Bottom left',
  Corner.bottomRight: 'Bottom right',
};

class OverlayConfig {
  bool visible = true;
  String text = 'LIVE';
  Corner textCorner = Corner.topLeft;
  Uint8List? logoBytes;
  Corner logoCorner = Corner.topRight;
}

/// Draws the whole overlay as one transparent PNG, the same size as the video.
/// Android and iOS both lay this image on top of the captured screen,
/// so the preview in the app matches what viewers see.
Future<Uint8List> renderOverlay(OverlayConfig config, int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final shortSide = (width < height ? width : height).toDouble();
  final margin = shortSide * 0.04;

  Offset place(Corner corner, Size size) {
    final right = corner == Corner.topRight || corner == Corner.bottomRight;
    final bottom = corner == Corner.bottomLeft || corner == Corner.bottomRight;
    return Offset(
      right ? width - size.width - margin : margin,
      bottom ? height - size.height - margin : margin,
    );
  }

  var logoHeightUsed = 0.0;
  if (config.visible && config.logoBytes != null) {
    final codec = await ui.instantiateImageCodec(config.logoBytes!);
    final image = (await codec.getNextFrame()).image;
    final maxSide = shortSide * 0.22;
    final scale = maxSide / (image.width > image.height ? image.width : image.height);
    final size = Size(image.width * scale, image.height * scale);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      place(config.logoCorner, size) & size,
      Paint()..filterQuality = FilterQuality.high,
    );
    logoHeightUsed = size.height;
    image.dispose();
    codec.dispose();
  }

  if (config.visible && config.text.trim().isNotEmpty) {
    final painter = TextPainter(
      text: TextSpan(
        text: config.text.trim(),
        style: TextStyle(
          color: const Color(0xFFFFFFFF),
          fontSize: shortSide * 0.05,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: width - margin * 4);

    final pad = shortSide * 0.018;
    final box = Size(painter.width + pad * 2, painter.height + pad * 2);
    var origin = place(config.textCorner, box);
    // Keep text clear of the logo when both share a corner.
    if (logoHeightUsed > 0 && config.textCorner == config.logoCorner) {
      final top = config.textCorner == Corner.topLeft || config.textCorner == Corner.topRight;
      origin = origin.translate(0, (top ? 1 : -1) * (logoHeightUsed + pad));
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(origin & box, Radius.circular(pad)),
      Paint()..color = const Color(0x99000000),
    );
    painter.paint(canvas, origin.translate(pad, pad));
    painter.dispose();
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}
