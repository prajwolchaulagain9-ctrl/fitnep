import 'package:date_field/date_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../repo/follow_ups.dart';
import 'follow_up_style.dart';
import 'routes/route_access_gate.dart';

Widget _loading(BuildContext context) =>
    SpinKitThreeBounce(size: 22, color: Theme.of(context).colorScheme.primary);

class AddFollowUp extends ConsumerWidget {
  const AddFollowUp(
    this.client, {
    this.chat = false,
    this.compact = false,
    super.key,
  });
  final String client;
  final bool chat, compact;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> open() async {
      final uid = ref.read(routeSessionProvider).value?.uid;
      if (uid == null) return;
      final saved = await showModalBottomSheet<bool>(
        isScrollControlled: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxWidth: 560),
        backgroundColor: Theme.of(context).colorScheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        context: context,
        builder: (_) => _Form(client, uid, chat),
      );
      if (context.mounted && saved == true) {
        ref.invalidate(followUpsProvider(uid));
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Follow-up created')));
      }
    }

    final style = FollowUpStyle(context);
    final icon = Icon(LucideIcons.circlePlus);
    return compact
        ? IconButton.filledTonal(
            style: IconButton.styleFrom(
              backgroundColor: style.wash(style.violet),
              foregroundColor: style.violet,
            ),
            tooltip: 'Create follow-up',
            onPressed: open,
            icon: icon,
          )
        : FilledButton.icon(
            style: style.action(tonal: true),
            onPressed: open,
            icon: icon,
            label: const Text('Create follow-up'),
          );
  }
}

class _Form extends ConsumerStatefulWidget {
  const _Form(this.client, this.uid, this.chat);
  final String client, uid;
  final bool chat;
  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> {
  final form = GlobalKey<FormState>();
  late final repo = ref.read(followUpRepositoryProvider(widget.uid));
  late final choices = repo.load('follow-ups/${widget.client}/options');
  String description = '';
  String? target, error;
  DateTime? due;
  bool saving = false;
  Future<void> save() async {
    if (saving || !(form.currentState?.validate() ?? false)) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await repo.create(widget.client, description, due!, target!, widget.chat);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = 'Could not save. Check your connection and team assignment.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(routeSessionProvider).value?.uid != widget.uid) {
      return const AlertDialog(title: Text('Session changed'));
    }
    final style = FollowUpStyle(context);
    final text = style.theme.textTheme;
    Widget label(String title) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
    return PopScope(
      canPop: !saving,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: style.wash(style.violet, .35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: style.wash(style.violet),
                    foregroundColor: style.violet,
                    child: Icon(LucideIcons.notebookPen),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'New follow-up',
                      style: text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cancel',
                    onPressed: saving ? null : () => Navigator.pop(context),
                    icon: Icon(LucideIcons.x, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              FutureBuilder(
                future: choices,
                builder: (context, result) {
                  if (result.hasError) {
                    return Text(
                      'Could not load the care team. Close and try again.',
                      style: TextStyle(color: style.coral),
                    );
                  }
                  if (!result.hasData) return _loading(context);
                  final data = result.requireData;
                  return Form(
                    key: form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        label('Description'),
                        TextFormField(
                          enabled: !saving,
                          decoration: style.field('What needs following up?'),
                          textCapitalization: TextCapitalization.sentences,
                          maxLength: 500,
                          maxLines: 3,
                          onChanged: (v) => description = v,
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Describe the follow-up'
                              : null,
                        ),
                        const SizedBox(height: 8),
                        label('Due date and time'),
                        DateTimeFormField(
                          enabled: !saving,
                          dateFormat: DateFormat('d MMM y, h:mm a'),
                          decoration: style
                              .field('Pick a date and time')
                              .copyWith(
                                prefixIcon: Icon(
                                  LucideIcons.calendarDays,
                                  color: style.violet,
                                ),
                              ),
                          hideDefaultSuffixIcon: true,
                          onChanged: (v) => due = v,
                          validator: (v) =>
                              v == null ? 'Choose a due date' : null,
                        ),
                        const SizedBox(height: 20),
                        label('Assign to'),
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          borderRadius: BorderRadius.circular(16),
                          menuMaxHeight: 320,
                          icon: Icon(
                            LucideIcons.chevronDown,
                            size: 16,
                            color: style.violet,
                          ),
                          decoration: style.field('Choose a person or queue'),
                          items: [
                            if (data['queue'] == true)
                              DropdownMenuItem(
                                value: '@staff',
                                child: _Recipient(
                                  'Staff shift queue',
                                  queue: true,
                                ),
                              ),
                            for (final p
                                in (data['people'] as List)
                                    .cast<FollowUpData>())
                              DropdownMenuItem(
                                value: p['id'] as String,
                                child: _Recipient(p['name'] as String),
                              ),
                          ],
                          onChanged: saving
                              ? null
                              : (v) => setState(() => target = v),
                          validator: (v) =>
                              v == null ? 'Choose a person or queue' : null,
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          child: target == '@staff'
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    'Any assigned staff member can finish this on their shift.',
                                    style: text.bodySmall?.copyWith(
                                      color: style.teal,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              error!,
                              style: TextStyle(color: style.coral),
                            ),
                          ),
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          style: style.action(),
                          onPressed: saving ? null : save,
                          icon: saving
                              ? SpinKitThreeBounce(
                                  size: 18,
                                  color: style.violet,
                                )
                              : Icon(LucideIcons.plus),
                          label: Text(
                            saving ? 'Saving...' : 'Create follow-up',
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Recipient extends StatelessWidget {
  const _Recipient(this.name, {this.queue = false});
  final String name;
  final bool queue;
  @override
  Widget build(BuildContext context) {
    final style = FollowUpStyle(context);
    final color = queue ? style.teal : style.violet;
    return Row(
      children: [
        CircleAvatar(
          radius: 15,
          backgroundColor: style.wash(color),
          foregroundColor: color,
          child: Icon(queue ? LucideIcons.users : LucideIcons.user, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}
