import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../client/models/client_photo.dart';
import '../models/support_chat_attachment_draft.dart';
import '../../client/data/client_photo_picker.dart';
import '../../packages/data/package_repository.dart' show newPackageRequestId;
import 'support_chat_photo_preparer.dart';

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
                label: 'Photo, PDF or text file',
                extensions: [
                  'pdf',
                  'txt',
                  'jpg',
                  'jpeg',
                  'png',
                  'webp',
                  'heic',
                  'heif',
                  'avif',
                  'gif',
                  'bmp',
                  'tif',
                  'tiff',
                  'ico',
                ],
                mimeTypes: ['application/pdf', 'text/plain', 'image/*'],
                uniformTypeIdentifiers: [
                  'com.adobe.pdf',
                  'public.plain-text',
                  'public.image',
                ],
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
    var name = file.name.trim();
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    var type = isDocument
        ? switch (extension) {
            'pdf' => 'application/pdf',
            'txt' => 'text/plain',
            _ => null,
          }
        : null;
    final invalid = switch (type) {
      'application/pdf' => const FormatException('Choose a PDF up to 5 MiB.'),
      'text/plain' => const FormatException(
        'Choose a text file up to 128 KiB.',
      ),
      _ => const FormatException(
        'This photo could not be read or is too large. Choose another photo.',
      ),
    };
    final maxBytes = switch (type) {
      'application/pdf' => maxSupportChatAttachmentBytes,
      'text/plain' => 128 * 1024,
      _ => maxChatPhotoSourceBytes,
    };
    final size = await file.length();
    if (size < 1 || size > maxBytes) throw invalid;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, size)) {
      if (bytes.length + chunk.length > size) throw invalid;
      bytes.add(chunk);
    }
    if (bytes.length != size) throw invalid;
    var data = bytes.takeBytes();
    if (type == null) {
      final photo = await prepareSupportChatPhoto(data);
      if (photo == null) throw invalid;
      final format = photo.format;
      type = format.contentType;
      data = photo.bytes;
      final suffix = format == ClientPhotoFormat.jpeg ? 'jpg' : format.name;
      // Android's picker can re-encode an image and keep its original extension.
      if (extension != suffix &&
          !(format == ClientPhotoFormat.jpeg && extension == 'jpeg')) {
        final baseName = dot < 0 ? name : name.substring(0, dot);
        name = '${baseName.isEmpty ? 'Photo' : baseName}.$suffix';
      }
    }
    return SupportChatAttachmentDraft(
      fileName: name,
      contentType: type,
      bytes: data,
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
