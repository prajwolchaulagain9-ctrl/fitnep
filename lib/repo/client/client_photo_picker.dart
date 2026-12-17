import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../model/client/client_photo.dart';

final clientPhotoPickerProvider = Provider<ClientPhotoPicker>(
  (ref) => ClientPhotoPicker(ImagePicker()),
);

class ClientPhotoPicker {
  ClientPhotoPicker(this._picker);

  final ImagePicker _picker;

  bool get supportsCamera => _picker.supportsImageSource(ImageSource.camera);

  Future<ClientPhoto?> pick(ImageSource source) async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 78,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    final length = await file.length();
    if (length == 0 || length > maxClientPhotoBytes) {
      throw const FormatException(clientPhotoFileMessage);
    }
    final bytes = await file.readAsBytes();
    final format = ClientPhotoFormat.fromBytes(bytes);
    if (format == null) throw const FormatException(clientPhotoFileMessage);
    await _validateImage(bytes);
    return (bytes: bytes, format: format);
  }
}

Future<void> _validateImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 256,
      targetHeight: 256,
      allowUpscaling: false,
    );
    try {
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } finally {
      codec.dispose();
    }
  } catch (_) {
    throw const FormatException(
      'Could not read this image. Choose another photo.',
    );
  }
}

String clientPhotoPickerError(Object error) => switch (error) {
  FormatException(:final message) => message,
  PlatformException(code: 'camera_access_denied') =>
    'Allow camera access in Settings or choose a photo from your gallery.',
  PlatformException(
    code: 'camera_access_restricted' || 'no_available_camera',
  ) =>
    'The camera is unavailable. Choose a photo from your gallery.',
  PlatformException(code: 'photo_access_denied') =>
    'Allow photo access in Settings or take a photo instead.',
  PlatformException(code: 'photo_access_restricted') =>
    'Photo library access is restricted on this device.',
  _ => 'Could not open that photo. Please try again.',
};
