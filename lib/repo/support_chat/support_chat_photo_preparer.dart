import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as image;

import '../../model/client/client_photo.dart';
import '../../model/support_chat/support_chat_attachment_draft.dart';

const maxChatPhotoSourceBytes = 32 * 1024 * 1024;
// Bound the source decode, including formats the gallery cannot downscale.
const _maxSourcePixels = 32 * 1024 * 1024;
const _maxUploadPixels = 16000000;
// A single 8-bit RGBA frame at this size fits within the chat upload limit.
const _convertedEdge = 1080;

Future<ClientPhoto?> prepareSupportChatPhoto(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > maxChatPhotoSourceBytes) return null;
  try {
    return await _prepareWithPlatformCodec(bytes);
  } catch (_) {
    // The installed image library covers formats such as TIFF that the
    // platform decoder may not support.
    final png = await compute(_convertWithImageLibrary, bytes);
    return png == null || png.length > maxSupportChatAttachmentBytes
        ? null
        : (bytes: png, format: ClientPhotoFormat.png);
  }
}

Future<ClientPhoto?> _prepareWithPlatformCodec(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final pixels = descriptor.width * descriptor.height;
      if (pixels <= 0 || pixels > _maxSourcePixels) return null;
      final (width, height) = _fitFrame(descriptor.width, descriptor.height);
      final codec = await descriptor.instantiateCodec(
        targetWidth: width,
        targetHeight: height,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final format = ClientPhotoFormat.fromBytes(
            bytes,
            maxBytes: maxSupportChatAttachmentBytes,
          );
          if (format != null &&
              pixels <= _maxUploadPixels &&
              codec.frameCount == 1) {
            return (bytes: bytes, format: format);
          }
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null ||
              data.lengthInBytes > maxSupportChatAttachmentBytes) {
            return null;
          }
          return (
            bytes: data.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            ),
            format: ClientPhotoFormat.png,
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Uint8List? _convertWithImageLibrary(Uint8List bytes) {
  try {
    final decoder = image.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (info == null ||
        info.width <= 0 ||
        info.height <= 0 ||
        info.width * info.height > _maxSourcePixels) {
      return null;
    }
    final decoded = decoder!.decodeFrame(0);
    if (decoded == null) return null;
    final oriented = image.bakeOrientation(decoded);
    final (width, height) = _fitFrame(oriented.width, oriented.height);
    final resized = width == oriented.width && height == oriented.height
        ? oriented
        : image.copyResize(oriented, width: width, height: height);
    return image.encodePng(
      resized.convert(format: image.Format.uint8, numChannels: 4),
      singleFrame: true,
    );
  } catch (_) {
    return null;
  }
}

(int, int) _fitFrame(int width, int height) {
  final scale = math.min(1.0, _convertedEdge / math.max(width, height));
  return (
    math.max(1, (width * scale).round()),
    math.max(1, (height * scale).round()),
  );
}
