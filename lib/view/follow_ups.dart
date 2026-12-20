import 'package:date_field/date_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';

import '../repo/follow_ups.dart';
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
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => _Form(client, uid, chat),
      );
      if (context.mounted && saved == true) {
        ref.invalidate(followUpsProvider(uid));
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Follow-up created')));
      }
    }

    const icon = Icon(Icons.add_task);
    return compact
        ? IconButton(tooltip: 'Create follow-up', onPressed: open, icon: icon)
        : OutlinedButton.icon(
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
      if (mounted)
        setState(() {
          saving = false;
          error = 'Could not save. Check your connection and team assignment.';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(routeSessionProvider).value?.uid != widget.uid)
      return const AlertDialog(title: Text('Session changed'));
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('New follow-up'),
        content: FutureBuilder(
          future: choices,
          builder: (context, result) {
            if (result.hasError)
              return const Text(
                'Could not load the care team. Close and try again.',
              );
            if (!result.hasData) return _loading(context);
            final data = result.requireData;
            return Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    enabled: !saving,
                    decoration: const InputDecoration(labelText: 'Description'),
                    maxLength: 500,
                    maxLines: 3,
                    onChanged: (v) => description = v,
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Describe the follow-up'
                        : null,
                  ),
                  DateTimeFormField(
                    enabled: !saving,
                    decoration: const InputDecoration(
                      labelText: 'Due date and time',
                    ),
                    onChanged: (v) => due = v,
                    validator: (v) => v == null ? 'Choose a due date' : null,
                  ),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Assign to'),
                    items: [
                      if (data['queue'] == true)
                        const DropdownMenuItem(
                          value: '@staff',
                          child: Text('Staff shift queue'),
                        ),
                      for (final p
                          in (data['people'] as List).cast<FollowUpData>())
                        DropdownMenuItem(
                          value: p['id'] as String,
                          child: Text(
                            p['name'] as String,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: saving ? null : (v) => target = v,
                    validator: (v) =>
                        v == null ? 'Choose a person or queue' : null,
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving ? null : save,
            child: Text(saving ? 'Saving…' : 'Create'),
          ),
        ],
      ),
    );
  }
}
