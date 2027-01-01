import 'dart:math';
import 'dart:typed_data';

const maxClientPhotoBytes = 512 * 1024;
const clientPhotoFileMessage =
    'Choose a JPEG, PNG or WebP photo up to 512 KiB.';

enum ClientPhotoFormat {
  jpeg('image/jpeg'),
  png('image/png'),
  webp('image/webp');

  const ClientPhotoFormat(this.contentType);

  final String contentType;

  static ClientPhotoFormat? fromBytes(
    Uint8List bytes, {
    int maxBytes = maxClientPhotoBytes,
  }) {
    if (bytes.length > maxBytes) return null;
    if (_matches(bytes, 0, const [0xff, 0xd8, 0xff])) return jpeg;
    if (_matches(bytes, 0, const [
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
    ])) {
      return png;
    }
    if (_matches(bytes, 0, const [0x52, 0x49, 0x46, 0x46]) &&
        _matches(bytes, 8, const [0x57, 0x45, 0x42, 0x50])) {
      return webp;
    }
    return null;
  }

  static bool _matches(Uint8List bytes, int offset, List<int> signature) {
    if (bytes.length < offset + signature.length) return false;
    for (var index = 0; index < signature.length; index++) {
      if (bytes[offset + index] != signature[index]) return false;
    }
    return true;
  }
}

typedef ClientPhoto = ({Uint8List bytes, ClientPhotoFormat format});

String newClientPhotoUploadId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
