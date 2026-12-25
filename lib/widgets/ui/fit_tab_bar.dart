import 'dart:math' as math;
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

/// The key of the capsule that holds the tabs.
const fitTabBarCapsuleKey = ValueKey('fit_tab_bar_capsule');

/// How much larger the selected tab's icon is drawn.
const fitTabSelectedIconScale = 1.07;

const _iconSize = 24.0;

/// The floating bottom bar used by role workspaces: a capsule in which the
/// selected tab is a green pill with its icon and label, and every other tab
/// shows only its icon.
///
/// A newly selected tab expands while the previous one contracts. The capsule
/// keeps its size, and tabs share its width at every moment, so a pill or label
/// never covers another icon. Every tab page draws its own bar, so a tapped bar
/// hands over what it shows and the bar of the opened page continues from there,
/// also in the middle of a change.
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

/// How far each tab is expanded, from 0 (icon only) to 1 (selected). The sum is
/// never more than 1.
typedef _Expansion = List<double>;

/// What a tapped bar showed, for the bar of the page that the tap opens.
typedef _TabBarHandover = ({List<Key> tabs, int target, _Expansion shown});

/// One pending handover per navigator. The next bar always clears it.
final _handovers = Expando<_TabBarHandover>();

class _FitTabBarState extends State<FitTabBar>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.tabBar,
    value: 1,
  );
  late _Expansion _from;
  late _Expansion _to;
  bool _started = false;

  _Expansion get _shown {
    final t = AppMotion.tabBarCurve.transform(_controller.value);
    return [
      for (final (index, end) in _to.indexed) lerpDouble(_from[index], end, t)!,
    ];
  }

  _Expansion get _selected => [
    for (var i = 0; i < widget.items.length; i++)
      i == widget.selectedIndex ? 1 : 0,
  ];

  List<Key> get _tabKeys => [for (final item in widget.items) item.key];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _from = _to = _selected;
    final navigator = Navigator.maybeOf(context);
    if (navigator == null) return;
    final handover = _handovers[navigator];
    _handovers[navigator] = null;
    if (handover != null &&
        handover.target == widget.selectedIndex &&
        listEquals(handover.tabs, _tabKeys)) {
      _changeFrom(handover.shown);
    }
  }

  @override
  void didUpdateWidget(FitTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) {
      _controller.value = 1;
      _from = _to = _selected;
    } else if (oldWidget.selectedIndex != widget.selectedIndex) {
      final shown = _shown;
      _to = _selected;
      _changeFrom(shown);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _changeFrom(_Expansion shown) {
    _from = shown;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  void _select(int index) {
    if (index != widget.selectedIndex) {
      if (Navigator.maybeOf(context) case final navigator?) {
        _handovers[navigator] = (tabs: _tabKeys, target: index, shown: _shown);
      }
    }
    widget.onSelected(index);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelMedium!.copyWith(
      letterSpacing: 0,
      fontWeight: MediaQuery.boldTextOf(context)
          ? FontWeight.w700
          : FontWeight.w600,
    );
    final labelWidths = [
      for (final item in widget.items) _labelWidth(item.label, labelStyle),
    ];
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.md,
      ),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppLayout.tabBarWidth),
          child: DecoratedBox(
            key: fitTabBarCapsuleKey,
            decoration: ShapeDecoration(
              color: theme.cardTheme.color,
              shape: const StadiumBorder(),
              shadows: [
                BoxShadow(
                  color: theme.colorScheme.shadow.withValues(
                    alpha: theme.brightness == Brightness.dark ? .4 : .14,
                  ),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xs),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final layout = _TabLayout(constraints.maxWidth, labelWidths);
                  return AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      final shown = _shown;
                      return Row(
                        children: [
                          for (final (index, item) in widget.items.indexed)
                            _FitTab(
                              key: item.key,
                              item: item,
                              selected: index == widget.selectedIndex,
                              expansion: shown[index],
                              width: layout.width(index, shown),
                              labelWidth: layout.labelWidth(index),
                              selectedInset: layout.selectedInset(index),
                              labelStyle: labelStyle,
                              onPressed: () => _select(index),
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  double _labelWidth(String label, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  }
}

/// Divides the capsule's width. The selected tab takes what its icon and label
/// need, and always clearly more than an equal share; the others share the rest
/// equally. A label that would leave them less than [_minWidth] is drawn
/// smaller instead.
class _TabLayout {
  const _TabLayout(this.total, this.labelWidths);

  /// Everything in the selected tab except its label.
  static const _besideLabel = AppSpacing.md * 2 + _iconSize + AppSpacing.xs;

  /// The least a selected tab takes, in equal shares of the capsule.
  static const _selectedShare = 1.35;

  final double total;
  final List<double> labelWidths;

  int get _count => labelWidths.length;

  /// The narrowest an icon-only tab gets. Five tabs have less room at 320 px.
  double get _minWidth => _count > 4 ? 44 : 50;

  double _selectedWidth(int index) => math.min(
    math.max(
      labelWidths[index] + _besideLabel,
      total / _count * _selectedShare,
    ),
    math.max(0, total - _minWidth * (_count - 1)),
  );

  double labelWidth(int index) => math.max(
    0,
    math.min(labelWidths[index], _selectedWidth(index) - _besideLabel),
  );

  /// Where the icon starts when the tab is selected, so that the icon and label
  /// are centred together.
  double selectedInset(int index) =>
      AppSpacing.md +
      math.max(
        0,
        (_selectedWidth(index) - _besideLabel - labelWidth(index)) / 2,
      );

  /// The width of tab [index] between the layouts that [shown] mixes. All
  /// widths together are always [total].
  double width(int index, _Expansion shown) {
    var width = 0.0;
    var none = 1.0;
    for (final (selected, share) in shown.indexed) {
      if (share == 0) continue;
      none -= share;
      final active = _selectedWidth(selected);
      width +=
          share *
          (index == selected ? active : (total - active) / (_count - 1));
    }
    return width + none * total / _count;
  }
}

class _FitTab extends StatelessWidget {
  const _FitTab({
    required this.item,
    required this.selected,
    required this.expansion,
    required this.width,
    required this.labelWidth,
    required this.selectedInset,
    required this.labelStyle,
    required this.onPressed,
    super.key,
  });

  /// The label appears once the pill has room for most of it, and is gone
  /// before the pill closes.
  static const _labelFade = Interval(.45, 1);

  final FitTabItem item;
  final bool selected;

  /// How far the tab is expanded, from 0 to 1.
  final double expansion;
  final double width;

  /// The room for the label when the tab is selected.
  final double labelWidth;

  /// Where the icon starts when the tab is selected.
  final double selectedInset;
  final TextStyle labelStyle;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = AppTheme.selectedTab(theme.brightness);
    final ink = Color.lerp(
      theme.colorScheme.onSurfaceVariant,
      active.foreground,
      expansion,
    )!;
    // Centred on its own, then together with the label.
    final iconStart = lerpDouble(
      (width - _iconSize) / 2,
      selectedInset,
      expansion,
    )!;
    final labelOpacity = _labelFade.transform(expansion);
    return SizedBox(
      width: width,
      height: AppSizes.tapTarget,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          backgroundColor: active.fill.withValues(alpha: expansion),
          foregroundColor: ink,
          // The bar animates the colours itself, in step with the width.
          animationDuration: Duration.zero,
          minimumSize: Size.zero,
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
        ),
        child: Semantics(
          selected: selected,
          label: item.semanticLabel,
          excludeSemantics: true,
          child: SizedBox.expand(
            child: Stack(
              children: [
                PositionedDirectional(
                  start: iconStart,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _badged(
                      context,
                      Transform.scale(
                        scale: 1 + (fitTabSelectedIconScale - 1) * expansion,
                        child: Icon(
                          selected ? item.selectedIcon : item.icon,
                          size: _iconSize,
                        ),
                      ),
                    ),
                  ),
                ),
                if (labelOpacity > 0)
                  PositionedDirectional(
                    // Slides in from the icon.
                    start: iconStart + _iconSize + AppSpacing.xs * labelOpacity,
                    end: 0,
                    top: 0,
                    bottom: 0,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: AlignmentDirectional.centerStart,
                        minWidth: 0,
                        maxWidth: labelWidth,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            item.label,
                            maxLines: 1,
                            style: labelStyle.copyWith(
                              color: ink.withValues(alpha: labelOpacity),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _badged(BuildContext context, Widget icon) {
    if (item.badgeCount <= 0) return icon;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = AppTheme.selectedTab(theme.brightness);
    // Badges grow to the right. On the selected tab the label is there, so a
    // longer count moves back over the icon instead.
    final leftToRight = Directionality.of(context) == TextDirection.ltr;
    final growth = leftToRight ? _countGrowth(theme.textTheme.labelSmall) : 0;
    final badge = Badge.count(
      offset: Offset((leftToRight ? 4 : -4) - growth * expansion, -4),
      backgroundColor: Color.lerp(colors.primary, active.badge, expansion),
      textColor: Color.lerp(colors.onPrimary, active.badgeText, expansion),
      key: fitTabBadgeKey(item.key),
      count: item.badgeCount,
      maxCount: 99,
      child: icon,
    );
    // The bar has a fixed height, so a larger count would cover the label.
    return MediaQuery.withNoTextScaling(child: badge);
  }

  /// How much wider the count is than a badge with one digit.
  double _countGrowth(TextStyle? style) {
    const oneDigitBadge = 16;
    const padding = 8;
    final painter = TextPainter(
      text: TextSpan(
        text: item.badgeCount > 99 ? '99+' : '${item.badgeCount}',
        style: style,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width + padding;
    painter.dispose();
    return math.max(0, width - oneDigitBadge);
  }
}
