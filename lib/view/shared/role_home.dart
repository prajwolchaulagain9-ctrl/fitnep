import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../model/shared/nepal_time.dart';
import '../../widgets/ui/fitnep_ui.dart';

/// The frame of every role's Home: the shared top bar, the role's bottom
/// tabs, pull to refresh and one centred, scrolling column. A second tap on
/// the Home tab scrolls back to the top.
class RoleHomeScaffold extends StatefulWidget {
  const RoleHomeScaffold({
    required this.appBar,
    required this.tabBar,
    required this.onRefresh,
    required this.children,
    super.key,
  });

  /// A `RoleDashboardAppBar`.
  final PreferredSizeWidget appBar;

  /// The role's bottom bar; pass the callback on as `onReselect`.
  final Widget Function(VoidCallback onReselect) tabBar;
  final RefreshCallback onRefresh;
  final List<Widget> children;

  @override
  State<RoleHomeScaffold> createState() => _RoleHomeScaffoldState();
}

class _RoleHomeScaffoldState extends State<RoleHomeScaffold> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(0);
    } else {
      _scrollController.animateTo(
        0,
        duration: AppMotion.medium,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.appBar,
    bottomNavigationBar: widget.tabBar(_scrollToTop),
    body: FitPageList(
      controller: _scrollController,
      onRefresh: widget.onRefresh,
      children: widget.children,
    ),
  );
}

/// The greeting for the time of day in Nepal at [instant], whatever time zone
/// the phone uses.
String nepalGreeting(DateTime instant) =>
    switch (nepalWallClock(instant).hour) {
      >= 5 && < 12 => 'Good morning',
      >= 12 && < 17 => 'Good afternoon',
      >= 17 && < 21 => 'Good evening',
      _ => 'Good night',
    };

/// The compact time-of-day greeting shared by Home and login.
class RoleGreeting extends StatefulWidget {
  const RoleGreeting({
    required this.name,
    required this.greetingKey,
    this.now = DateTime.now,
    this.onLoginTap,
    super.key,
  });

  /// The person's first name, or null while it is unknown.
  final String? name;
  final Key greetingKey;

  /// Enables the interactive marquee when the greeting leads to login.
  final VoidCallback? onLoginTap;

  /// The current time; tests replace it.
  final DateTime Function() now;

  @override
  State<RoleGreeting> createState() => _RoleGreetingState();
}

class _RoleGreetingState extends State<RoleGreeting> {
  late final AppLifecycleListener _lifecycle;
  Timer? _hourChange;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _scheduleHourChange();
  }

  @override
  void didUpdateWidget(RoleGreeting oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.now != oldWidget.now ||
        (widget.onLoginTap == null) != (oldWidget.onLoginTap == null)) {
      _scheduleHourChange();
    }
  }

  void _refresh() => setState(_scheduleHourChange);

  void _scheduleHourChange() {
    _hourChange?.cancel();
    if (widget.onLoginTap == null) return;

    final now = nepalWallClock(widget.now());
    final nextHour = DateTime.utc(now.year, now.month, now.day, now.hour + 1);
    _hourChange = Timer(nextHour.difference(now), _refresh);
  }

  @override
  void dispose() {
    _hourChange?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Changes when another page covers Home or is closed again, which builds
    // this greeting with the current time.
    TickerMode.valuesOf(context);
    final time = nepalGreeting(widget.now());
    final greeting = widget.name == null ? time : '$time, ${widget.name}';
    if (widget.onLoginTap case final onTap?) {
      return _LoginGreeting(
        greeting: greeting,
        textKey: widget.greetingKey,
        onTap: onTap,
      );
    }
    return GradientHeader(
      padding: _greetingPadding,
      child: Text(
        '👋 $greeting',
        // The wave is decoration; screen readers read the greeting only.
        semanticsLabel: greeting,
        key: widget.greetingKey,
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );
  }
}

const _greetingPadding = EdgeInsets.symmetric(
  horizontal: AppSpacing.lg,
  vertical: AppSpacing.md,
);

class _LoginGreeting extends StatefulWidget {
  const _LoginGreeting({
    required this.greeting,
    required this.textKey,
    required this.onTap,
  });

  final String greeting;
  final Key textKey;
  final VoidCallback onTap;

  @override
  State<_LoginGreeting> createState() => _LoginGreetingState();
}

