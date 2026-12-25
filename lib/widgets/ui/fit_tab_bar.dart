import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../view/theme/app_theme.dart';
import '../../view/theme/app_tokens.dart';

/// One destination in a [FitTabBar].
class FitTabItem {
  const FitTabItem({
    required this.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.badgeCount = 0,
    this.badgeDescription = 'unread',
  });

  final Key key;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// A count shown on the icon, such as unread notifications. Hidden at 0
  /// and shown as "99+" above 99.
  final int badgeCount;

  /// Read after the count by screen readers ("Notifications, 3 unread").
  final String badgeDescription;

  String get semanticLabel =>
      badgeCount > 0 ? '$label, $badgeCount $badgeDescription' : label;
}

/// The key of the count badge drawn on the tab with [tabKey].
Key fitTabBadgeKey(Key tabKey) => ValueKey(('fit_tab_badge', tabKey));

/// The key of the pill behind the selected tab.
const fitTabIndicatorKey = ValueKey('fit_tab_indicator');

/// How much larger the selected tab's icon is drawn.
const fitTabSelectedIconScale = 1.12;

/// The pill-style bottom bar used by role workspaces. Labels scale down
/// instead of overflowing, so five tabs fit at 320 px with large text.
///
/// The pill slides to a newly selected tab while its icon grows and the
/// previous icon shrinks back. Only painting changes, never the layout. Every
/// tab page draws its own bar, so a tapped bar hands over what it shows and the
/// bar of the opened page continues from there, also in the middle of a move.
class FitTabBar extends StatefulWidget {
  const FitTabBar({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    super.key,
  });

  final List<FitTabItem> items;

  /// The selected tab, or -1 on a page that is not a tab.
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<FitTabBar> createState() => _FitTabBarState();
}

/// What the bar shows at one moment.
class _TabBarLook {
  const _TabBarLook(this.position, this.pill, this.emphasis);

  /// Nothing moving: the pill on [selected], or no pill when it is negative.
  _TabBarLook.still(int selected, int count)
    : position = selected < 0 ? 0 : selected.toDouble(),
      pill = selected < 0 ? 0 : 1,
      emphasis = [for (var i = 0; i < count; i++) i == selected ? 1 : 0];

  /// The pill's place in tab widths: 1.5 is halfway from tab 1 to tab 2.
  final double position;

  /// The pill's opacity.
  final double pill;

  /// How far each icon has grown, from 0 to 1.
  final List<double> emphasis;

  /// How much of tab [index] the pill covers, which decides its ink so that a
  /// label is readable while the pill passes.
  double cover(int index) =>
      pill * (1 - (position - index).abs()).clamp(0.0, 1.0);

  static _TabBarLook lerp(_TabBarLook from, _TabBarLook to, double t) {
    // A pill that appears or disappears fades in place.
    final position = from.pill == 0
        ? to.position
        : to.pill == 0
        ? from.position
        : lerpDouble(from.position, to.position, t)!;
    return _TabBarLook(position, lerpDouble(from.pill, to.pill, t)!, [
      for (final (index, end) in to.emphasis.indexed)
        lerpDouble(from.emphasis[index], end, t)!,
    ]);
  }
}

/// What a tapped bar showed, for the bar of the page that the tap opens.
typedef _TabBarHandover = ({List<Key> tabs, int target, _TabBarLook look});

/// One pending handover per navigator. The next bar always clears it.
final _handovers = Expando<_TabBarHandover>();

