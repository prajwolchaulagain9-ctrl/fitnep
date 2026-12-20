import 'package:flutter/material.dart';

import '../../../repo/admin/staff_account_repository.dart';
import '../../../model/admin/staff_account_entity.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// A page of admin records that loads more on request, with its loading, empty
/// and error states.
class StaffRecordsList<T> extends StatefulWidget {
  const StaffRecordsList({
    required this.load,
    required this.buildItem,
    required this.emptyMessage,
    this.emptyIcon = Icons.inbox_outlined,
    this.hasFab = false,
    super.key,
  });

  final Future<StaffPage<T>> Function(String? cursor) load;
  final Widget Function(T item) buildItem;
  final String emptyMessage;
  final IconData emptyIcon;

  /// Leaves room under the list for a floating action button.
  final bool hasFab;

  @override
  State<StaffRecordsList<T>> createState() => _StaffRecordsListState<T>();
}

class _StaffRecordsListState<T> extends State<StaffRecordsList<T>> {
  List<T> _items = [];
  String? _cursor;
  ({String message, bool reset})? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  Future<void> _load({required bool reset}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.load(reset ? null : _cursor);
      if (!mounted) return;
      setState(() {
        _items = [if (!reset) ..._items, ...page.items];
        _cursor = page.nextCursor;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = (
            message: error is StaffAccountFailure
                ? error.message
                : 'Could not load staff records. Try again.',
            reset: reset,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => FitPageList.builder(
    onRefresh: () => _load(reset: true),
    hasFab: widget.hasFab,
    itemCount: _items.length + 1,
    itemBuilder: (context, index) {
      if (index < _items.length) return widget.buildItem(_items[index]);
      if (_loading) return const FitLoadingState();
      if (_error case final failure?) {
        return FitErrorState(
          message: failure.message,
          onRetry: () => _load(reset: failure.reset),
        );
      }
      if (_cursor != null) {
        return FitLoadMore(onPressed: () => _load(reset: false));
      }
      return _items.isEmpty
          ? FitEmptyState(title: widget.emptyMessage, icon: widget.emptyIcon)
          : const SizedBox.shrink();
    },
  );
}
