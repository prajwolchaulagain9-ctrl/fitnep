import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ui/fitnep_ui.dart';

/// The narrow page used before sign-in, during set-up, for legal documents
/// and for a single message: one column at most [AppLayout.formWidth] wide,
/// centred on the screen unless [alignment] says otherwise.
///
/// Pages inside a workspace use a `Scaffold` with `FitAppBar` and
/// `FitPageList` or `FitPageScroll` instead.
class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    this.title,
    this.alignment = Alignment.center,
    this.padding = AppLayout.formPagePadding,
    required this.child,
  });

  final String? title;
  final Widget child;
  final AlignmentGeometry alignment;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          Theme.of(context).appBarTheme.systemOverlayStyle ??
          SystemUiOverlayStyle.dark,
      child: Scaffold(
        appBar: title == null ? null : FitAppBar(title: title!),
        body: SafeArea(
          child: Align(
            alignment: alignment,
            child: SingleChildScrollView(
              padding: padding,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayout.formWidth,
                ),
                child: SizedBox(width: double.infinity, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