class _LoginGreetingState extends State<_LoginGreeting>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _prompt = 'Please log in to your FitNep account.';
  static const _pixelsPerSecond = 45;
  static const _pause = Duration(seconds: 1);
  static const _leftFadeEnd = .06;
  static const _rightFadeStart = .94;
  late final _scroll = AnimationController(vsync: this);
  final _pressedPointers = <int>{};
  Duration? _period;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _resume();
    } else {
      _scroll.stop();
    }
  }

  void _updatePeriod(Duration? period) {
    if (period == _period) return;
    _period = period;
    _scroll.stop();
    _resume();
  }

  void _resume() {
    if (_period case final period?
        when _foreground && _pressedPointers.isEmpty) {
      _scroll.repeat(period: period);
    }
  }

  void _release(PointerEvent event) {
    if (_pressedPointers.remove(event.pointer)) _resume();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final greeting = '${widget.greeting}.';
    final heading = greeting;
    final headingStyle = theme.textTheme.headlineLarge?.copyWith(
      color: theme.colorScheme.primary,
    );
    final promptStyle = theme.textTheme.bodyLarge;
    final headingSize = headingStyle?.fontSize;
    final wrapText =
        MediaQuery.disableAnimationsOf(context) ||
        (headingSize != null &&
            MediaQuery.textScalerOf(context).scale(headingSize) > headingSize);
    if (wrapText) _updatePeriod(null);
    return Semantics(
      button: true,
      label: '$greeting $_prompt',
      onTap: widget.onTap,
      excludeSemantics: true,
      child: Listener(
        onPointerDown: (event) {
          _pressedPointers.add(event.pointer);
          _scroll.stop();
        },
        onPointerUp: _release,
        onPointerCancel: _release,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: AppRadius.medium,
            onTap: widget.onTap,
            child: wrapText
                ? _copy(heading, headingStyle, promptStyle)
                : _marquee(context, heading, headingStyle, promptStyle),
          ),
        ),
      ),
    );
  }

  Widget _copy(
    String heading,
    TextStyle? headingStyle,
    TextStyle? promptStyle, {
    bool singleLine = false,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        heading,
        key: widget.textKey,
        style: headingStyle,
        textAlign: TextAlign.center,
        maxLines: singleLine ? 1 : null,
        softWrap: !singleLine,
      ),
      const SizedBox(height: AppSpacing.xxs),
      Text(
        _prompt,
        style: promptStyle,
        textAlign: TextAlign.center,
        maxLines: singleLine ? 1 : null,
        softWrap: !singleLine,
      ),
    ],
  );

  Size _measure(BuildContext context, String text, TextStyle? style) {
    final defaults = DefaultTextStyle.of(context);
    var effectiveStyle = defaults.style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      effectiveStyle = effectiveStyle.merge(
        const TextStyle(fontWeight: FontWeight.bold),
      );
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: effectiveStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      textHeightBehavior: defaults.textHeightBehavior,
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  Widget _marquee(
    BuildContext context,
    String heading,
    TextStyle? headingStyle,
    TextStyle? promptStyle,
  ) {
    final headlineSize = _measure(context, heading, headingStyle);
    final promptSize = _measure(context, _prompt, promptStyle);
    final width = math.max(headlineSize.width, promptSize.width).ceilToDouble();
    final height = headlineSize.height + AppSpacing.xxs + promptSize.height;
    final visible = TickerMode.valuesOf(context).enabled;
    final maskColor = Theme.of(context).colorScheme.onSurface;
    final clearMask = maskColor.withValues(alpha: 0);

    return LayoutBuilder(
      builder: (context, constraints) {
        if (width <= constraints.maxWidth) {
          _updatePeriod(null);
          return _copy(heading, headingStyle, promptStyle);
        }
        // Keep the last character inside the opaque part of the mask at the stop.
        final distance = width - constraints.maxWidth * _rightFadeStart;
        final travel = Duration(
          microseconds: math.max(
            1,
            (distance / _pixelsPerSecond * Duration.microsecondsPerSecond)
                .round(),
          ),
        );
        final resetMidpoint = travel + _pause * 2 + AppMotion.fast;
        final period = resetMidpoint + AppMotion.fast;
        _updatePeriod(visible ? period : null);

        return SizedBox(
          height: height,
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _scroll,
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: width,
                maxWidth: width,
                child: _copy(
                  heading,
                  headingStyle,
                  promptStyle,
                  singleLine: true,
                ),
              ),
              builder: (context, child) {
                final elapsed = _scroll.value * period.inMicroseconds;
                final outbound =
                    (elapsed - _pause.inMicroseconds) / travel.inMicroseconds;
                final reset = elapsed - resetMidpoint.inMicroseconds;
                final fade = reset.abs() / AppMotion.fast.inMicroseconds;
                final opacity = AppMotion.easeInOut.transform(
                  fade.clamp(0.0, 1.0),
                );
                // Jump to the start at the fully transparent point of the fade.
                final offset = reset < 0
                    ? _easeTravel(distance, outbound.clamp(0.0, 1.0))
                    : 0.0;
                final centerMask = maskColor.withValues(alpha: opacity);
                return ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) {
                    // Fade the leading edge only as the text moves past it.
                    final fadeWidth = math.max(
                      1.0,
                      bounds.width * _leftFadeEnd,
                    );
                    final leftAlpha =
                        opacity * (1 - (offset / fadeWidth).clamp(0.0, 1.0));
                    return LinearGradient(
                      colors: [
                        maskColor.withValues(alpha: leftAlpha),
                        centerMask,
                        centerMask,
                        clearMask,
                      ],
                      stops: const [0.0, _leftFadeEnd, _rightFadeStart, 1.0],
                    ).createShader(bounds);
                  },
                  child: Transform.translate(
                    offset: Offset(-offset, 0),
                    child: child,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  static double _easeTravel(double distance, double progress) {
    final offset = distance * progress;
    final edge = math.min(
      distance / 2,
      _pixelsPerSecond * AppMotion.fast.inMilliseconds / 1000,
    );
    // Ease into and out of the constant-speed reading portion of the marquee.
    final remaining = distance - offset;
    if (offset < edge) return edge * _easeEdge(offset / edge);
    if (remaining < edge) return distance - edge * _easeEdge(remaining / edge);
    return offset;
  }

  static double _easeEdge(double t) => t * t * (2 - t);
}
