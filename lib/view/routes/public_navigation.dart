import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

final _openingFrom = Expando<bool>();

extension PublicNavigation on BuildContext {
  Future<void> pushPublic(String location) async {
    final route = ModalRoute.of(this);
    if (route == null) {
      await push(location);
      return;
    }
    if (!route.isCurrent || _openingFrom[route] == true) return;
    _openingFrom[route] = true;
    // The navigator takes over hit testing once the destination is on screen.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _openingFrom[route] = null,
    );
    await push(location);
  }

  Future<void> pushPublicNamed(
    String name, {
    Map<String, String> pathParameters = const {},
  }) => pushPublic(namedLocation(name, pathParameters: pathParameters));
}
