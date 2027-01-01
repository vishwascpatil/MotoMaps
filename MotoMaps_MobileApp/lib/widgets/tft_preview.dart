import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../services/map_frame_encoder.dart';

class TftPreview extends StatefulWidget {
  final Uint8List? indexBuffer;
  final double size;

  const TftPreview({
    super.key,
    required this.indexBuffer,
    this.size = 220,
  });

  @override
  State<TftPreview> createState() => _TftPreviewState();
}

class _TftPreviewState extends State<TftPreview> {
  ui.Image? _image;
  int _decodeSeq = 0;

  @override
  void initState() {
    super.initState();
    _decode(widget.indexBuffer);
  }

  @override
  void didUpdateWidget(covariant TftPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.indexBuffer, widget.indexBuffer)) {
      _decode(widget.indexBuffer);
    }
  }

  void _decode(Uint8List? indices) {
    if (indices == null || indices.length != MapFrameEncoder.pixelCount) {
      return;
    }
    final seq = ++_decodeSeq;
    final rgba = MapFrameEncoder.indexBufferToRgba(indices);
    ui.decodeImageFromPixels(
      rgba,
      MapFrameEncoder.width,
      MapFrameEncoder.height,
      ui.PixelFormat.rgba8888,
      (ui.Image img) {
        if (!mounted || seq != _decodeSeq) {
          img.dispose();
          return;
        }
        final old = _image;
        setState(() {
          _image = img;
        });
        old?.dispose();
      },
    );
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: widget.size + 20,
      height: widget.size + 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: AppColors.darkBlueGradient,
        border: Border.all(color: const Color(0xFFBFDBFE), width: 2.5),
        boxShadow: [
          BoxShadow(
            color: AppColors.midnightNavy.withValues(alpha: 0.16),
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
          BoxShadow(
            color: AppColors.primaryBlue.withValues(alpha: 0.14),
            blurRadius: 28,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: ClipOval(
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: _image != null
              ? RawImage(
                  image: _image,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                )
              : Container(
                  color: const Color(0xFF080A0E),
                  alignment: Alignment.center,
                  child: const Text(
                    'MOTOMAPS',
                    style: TextStyle(
                      color: Colors.white54,
                      letterSpacing: 2,
                      fontSize: 12,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
