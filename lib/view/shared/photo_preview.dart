import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../widgets/ui/fitnep_ui.dart';

/// One uploaded photo that can be pinched to zoom. Its bytes leave the image
/// cache with the page, because client photos must not stay in memory.
class PhotoPreview extends StatefulWidget {
  const PhotoPreview({
    required this.bytes,
    required this.semanticLabel,
    this.onRetry,
    super.key,
  });

  final Uint8List bytes;
  final String semanticLabel;

  /// Offered when the bytes are not a readable image.
  final VoidCallback? onRetry;

  @override
  State<PhotoPreview> createState() => _PhotoPreviewState();
}

class _PhotoPreviewState extends State<PhotoPreview> {
  late final _image = MemoryImage(widget.bytes);

  @override
  void dispose() {
    _image.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FitCard(
    padding: EdgeInsets.zero,
    child: InteractiveViewer(
      child: Image(
        image: _image,
        height: (MediaQuery.sizeOf(context).height * .62).clamp(160.0, 520.0),
        fit: BoxFit.contain,
        semanticLabel: widget.semanticLabel,
        errorBuilder: (_, _, _) => FitErrorState(
          title: 'Could not open this photo',
          message: 'FitNep could not display the photo.',
          onRetry: widget.onRetry,
        ),
      ),
    ),
  );
}

/// The photo chosen in an upload sheet, before it is sent. The sheet evicts
/// the image when the choice changes.
class SelectedPhoto extends StatelessWidget {
  const SelectedPhoto({
    required this.bytes,
    required this.semanticLabel,
    super.key,
  });

  final Uint8List bytes;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: AppRadius.large,
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Image.memory(
        bytes,
        height: 200,
        fit: BoxFit.contain,
        semanticLabel: semanticLabel,
        errorBuilder: (_, _, _) => const Padding(
          padding: AppLayout.cardPadding,
          child: Text('Could not preview this photo.'),
        ),
      ),
    ),
  );
}
