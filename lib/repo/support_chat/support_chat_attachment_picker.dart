import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../client/client_photo_picker.dart';

enum SupportChatAttachmentSource { photos, camera, pdf }

final supportChatAttachmentPickerProvider =
    Provider<SupportChatAttachmentPicker>(
      (ref) => SupportChatAttachmentPicker(ImagePicker()),
    );

class SupportChatAttachmentPicker {
  SupportChatAttachmentPicker(this._images);

  final ImagePicker _images;

  bool get supportsCamera => _images.supportsImageSource(ImageSource.camera);

  Future<XFile?> pick(SupportChatAttachmentSource source) async {
    final isPdf = source == SupportChatAttachmentSource.pdf;
    final file = isPdf
        ? await openFile(
            acceptedTypeGroups: const [
              XTypeGroup(
                label: 'PDF',
                extensions: ['pdf'],
                mimeTypes: ['application/pdf'],
                uniformTypeIdentifiers: ['com.adobe.pdf'],
              ),
            ],
          )
        : await _images.pickImage(
            source: source == SupportChatAttachmentSource.camera
                ? ImageSource.camera
                : ImageSource.gallery,
            maxWidth: 1800,
            maxHeight: 1800,
            imageQuality: 85,
            requestFullMetadata: false,
          );
    if (file == null) return null;
    final extension = file.name.split('.').last.toLowerCase();
    final extensions = isPdf
        ? const ['pdf']
        : const ['jpg', 'jpeg', 'png', 'webp'];
    final size = await file.length();
    if (!file.name.contains('.') ||
        !extensions.contains(extension) ||
        size <= 0 ||
        size > 5 * 1024 * 1024) {
      throw FormatException(
        isPdf
            ? 'Choose a PDF up to 5 MiB.'
            : 'Choose a JPEG, PNG or WebP photo up to 5 MiB.',
      );
    }
    return file;
  }
}

String supportChatAttachmentPickerError(
  Object error,
  SupportChatAttachmentSource source,
) {
  if (error is FormatException) return error.message;
  if (source == SupportChatAttachmentSource.pdf) {
    return 'Could not open that PDF. Please try again.';
  }
  return clientPhotoPickerError(error);
}
