import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../model/support_chat/support_chat_attachment_draft.dart';
import '../client/client_photo_picker.dart';
import '../packages/package_repository.dart' show newPackageRequestId;

enum SupportChatAttachmentSource { photos, camera, pdf }

final supportChatAttachmentPickerProvider =
    Provider<SupportChatAttachmentPicker>(
      (ref) => SupportChatAttachmentPicker(ImagePicker()),
    );

class SupportChatAttachmentPicker {
  SupportChatAttachmentPicker(this._images);

  final ImagePicker _images;

  bool get supportsCamera => _images.supportsImageSource(ImageSource.camera);

  Future<SupportChatAttachmentDraft?> pick(
    SupportChatAttachmentSource source,
  ) async {
    final isDocument = source == SupportChatAttachmentSource.pdf;
    final file = isDocument
        ? await openFile(
            acceptedTypeGroups: const [
              XTypeGroup(
                label: 'PDF or text file',
                extensions: ['pdf', 'txt'],
                mimeTypes: ['application/pdf', 'text/plain'],
                uniformTypeIdentifiers: ['com.adobe.pdf', 'public.plain-text'],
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
    final name = file.name.trim();
    final type = switch (name.split('.').last.toLowerCase()) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'pdf' => 'application/pdf',
      'txt' => 'text/plain',
      _ => null,
    };
    final invalid = FormatException(
      isDocument
          ? 'Choose a PDF up to 5 MiB or a text file up to 128 KiB.'
          : 'Choose a JPEG, PNG or WebP photo up to 5 MiB.',
    );
    final size = await file.length();
    if (!name.contains('.') ||
        type == null ||
        (type == 'application/pdf' || type == 'text/plain') != isDocument ||
        size < 1 ||
        size >
            (type == 'text/plain'
                ? 128 * 1024
                : maxSupportChatAttachmentBytes)) {
      throw invalid;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, size)) {
      if (bytes.length + chunk.length > size) throw invalid;
      bytes.add(chunk);
    }
    if (bytes.length != size) throw invalid;
    return SupportChatAttachmentDraft(
      fileName: name,
      contentType: type,
      bytes: bytes.takeBytes(),
      requestId: newPackageRequestId(),
    );
  }
}

String supportChatAttachmentPickerError(
  Object error,
  SupportChatAttachmentSource source,
) {
  if (error is FormatException) return error.message;
  if (source == SupportChatAttachmentSource.pdf) {
    return 'Could not open that document. Please try again.';
  }
  return clientPhotoPickerError(error);
}
