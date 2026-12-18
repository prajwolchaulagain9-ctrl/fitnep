class ProgressPhoto {
  const ProgressPhoto({required this.id, required this.recordedAt});

  factory ProgressPhoto.fromJson(Object? json) {
    if (json case {'id': final String id, 'recorded_at': final String date}
        when id.isNotEmpty) {
      final recordedAt = DateTime.tryParse(date);
      if (recordedAt != null) {
        return ProgressPhoto(id: id, recordedAt: recordedAt);
      }
    }
    throw const FormatException('Invalid progress photo record.');
  }

  final String id;
  final DateTime recordedAt;
}
