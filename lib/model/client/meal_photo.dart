import 'dart:math';
import 'dart:typed_data';

import 'client_meals.dart';

const maxMealPhotoBytes = 512 * 1024;
const mealPhotoFileMessage = 'Choose a JPEG, PNG or WebP photo up to 512 KiB.';

enum MealPhotoFormat {
  jpeg('image/jpeg'),
  png('image/png'),
  webp('image/webp');

  const MealPhotoFormat(this.contentType);

  final String contentType;

  static MealPhotoFormat? fromBytes(Uint8List bytes) {
    if (bytes.length > maxMealPhotoBytes) return null;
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

class MealPhotoUpload {
  const MealPhotoUpload._(this.id, this.meal, this.format, this.bytes);

  factory MealPhotoUpload({
    String? id,
    required ScheduledMealIdentity meal,
    required Uint8List bytes,
  }) {
    final format = MealPhotoFormat.fromBytes(bytes);
    if (format == null) {
      throw const MealPhotoFailure(
        MealPhotoFailureKind.invalidPhoto,
        mealPhotoFileMessage,
      );
    }
    if (id != null && !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(id)) {
      throw const MealPhotoFailure(
        MealPhotoFailureKind.invalidRequest,
        'Invalid meal photo upload ID.',
      );
    }
    return MealPhotoUpload._(
      id ?? _newId(),
      meal,
      format,
      Uint8List.fromList(bytes).asUnmodifiableView(),
    );
  }

  final String id;
  final ScheduledMealIdentity meal;
  final MealPhotoFormat format;
  final Uint8List bytes;

  static String _newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}

class MealPhoto {
  const MealPhoto._(this.id, this.recordedAt, this.format, this.meal);

  factory MealPhoto.fromJson(Object? json) {
    if (json
        case {
          'id': final String id,
          'recorded_at': final String rawRecordedAt,
          'details': final Map<String, dynamic> details,
        }
        when id.isNotEmpty) {
      final recordedAt = DateTime.tryParse(rawRecordedAt);
      final format = MealPhotoFormat.values
          .where((format) => format.contentType == details['content_type'])
          .firstOrNull;
      if (recordedAt != null && format != null) {
        return MealPhoto._(
          id,
          recordedAt,
          format,
          details.containsKey('plan_id')
              ? scheduledMealIdentityFromJson(details)
              : null,
        );
      }
    }
    throw const FormatException('Invalid meal photo record.');
  }

  final String id;
  final DateTime recordedAt;
  final MealPhotoFormat format;
  final ScheduledMealIdentity? meal;
}

typedef MealPhotoPage = ({List<MealPhoto> records, String? nextCursor});

enum MealPhotoFailureKind {
  invalidPhoto,
  invalidRequest,
  sharingRequired,
  sessionExpired,
  accessDenied,
  notFound,
  conflict,
  connection,
  unavailable,
  invalidResponse,
  queueStorage,
}

class MealPhotoFailure implements Exception {
  const MealPhotoFailure(this.kind, this.message);

  static const sharingRequired = MealPhotoFailure(
    MealPhotoFailureKind.sharingRequired,
    'Enable Share meal photos in Privacy preferences to upload a meal photo.',
  );

  final MealPhotoFailureKind kind;
  final String message;

  bool get retryable =>
      kind == MealPhotoFailureKind.connection ||
      kind == MealPhotoFailureKind.unavailable;

  @override
  String toString() => message;
}
