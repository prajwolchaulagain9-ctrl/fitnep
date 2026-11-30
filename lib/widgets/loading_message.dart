import 'package:flutter/material.dart';

class LoadingMessage extends StatelessWidget {
  const LoadingMessage({super.key, required this.message, this.style});

  final String message;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(message, style: style),
        ],
      ),
    );
  }
}
