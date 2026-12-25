import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/notification_center.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/media_drop.dart';
import 'package:nerdz/widgets/media_upload.dart';
import 'package:nerdz/widgets/mentions.dart';
import 'package:nerdz/widgets/message_view.dart';
import 'package:nerdz/widgets/reactions.dart';
import 'package:nerdz/widgets/reply_field.dart';
import 'package:nerdz/widgets/report_dialog.dart';
import 'package:nerdz/widgets/selectable_message.dart';
import 'package:provider/provider.dart';

/// Changes when a message is sent or deleted: the list of the conversations can be next to them.
final ValueNotifier<int> conversationChanges = ValueNotifier(0);

/// The private conversation with another user.
class ConversationPage extends StatefulWidget {
  const new({super.key, required this.other});
  final Info other;

  @override
  State<ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<ConversationPage> with OnScreen, DraftHolder {
  /// Newest first: the list is reversed.
  final _pms = <Pm>[];
  bool _loading = true;

  /// Until the server has no more.
  bool _hasOlder = false;
  bool _loadingOlder = false;

  /// The older ones did not load: a button tries again.
  bool _olderFailed = false;
  Object? _error;
  final _text = DraftController();
  bool _sending = false;
  StreamSubscription<LiveEvent>? _live;
  late final NotificationCenter _center;

  /// There are messages to load once the conversation is on screen: loading them reads them.
  bool _stale = true;

  /// First what the page was opened with (a saved column only knows the name), then what the
  /// messages say.
  late Info _other = widget.other;

  NerdzApi get api => context.read<NerdzApi>();

  @override
  Iterable<TextEditingController> get draftFields => [_text];

  @override
  void initState() {
    super.initState();
    _center = context.read<NotificationCenter>();
    _live = _center.events
        .where((e) => e.type == 'pm' && e.username.toLowerCase() == _other.username.toLowerCase())
        .listen((_) => onScreen ? _loadNewest() : _stale = true);
  }

  @override
  void onScreenChanged() {
    if (onScreen) {
      _setOpen();
      if (_stale) _loadNewest();
      _stale = false;
    } else {
      _center.openConversations.remove(this);
    }
  }

  void _setOpen() => _center.openConversations[this] = _other.username.toLowerCase();

  @override
  void dispose() {
    _center.openConversations.remove(this);
    _live?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadNewest() async {
    try {
      final latest = await api.conversation(_other.id);
      if (!mounted) return;
      setState(() {
        if (_pms.isEmpty) _hasOlder = latest.isNotEmpty;
        _merge(latest);
        _other = latest.expand((p) => [p.from, p.to]).where((u) => u.id == _other.id).firstOrNull ?? _other;
        _loading = false;
        _error = null;
      });
      if (onScreen) _setOpen();
      unawaited(_center.refresh());
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  /// Adds the ones of [pms] that are not there yet, and takes what changed in the others: the votes,
  /// the reactions. Returns whether there were new ones.
  bool _merge(List<Pm> pms) {
    final known = {for (final p in _pms) p.pmid: p};
    final added = <Pm>[];
    for (final p in pms) {
      final old = known[p.pmid];
      if (old == null) {
        added.add(p);
      } else {
        _pms[_pms.indexOf(old)] = p;
      }
    }
    _pms
      ..addAll(added)
      ..sort((a, b) => b.pmid.compareTo(a.pmid));
    return added.isNotEmpty;
  }

  Future<void> _loadOlder() async {
    if (!mounted || _pms.isEmpty || _loadingOlder) return;
    _loadingOlder = true;
    if (_olderFailed) setState(() => _olderFailed = false);
    try {
      final older = await api.conversation(_other.id, older: _pms.last.pmid);
      if (mounted) setState(() => _hasOlder = _merge(older));
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _olderFailed = true);
      showError(context, e);
    } finally {
      _loadingOlder = false;
    }
  }

  /// Above the oldest message: it is built when the list gets near it, and loads the older ones.
  Widget _older() {
    if (_olderFailed) {
      return Center(
        child: TextButton(onPressed: _loadOlder, child: const Text('Load older messages')),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadOlder());
    return const Padding(
      padding: EdgeInsets.all(12),
      child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))),
    );
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending || uploadsPending(context, text)) return;
    setState(() => _sending = true);
    try {
      await api.sendPm(_other.id, text);
      if (!mounted) return;
      _text.clear();
      await _loadNewest();
      conversationChanges.value++;
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteConversation() async {
    if (!await confirm(context, 'Delete the conversation with ${_other.username}?')) return;
    try {
      await api.deleteConversation(_other.id);
      conversationChanges.value++;
      if (mounted) leavePage(context);
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _votePm(Pm pm, int v) async {
    final old = pm.vote;
    final next = old == v ? 0 : v;
    void show(int vote) {
      pm
        ..rate += vote - pm.vote
        ..vote = vote;
      if (mounted) setState(() {});
    }

    show(next);
    try {
      await api.votePm(_other.id, pm.pmid, next);
    } on Object catch (e) {
      show(old);
      if (mounted) showError(context, e);
    }
  }

  Future<void> _deletePm(Pm pm) async {
    if (!await confirm(context, 'Delete this message?')) return;
    try {
      await api.deletePm(_other.id, pm.pmid);
      if (mounted) setState(() => _pms.removeWhere((p) => p.pmid == pm.pmid));
      conversationChanges.value++;
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// A message of the other user: report it, or delete it from the conversation.
  Future<void> _otherPmActions(Pm pm) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Report'),
              onTap: () => Navigator.pop(c, 'report'),
            ),
            if (pm.canDelete)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Delete'),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'report':
        await reportContent(context, kind: 'pm', target: pm.pmid, what: 'this message');
      case 'delete':
        await _deletePm(pm);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AppState>().myId;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: Navigator.of(context).canPop() ? 0 : null,
        title: Row(
          children: [
            Avatar(info: _other, size: 34, onTap: () => openUser(context, _other.id)),
            const SizedBox(width: 10),
            // in a column a double tap on the name keeps it: the avatar opens the profile
            Expanded(
              child: columnOf(context) == null
                  ? InkWell(onTap: () => openUser(context, _other.id), child: Text(_other.username))
                  : ColumnTitle(_other.username),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (a) => a == 'delete' ? _deleteConversation() : openUser(context, _other.id),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'profile', child: Text('View profile')),
              PopupMenuItem(value: 'delete', child: Text('Delete conversation')),
            ],
          ),
          ...columnActions(context),
        ],
      ),
      body: MediaDropTarget.into(
        _text,
        child: Column(
          children: [
            Expanded(child: _messages(me)),
            _composer(),
          ],
        ),
      ),
    );
  }

  Widget _messages(int me) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_pms.isEmpty) {
      return _error != null
          ? EmptyState(icon: Icons.cloud_off, message: '$_error', onRetry: _loadNewest)
          : EmptyState(icon: Icons.waving_hand_outlined, message: 'Say hi to ${_other.username}!');
    }
    return LayoutBuilder(builder: (_, box) => _list(me, box.maxWidth));
  }

  Widget _list(int me, double width) {
    return ListView.builder(
      reverse: true,
      // the older messages load before the top is in sight
      scrollCacheExtent: const ScrollCacheExtent.pixels(800),
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _pms.length + (_hasOlder ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == _pms.length) return _older();
        final pm = _pms[i];
        final mine = pm.from.id == me;
        final newDay = i == _pms.length - 1 || !_sameDay(_pms[i + 1].time, pm.time);
        return Column(
          children: [
            if (newDay) _DayLabel(pm.time),
            _Bubble(
              pm: pm,
              mine: mine,
              maxWidth: width,
              target: ReactionTarget.pm(_other.id, pm),
              onVote: (v) => unawaited(_votePm(pm, v)),
              onReacted: () {
                if (mounted) setState(() {});
              },
              onLongPress: mine ? () => _deletePm(pm) : () => _otherPmActions(pm),
              onReport: mine ? null : () => reportContent(context, kind: 'pm', target: pm.pmid, what: 'this message'),
              onDelete: mine || pm.canDelete ? () => _deletePm(pm) : null,
            ),
          ],
        );
      },
    );
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  Widget _composer() {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.nc.border)),
          ),
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MentionSuggestions(controller: _text),
              ReactionSuggestions(controller: _text),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: SubmitShortcut(
                      onSubmit: _send,
                      child: MediaPaste(
                        controller: _text,
                        child: TextField(
                          controller: _text,
                          minLines: 1,
                          maxLines: 6,
                          textCapitalization: TextCapitalization.sentences,
                          contentInsertionConfiguration: mediaInsertion(context, _text),
                          decoration: const InputDecoration(hintText: 'Message', isDense: true),
                        ),
                      ),
                    ),
                  ),
                  MediaUploadButton(controller: _text, compact: true),
                  IconButton.filled(
                    tooltip: 'Send',
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.send, size: 20),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayLabel extends StatelessWidget {
  const new(this.day);
  final DateTime day;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(fullTime(day).split(' ').take(3).join(' '), style: TextStyle(fontSize: 12, color: context.nc.muted)),
  );
}

