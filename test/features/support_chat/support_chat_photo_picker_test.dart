import 'dart:typed_data';

import 'package:fitnep/model/client/client_photo.dart';
import 'package:fitnep/repo/support_chat/support_chat_attachment_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';

class _Picker extends Fake implements ImagePicker {
  _Picker(this.file);

  final XFile file;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async => file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final photo = image.Image(width: 8, height: 6, numChannels: 3);
  final animated = image.Image.from(photo)..addFrame(image.Image.from(photo));

  test('uses JPEG bytes when Android keeps a PNG file name', () async {
    final data = image.encodeJpg(photo);
    final picker = SupportChatAttachmentPicker(
      _Picker(XFile.fromData(data, path: 'scaled_22.png')),
    );
    final draft = await picker.pick(SupportChatAttachmentSource.photos);
    expect(draft?.details.fileName, 'scaled_22.jpg');
    expect(draft?.details.contentType, 'image/jpeg');
    expect(draft?.bytes, data);
  });

  for (final (filename, data) in [
    ('meal.gif', image.encodeGif(animated)),
    ('meal.bmp', image.encodeBmp(photo)),
    ('meal.tiff', image.encodeTiff(photo)),
  ]) {
    test('converts $filename to a chat-compatible PNG', () async {
      final picker = SupportChatAttachmentPicker(
        _Picker(XFile.fromData(data, path: filename)),
      );
      final draft = await picker.pick(SupportChatAttachmentSource.photos);
      expect(draft?.details.fileName, 'meal.png');
      expect(draft?.details.contentType, 'image/png');
      expect(ClientPhotoFormat.fromBytes(draft!.bytes), ClientPhotoFormat.png);
      expect(image.decodePng(draft.bytes)?.width, 8);
    });
  }

  test('rejects invalid image data before opening the preview', () async {
    final picker = SupportChatAttachmentPicker(
      _Picker(
        XFile.fromData(Uint8List.fromList([1, 2, 3, 4]), path: 'bad.png'),
      ),
    );
    await expectLater(
      picker.pick(SupportChatAttachmentSource.photos),
      throwsFormatException,
    );
  });
}
