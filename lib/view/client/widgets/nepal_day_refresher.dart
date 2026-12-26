import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../model/shared/nepal_time.dart';

/// Calls [onRefresh] when the app is opened again and when a new Nepal day
/// starts, so "today" is never yesterday.
class NepalDayRefresher extends StatefulWidget {
  const NepalDayRefresher({
    required this.onRefresh,
    required this.child,
    super.key,
  });

  final VoidCallback onRefresh;
  final Widget child;

  @override
  State<NepalDayRefresher> createState() => _NepalDayRefresherState();
}

class _NepalDayRefresherState extends State<NepalDayRefresher> {
  late final AppLifecycleListener _lifecycle;
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        widget.onRefresh();
        _waitForMidnight();
      },
    );
    _waitForMidnight();
  }

  void _waitForMidnight() {
    final now = nepalWallClock(DateTime.now());
    // A moment later, so the server has reached the new day too.
    final next = DateTime.utc(now.year, now.month, now.day + 1, 0, 0, 5);
    _midnight?.cancel();
    _midnight = Timer(next.difference(now), () {
      widget.onRefresh();
      _waitForMidnight();
    });
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