class _Bubble extends StatelessWidget {
  const new({
    required this.pm,
    required this.mine,
    required this.maxWidth,
    required this.target,
    required this.onVote,
    required this.onReacted,
    required this.onLongPress,
    required this.onReport,
    required this.onDelete,
  });

  /// The width of the conversation.
  final double maxWidth;
  final Pm pm;
  final bool mine;
  final ReactionTarget target;
  final void Function(int) onVote;
  final VoidCallback onReacted;
  final VoidCallback onLongPress;

  /// Null: it can't be done.
  final VoidCallback? onReport;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final actions = {'Report': ?onReport, 'Delete': ?onDelete};
    final bg = mine ? scheme.primary.withValues(alpha: .18) : scheme.surface;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ContextMenu(
        items: () => [for (final label in actions.keys) PopupMenuItem(value: label, child: Text(label))],
        onSelected: (label) => actions[label]!(),
        child: GestureDetector(
          // the mouse selects, and has the menu
          supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus},
          onLongPress: onLongPress,
          child: Container(
            constraints: BoxConstraints(maxWidth: min(maxWidth * .8, 640)),
            margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            decoration: BoxDecoration(
              color: bg,
              border: Border.all(color: context.nc.border),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(14),
                topRight: const Radius.circular(14),
                bottomLeft: Radius.circular(mine ? 14 : 4),
                bottomRight: Radius.circular(mine ? 4 : 14),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                MessageView(pm.message, selectable: true, selectionActions: actions),
                ReactionBar(target: target, onChanged: onReacted),
                const SizedBox(height: 2),
                _footer(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The votes, the button to react and the time.
  Widget _footer(BuildContext context) {
    final nc = context.nc;
    return MessageActions(
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _vote(context, Icons.arrow_upward, 'Upvote', 1, nc.good),
          Text(
            '${pm.rate}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: pm.rate > 0 ? nc.good : (pm.rate < 0 ? nc.bad : nc.muted),
            ),
          ),
          _vote(context, Icons.arrow_downward, 'Downvote', -1, nc.bad),
          ReactionButton(target: target, onChanged: onReacted, size: 15),
          const SizedBox(width: 6),
          Text(
            '${shortTime(pm.time)}${mine && !pm.toRead ? ' · read' : ''}',
            style: TextStyle(fontSize: 11, color: nc.muted),
          ),
        ],
      ),
    );
  }

  Widget _vote(BuildContext context, IconData icon, String tooltip, int value, Color color) => IconButton(
    tooltip: tooltip,
    visualDensity: VisualDensity.compact,
    iconSize: 15,
    icon: Icon(icon, color: pm.vote == value ? color : context.nc.muted),
    onPressed: () => onVote(value),
  );
}