class _FitTabBarState extends State<FitTabBar>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.tabBar,
    value: 1,
  );
  late _TabBarLook _from;
  late _TabBarLook _to;
  bool _started = false;

  _TabBarLook get _look => _TabBarLook.lerp(
    _from,
    _to,
    AppMotion.tabBarCurve.transform(_controller.value),
  );

  List<Key> get _tabKeys => [for (final item in widget.items) item.key];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _from = _to = _TabBarLook.still(widget.selectedIndex, widget.items.length);
    final navigator = Navigator.maybeOf(context);
    if (navigator == null) return;
    final handover = _handovers[navigator];
    _handovers[navigator] = null;
    if (handover != null &&
        handover.target == widget.selectedIndex &&
        listEquals(handover.tabs, _tabKeys)) {
      _moveFrom(handover.look);
    }
  }

  @override
  void didUpdateWidget(FitTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final count = widget.items.length;
    if (oldWidget.items.length != count) {
      _controller.value = 1;
      _from = _to = _TabBarLook.still(widget.selectedIndex, count);
    } else if (oldWidget.selectedIndex != widget.selectedIndex) {
      final shown = _look;
      _to = _TabBarLook.still(widget.selectedIndex, count);
      _moveFrom(shown);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _moveFrom(_TabBarLook look) {
    _from = look;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  void _select(int index) {
    if (index != widget.selectedIndex) {
      if (Navigator.maybeOf(context) case final navigator?) {
        _handovers[navigator] = (tabs: _tabKeys, target: index, look: _look);
      }
    }
    widget.onSelected(index);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppLayout.tabBarWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final look = _look;
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: _Pill(look: look, count: widget.items.length),
                      ),
                      Row(
                        children: [
                          for (final (index, item) in widget.items.indexed)
                            _FitTab(
                              key: item.key,
                              item: item,
                              selected: index == widget.selectedIndex,
                              cover: look.cover(index),
                              emphasis: look.emphasis[index],
                              onPressed: () => _select(index),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The filled shape behind the selected tab. All tabs are equally wide,
/// whatever their label, so its place follows from the tab's index.
class _Pill extends StatelessWidget {
  const _Pill({required this.look, required this.count});

  final _TabBarLook look;
  final int count;

  @override
  Widget build(BuildContext context) {
    if (look.pill == 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fill = theme.brightness == Brightness.dark
        ? colors.primaryContainer
        : colors.primary;
    return Align(
      alignment: AlignmentDirectional(
        count < 2 ? 0 : look.position / (count - 1) * 2 - 1,
        0,
      ),
      child: FractionallySizedBox(
        widthFactor: 1 / count,
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: DecoratedBox(
            key: fitTabIndicatorKey,
            decoration: BoxDecoration(
              color: fill.withValues(alpha: fill.a * look.pill),
              borderRadius: AppRadius.large,
            ),
          ),
        ),
      ),
    );
  }
}

class _FitTab extends StatelessWidget {
  const _FitTab({
    required this.item,
    required this.selected,
    required this.cover,
    required this.emphasis,
    required this.onPressed,
    super.key,
  });

  final FitTabItem item;
  final bool selected;

  /// How much of the tab the pill covers, from 0 to 1.
  final double cover;

  /// How far the icon has grown, from 0 to 1.
  final double emphasis;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Semantics(
          selected: selected,
          button: true,
          label: item.semanticLabel,
          excludeSemantics: true,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              foregroundColor: Color.lerp(
                colors.onSurfaceVariant,
                AppTheme.selectedTabForeground(colors),
                cover,
              ),
              // The bar animates the ink itself, in step with the pill.
              animationDuration: Duration.zero,
              minimumSize: const Size(0, 56),
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
              shape: const RoundedRectangleBorder(
                borderRadius: AppRadius.large,
              ),
              textStyle: theme.textTheme.labelSmall?.copyWith(
                letterSpacing: 0,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _badged(
                  Transform.scale(
                    scale: 1 + (fitTabSelectedIconScale - 1) * emphasis,
                    child: Icon(
                      selected ? item.selectedIcon : item.icon,
                      size: 24,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(item.label, maxLines: 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _badged(Widget icon) {
    if (item.badgeCount <= 0) return icon;
    return Badge.count(
      key: fitTabBadgeKey(item.key),
      count: item.badgeCount,
      maxCount: 99,
      child: icon,
    );
  }
}
