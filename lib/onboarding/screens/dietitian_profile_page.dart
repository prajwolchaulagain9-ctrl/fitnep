import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../dietitian/models/dietitian_profile.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/widgets/motion_entrance.dart';
import '../widgets/dietitian_expertise_labels.dart';
import '../widgets/dietitian_profile_header.dart';

/// The public portfolio for one member of FitNep's nutrition team.
class DietitianProfilePage extends StatelessWidget {
  const DietitianProfilePage({required this.dietitianId, super.key});

  final String? dietitianId;

  @override
  Widget build(BuildContext context) {
    final dietitian = dietitianProfileById(dietitianId);
    if (dietitian == null) {
      return Scaffold(
        appBar: const FitAppBar(title: 'Dietitian profile'),
        body: FitEmptyState(
          icon: Icons.person_search_outlined,
          title: 'Profile not found',
          message: 'This dietitian profile is not available.',
          action: OutlinedButton(
            onPressed: () => context.goNamed(AppRoutes.dietitians),
            child: const Text('See our dietitians'),
          ),
        ),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          Theme.of(context).appBarTheme.systemOverlayStyle ??
          SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: AppLayout.formWidth),
              child: CustomScrollView(
                slivers: [
                  DietitianProfileBar(name: dietitian.name),
                  SliverToBoxAdapter(
                    child: DietitianProfileHeader(dietitian: dietitian),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.xl,
                        AppSpacing.xxl,
                        AppSpacing.xl,
                        AppSpacing.xxxl,
                      ),
                      child: _ProfileSections(dietitian: dietitian),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileSections extends StatelessWidget {
  const _ProfileSections({required this.dietitian});

  final DietitianProfile dietitian;

  @override
  Widget build(BuildContext context) {
    const trainingIcon = Icons.workspace_premium_outlined;
    const trainingPreviewCount = 2;
    final training = dietitian.training;
    final sections = [
      if (dietitian.biography.trim().isNotEmpty)
        _ProfileSection(
          title: 'About',
          child: _Biography(text: dietitian.biography),
        ),
      if (dietitian.expertise.isNotEmpty)
        _ProfileSection(
          title: 'Areas of expertise',
          child: DietitianExpertiseLabels(areas: dietitian.expertise),
        ),
      if (dietitian.qualifications.isNotEmpty)
        _ProfileSection(
          title: 'Academic qualifications',
          child: _EntryList(
            icon: Icons.school_outlined,
            entries: dietitian.qualifications,
          ),
        ),
      if (dietitian.experience.isNotEmpty)
        _ProfileSection(
          title: 'Professional experience',
          child: _ExperienceTimeline(
            key: const Key('dietitian_experience_timeline'),
            entries: dietitian.experience,
          ),
        ),
      if (training.isNotEmpty)
        _ProfileSection(
          title: 'Training and achievements',
          child: training.length <= trainingPreviewCount
              ? _EntryList(icon: trainingIcon, entries: training)
              : _Disclosure(
                  expandLabel: 'Show all training',
                  builder: (expanded) => _EntryList(
                    icon: trainingIcon,
                    entries: expanded
                        ? training
                        : training.take(trainingPreviewCount),
                  ),
                ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.xl,
      children: [
        for (final (index, section) in sections.indexed) ...[
          if (index > 0) const Divider(),
          section,
        ],
      ],
    );
  }
}

class _ProfileSection extends StatelessWidget {
  const _ProfileSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.md,
    children: [
      SectionHeader(title: title),
      child,
    ],
  );
}

class _Biography extends StatelessWidget {
  const _Biography({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    const previewLines = 5;
    final style = DefaultTextStyle.of(context).style
        .merge(Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.55));
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: previewLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final needsDisclosure = painter.didExceedMaxLines;
        painter.dispose();
        if (!needsDisclosure) return Text(text, style: style);
        return _Disclosure(
          expandLabel: 'Read more',
          builder: (expanded) => Text(
            text,
            style: style,
            maxLines: expanded ? null : previewLines,
            overflow: expanded ? null : TextOverflow.ellipsis,
          ),
        );
      },
    );
  }
}

class _Disclosure extends StatefulWidget {
  const _Disclosure({required this.expandLabel, required this.builder});

  final String expandLabel;
  final Widget Function(bool expanded) builder;

  @override
  State<_Disclosure> createState() => _DisclosureState();
}

class _DisclosureState extends State<_Disclosure> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      MotionSize(
        alignment: AlignmentDirectional.topStart,
        duration: AppMotion.standard,
        child: MotionEntrance(
          key: ValueKey(_expanded),
          startOpacity: .9,
          offset: Offset.zero,
          child: widget.builder(_expanded),
        ),
      ),
      Semantics(
        expanded: _expanded,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
          ),
          onPressed: () => setState(() => _expanded = !_expanded),
          child: Text(_expanded ? 'Show less' : widget.expandLabel),
        ),
      ),
    ],
  );
}

class _EntryList extends StatelessWidget {
  const _EntryList({required this.icon, required this.entries});

  final IconData icon;
  final Iterable<DietitianProfileEntry> entries;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in entries.indexed) ...[
          if (index > 0) const Divider(height: AppSpacing.xl),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.md,
            children: [
              Icon(icon, size: AppSizes.iconSmall, color: colors.primary),
              Expanded(child: _EntryText(entry: entry)),
            ],
          ),
        ],
      ],
    );
  }
}

class _ExperienceTimeline extends StatelessWidget {
  const _ExperienceTimeline({required this.entries, super.key});

  final List<DietitianProfileEntry> entries;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const dotSize = 7.0;
    const dotCenter = 10.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in entries.indexed)
          Stack(
            children: [
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: AppSizes.iconSmall + AppSpacing.md,
                  bottom: index == entries.length - 1 ? 0 : AppSpacing.lg,
                ),
                child: _EntryText(entry: entry),
              ),
              if (entries.length > 1)
                PositionedDirectional(
                  start: (AppSizes.iconSmall - 1) / 2,
                  width: 1,
                  top: index == 0 ? dotCenter : 0,
                  bottom: index == entries.length - 1 ? null : 0,
                  height: index == entries.length - 1 ? dotCenter : null,
                  child: ColoredBox(
                    color: colors.outline.withValues(alpha: .55),
                  ),
                ),
              PositionedDirectional(
                start: (AppSizes.iconSmall - dotSize) / 2,
                top: dotCenter - dotSize / 2,
                width: dotSize,
                height: dotSize,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _EntryText extends StatelessWidget {
  const _EntryText({required this.entry});

  final DietitianProfileEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.hairline,
      children: [
        Text(
          entry.title,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (entry.organisation case final organisation?)
          Text(organisation, style: muted),
        if (entry.period case final period?)
          Text(period, style: theme.textTheme.bodySmall),
        if (entry.detail case final detail?) Text(detail, style: muted),
      ],
    );
  }
}
