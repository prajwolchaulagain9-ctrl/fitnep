import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fitnep/constants/app_assets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _capture = GlobalKey();
bool _fontsLoaded = false;

Future<void> loadAuthCaptureFonts() async {
  if (_fontsLoaded) return;
  final configFile = File('.dart_tool/package_config.json');
  final config = jsonDecode(await configFile.readAsString()) as Map;
  final package = (config['packages'] as List).cast<Map>().firstWhere(
    (package) => package['name'] == 'flutter',
  );
  final flutterUri = configFile.absolute.uri.resolve(
    package['rootUri'] as String,
  );
  final sdk = Directory.fromUri(flutterUri).parent.parent;
  final fonts = '${sdk.path}/bin/cache/artifacts/material_fonts';
  final roboto = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(
      File('$fonts/Roboto-$weight.ttf')
          .readAsBytes()
          .then(ByteData.sublistView),
    );
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(
      File('$fonts/MaterialIcons-Regular.otf')
          .readAsBytes()
          .then(ByteData.sublistView),
    );
  await icons.load();
  final inter = FontLoader('Inter')
    ..addFont(
      File('lib/view/assets/fonts/Inter-Variable.ttf')
          .readAsBytes()
          .then(ByteData.sublistView),
    );
  await inter.load();
  _fontsLoaded = true;
}

Widget authCaptureBoundary(Widget child) =>
    const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')
    ? RepaintBoundary(key: _capture, child: child)
    : child;

Future<void> captureAuthUi(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('FITNEP_CAPTURE_AUTH_UI')) return;
  await tester.runAsync(() async {
    for (final asset in [
      AppAssets.transparentWordmark,
      AppAssets.himalayaLight,
      AppAssets.himalayaDark,
      AppAssets.googleLogo,
    ]) {
      await precacheImage(AssetImage(asset), _capture.currentContext!);
    }
  });
  await tester.pump(const Duration(milliseconds: 200));
  await tester.runAsync(() async {
    final boundary =
        _capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final screenshot = await boundary.toImage();
    final bytes = await screenshot.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('build/qa/authentication');
    await directory.create(recursive: true);
    await File('${directory.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    screenshot.dispose();
  });
}
