import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/notification_center.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/composer_page.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/media_drop.dart';
import 'package:nerdz/widgets/media_upload.dart';
import 'package:nerdz/widgets/mentions.dart';
import 'package:nerdz/widgets/message_view.dart';
import 'package:nerdz/widgets/post_card.dart';
import 'package:nerdz/widgets/post_extras.dart';
import 'package:nerdz/widgets/reactions.dart';
import 'package:nerdz/widgets/reply_field.dart';
import 'package:nerdz/widgets/report_dialog.dart';
import 'package:nerdz/widgets/selectable_message.dart';
import 'package:provider/provider.dart';

/// A page that can show what a notification is about.
abstract interface class CommentFocus {
  void focusOn(PostFocus focus);
}

/// A post with its comments.
class PostPage extends StatefulWidget {
  const new({super.key, required Post this.post, this.focusComment = false})
    : inline = false,
      type = null,
      board = null,
      pid = null,
      focus = null;

  /// Only the comments, to show below the post in a list.
  const new inline({super.key, required Post this.post, this.focusComment = false})
    : inline = true,
      type = null,
      board = null,
      pid = null,
      focus = null;

  const new ref({
    super.key,
    required BoardType this.type,
    required Object this.board,
    required int this.pid,
    this.focus,
  }) : post = null,
       inline = false,
       focusComment = false;

  final Post? post;
  final bool inline;
  final BoardType? type;
  final Object? board;
  final int? pid;
  final bool focusComment;

  /// What to show: the comment to scroll to, and who voted.
  final PostFocus? focus;

  @override
  State<PostPage> createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> with OnScreen, DraftHolder implements CommentFocus {
  Post? _post;
  Object? _error;
  final _comments = <Comment>[];

  /// The first comments arrived.
  bool _loaded = false;

  /// The comments of the post that are not in [_comments]: the older ones.
  int _notShown = 0;

  /// The pages alive: the wide layout can show a post both in the home and in a column.
  static final _pages = <_PostPageState>{};
  bool _loadingComments = false;
  bool _hasOlder = false;
  final _reply = DraftController();
  final _replyFocus = FocusNode();
  bool _sending = false;
  StreamSubscription<LiveEvent>? _live;
  late final NotificationCenter _center;

  /// Comments came while the page was hidden: their notifications are not read yet.
  bool _unread = false;
  late PostFocus? _focus = widget.focus;
  final _scroll = AboveFieldScrollController();
  final GlobalKey<State<StatefulWidget>> _focusKey = GlobalKey();
  int? _focusHcid;

  /// The users whose comments on this post don't notify the current user.
  final _muted = <int>{};

  NerdzApi get api => context.read<NerdzApi>();

  @override
  Iterable<TextEditingController> get draftFields => [_reply];

  @override
  void onScreenChanged() {
    if (!onScreen) {
      _center.openPosts.remove(this);
    } else if (_unread) {
      _markRead();
    } else {
      _setOpen();
    }
  }

  /// The comments of the post on screen are shown without a notification.
  void _setOpen() {
    final p = _post;
    if (p != null) _center.openPosts[this] = NotificationCenter.postKey(p.isProject, p.to.handle, p.pid);
  }

  @override
  void focusOn(PostFocus focus) {
    _focus = focus;
    _loadNewest().then((_) => _focusNotified());
  }

  @override
  void initState() {
    super.initState();
    _pages.add(this);
    _post = widget.post;
    _center = context.read<NotificationCenter>();
    _load();
    _live = _center.events.listen(_onLive);
    if (widget.focusComment) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _replyFocus.requestFocus());
    }
  }

  @override
  void dispose() {
    _live?.cancel();
    _center.openPosts.remove(this);
    _pages.remove(this);
    _reply.dispose();
    _replyFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onLive(LiveEvent e) {
    final p = _post;
    if (p == null || e.pid != p.pid) return;
    final board = p.isProject ? e.project : e.profile;
    if ((e.type == 'user_comment' || e.type == 'project_comment') && board.toLowerCase() == p.to.handle.toLowerCase()) {
      _loadNewest().then((_) => _markRead());
    }
  }

  /// The comments are on screen: their notifications are read.
  Future<void> _markRead() async {
    _unread = !onScreen;
    if (_unread) return;
    _setOpen();
    try {
      final counts = await api.markRead(post: _post);
      if (mounted) context.read<NotificationCenter>().setCounts(counts);
    } on Object catch (_) {}
  }

  Future<void> _load() async {
    try {
      if (_post == null) {
        final board = widget.board!;
        // the board may be a name: resolve it to an id
        final id = board is int
            ? board
            : (widget.type == BoardType.project ? (await api.project(board)).info.id : (await api.user(board)).info.id);
        _post = await api.postOf(widget.type!, id, widget.pid!);
      } else {
        // fresh counters and permissions
        try {
          _post = _post!..update(await api.postOf(_post!.type, _post!.to.id, _post!.pid));
          postChanges.changed(_post!);
        } on Object catch (_) {}
      }
      if (mounted) setState(() {});
      unawaited(_loadMuted());
      await _loadNewest();
      await _markRead();
      if (_focus != null && _focusHcid == null) await _focusNotified();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadMuted() async {
    final p = _post;
    if (p == null) return;
    try {
      final muted = await api.mutedUsers(p);
      if (mounted) {
        setState(() {
          _muted
            ..clear()
            ..addAll(muted.map((u) => u.id));
        });
      }
    } on Object catch (_) {
      // the menu offers to mute: the state is only a hint
    }
  }

  Future<void> _mute(Comment c) async {
    final p = _post!;
    final mute = !_muted.contains(c.from.id);
    try {
      await api.mute(p, c.from.id, mute);
      if (!mounted) return;
      setState(() => mute ? _muted.add(c.from.id) : _muted.remove(c.from.id));
      showInfo(
        context,
        mute
            ? "${c.from.username}'s comments on this post won't notify you"
            : "${c.from.username}'s comments on this post notify you again",
      );
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _loadNewest() async {
    final p = _post;
    if (p == null) return;
    setState(() => _loadingComments = true);
    try {
      final latest = await api.comments(p);
      if (!mounted) return;
      if (_comments.isEmpty) {
        setState(() {
          _comments.addAll(latest);
          _loaded = true;
          _hasOlder = latest.length >= 20;
          _notShown = max(0, p.comments - _comments.length);
          p.comments = _comments.length + _notShown;
        });
      } else {
        _merge(latest);
      }
      _share(latest);
      postChanges.changed(p);
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _loadingComments = false);
    }
  }

  /// Takes comments that are new, or changed: voted, edited, or grown, since its author's next
  /// comment is appended to it.
  void _merge(List<Comment> comments) {
    final p = _post!;
    setState(() {
      for (final c in comments) {
        final i = _comments.indexWhere((o) => o.hcid == c.hcid);
        if (i >= 0) {
          _comments[i] = c;
        } else if (_comments.isEmpty || c.hcid > _comments.first.hcid) {
          _comments.add(c);
        }
      }
      _comments.sort((a, b) => a.hcid.compareTo(b.hcid));
      p.comments = _comments.length + _notShown;
    });
  }

  void _remove(int hcid) => setState(() {
    _comments.removeWhere((c) => c.hcid == hcid);
    _post!.comments = _comments.length + _notShown;
  });

  /// The other pages with the same post.
  Iterable<_PostPageState> get _others =>
      _pages.where((o) => o != this && o._loaded && o._post?.hpid == _post?.hpid && o._post?.type == _post?.type);

  void _share(List<Comment> comments) {
    for (final o in _others) {
      o._merge(comments);
    }
  }

  /// The comment the notification is about: the author's comment of that time. A comment that
  /// was extended later has a later time; the first comment from then on is the next best.
  /// Mentions in the post itself match no comment: the page stays on the post.
  Comment? _notified() {
    final focus = _focus!;
    if (focus.hcid != null) return _comments.where((c) => c.hcid == focus.hcid).firstOrNull;
    final at = focus.at;
    if (at == null) return null;
    bool byAuthor(Comment c) =>
        (focus.from == null && focus.fromName == null) ||
        c.from.id == focus.from ||
        c.from.username.toLowerCase() == focus.fromName?.toLowerCase();
    for (final c in _comments) {
      if (byAuthor(c) && c.time.difference(at).abs() < const Duration(seconds: 2)) return c;
    }
    final from = at.subtract(const Duration(seconds: 1));
    for (final c in _comments) {
      if (byAuthor(c) && !c.time.isBefore(from)) return c;
    }
    return null;
  }

  /// Scrolls to the comment the notification is about, loading older comments until it is there.
  Future<void> _focusNotified() async {
    final focus = _focus;
    if (focus == null) return;
    if (focus.hcid == null && focus.at == null) {
      if (focus.votes && _post != null) await _showVotes(null);
      return;
    }
    var target = _notified();
    for (var page = 0; target == null && page < 5 && _hasOlder && _comments.isNotEmpty; page++) {
      final first = _comments.first;
      if (focus.hcid != null ? first.hcid < focus.hcid! : first.time.isBefore(focus.at!)) break;
      await _loadOlder();
      if (!mounted) return;
      target = _notified();
    }
    if (target == null || !mounted) return;
    setState(() => _focusHcid = target!.hcid);
    // the list builds what is near the screen: move down until the comment is built
    for (var i = 0; i < 50 && mounted && _focusKey.currentContext == null; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!_scroll.hasClients || _focusKey.currentContext != null) break;
      final pos = _scroll.position;
      if (pos.pixels >= pos.maxScrollExtent) break;
      _scroll.jumpTo((pos.pixels + pos.viewportDimension).clamp(0, pos.maxScrollExtent));
    }
    final ctx = _focusKey.currentContext;
    if (ctx != null && ctx.mounted) {
      await Scrollable.ensureVisible(ctx, alignment: 0.2, duration: const Duration(milliseconds: 300));
    }
    Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _focusHcid = null);
    });
    if (focus.votes) await _showVotes(target);
  }

  /// Who voted the comment [c], or the post.
  Future<void> _showVotes(Comment? c) async {
    if (!mounted) return;
    final p = _post!;
    await showVotes(context, (api) => c == null ? api.postVotes(p) : api.commentVotes(p, c));
  }

  /// Scrolls to the last comment.
  Future<void> _showNewest() async {
    const duration = Duration(milliseconds: 300);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (widget.inline) {
      // with the field below it, and only if it is not in sight
      await Scrollable.ensureVisible(
        context,
        duration: duration,
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      return;
    }
    // the end of the list is a guess until it is built
    for (var i = 0; i < 5 && mounted && _scroll.hasClients; i++) {
      final end = _scroll.position.maxScrollExtent;
      if (_scroll.offset >= end) break;
      await _scroll.animateTo(end, duration: duration, curve: Curves.easeOut);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<void> _loadOlder() async {
    final p = _post;
    if (p == null || _comments.isEmpty) return;
    setState(() => _loadingComments = true);
    try {
      final older = await api.comments(p, older: _comments.first.hcid);
      if (mounted) {
        setState(() {
          _comments.insertAll(0, older);
          _hasOlder = older.length >= 20;
          _notShown = max(0, _notShown - older.length);
        });
      }
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _loadingComments = false);
    }
  }

  Future<void> _send() async {
    final p = _post;
    final text = _reply.text.trim();
    if (p == null || text.isEmpty || _sending || uploadsPending(context, text)) return;
    setState(() => _sending = true);
    try {
      await api.newComment(p, text);
      _reply.clear();
      await _loadNewest();
      unawaited(_showNewest());
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _quote(Comment c) {
    // at the cursor, as on the website
    final sel = _reply.selection;
    final at = sel.isValid ? sel.start : _reply.text.length;
    final tag = '${quoteTag(c.hcid, project: _post!.isProject)}\n';
    _reply.value = TextEditingValue(
      text: _reply.text.replaceRange(at, at, tag),
      selection: TextSelection.collapsed(offset: at + tag.length),
    );
    _replyFocus.requestFocus();
  }

  Future<void> _voteComment(Comment c, int v) async {
    final p = _post!;
    final old = c.vote;
    final next = old == v ? 0 : v;
    setState(() {
      c
        ..rate += next - old
        ..vote = next;
    });
    try {
      await api.voteComment(p, c, next);
      _share([c]);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          c
            ..rate -= next - old
            ..vote = old;
        });
      }
      if (mounted) showError(context, e);
    }
  }

  Future<void> _commentMenu(Comment c, String action) async {
    final p = _post!;
    switch (action) {
      case 'quote':
        _quote(c);
      case 'edit':
        final edited = await push<Comment>(context, ComposerPage.editComment(p, c));
        if (edited != null && mounted) {
          setState(() {
            c
              ..message = edited.message
              ..revisions = edited.revisions;
          });
          _share([c]);
        }
      case 'mute':
        await _mute(c);
      case 'votes':
        await _showVotes(c);
      case 'reactions':
        await showReactions(context, ReactionTarget.comment(p, c));
      case 'history':
        await push<void>(
          context,
          RevisionsPage(title: 'Edit history', current: c.message, load: (api) => api.commentRevisions(p, c)),
        );
      case 'delete':
        if (!await confirm(context, 'Delete this comment?')) return;
        try {
          await api.deleteComment(p, c);
          if (mounted) {
            _remove(c.hcid);
            for (final o in _others) {
              o._remove(c.hcid);
            }
            postChanges.changed(p);
          }
        } on Object catch (e) {
          if (mounted) showError(context, e);
        }
      case 'report':
        await reportContent(context, kind: 'comment', target: c.hcid, project: p.isProject, what: 'this comment');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _post;
    if (widget.inline) return _inline(p!);
    return Scaffold(
      appBar: AppBar(
        title: ColumnTitle(p == null ? 'Post' : '${p.to.handle}${p.isProject ? ':' : '.'}${p.pid}'),
        actions: columnActions(context),
      ),
      body: p == null
          ? (_error != null
                ? EmptyState(
                    icon: Icons.error_outline,
                    message: '$_error',
                    onRetry: () {
                      setState(() => _error = null);
                      _load();
                    },
                  )
                : const Center(child: CircularProgressIndicator()))
          : _droppable(
              p,
              Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () async {
                        _comments.clear();
                        await _load();
                      },
                      child: ListView(
                        controller: _scroll,
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          PostCard(post: p, full: true, onChanged: () => setState(() {})),
                          ..._commentList(),
                        ],
                      ),
                    ),
                  ),
                  if (p.canComment) _replyBar() else _closedBar(),
                ],
              ),
            ),
    );
  }

  /// What is dropped on the thread goes in the comment.
  Widget _droppable(Post p, Widget child) => p.canComment ? MediaDropTarget.into(_reply, child: child) : child;

  /// The comments and the field to write one, below a post in a list.
  Widget _inline(Post p) => _droppable(
    p,
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [..._commentList(), const SizedBox(height: 6), if (p.canComment) _replyBar() else _closedBar()],
    ),
  );

  List<Widget> _commentList() => [
    if (_hasOlder)
      Center(
        child: TextButton(onPressed: _loadingComments ? null : _loadOlder, child: const Text('Load older comments')),
      ),
    for (final c in _comments)
      _CommentTile(
        key: c.hcid == _focusHcid ? _focusKey : ValueKey(c.hcid),
        highlight: c.hcid == _focusHcid,
        comment: c,
        post: _post!,
        onReacted: () {
          if (mounted) setState(() {});
          _share([c]);
        },
        muted: _muted.contains(c.from.id),
        onVote: (v) => _voteComment(c, v),
        onMenu: (a) => _commentMenu(c, a),
      ),
    if (_loadingComments && _comments.isEmpty)
      const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
    if (!_loadingComments && _comments.isEmpty)
      Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'No comments yet',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.nc.muted),
        ),
      ),
  ];

  Widget _closedBar() => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text('Comments are closed', style: TextStyle(color: context.nc.muted)),
    ),
  );

  Widget _replyBar() {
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
              MentionSuggestions(controller: _reply),
              ReactionSuggestions(controller: _reply),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: SubmitShortcut(
                      onSubmit: _send,
                      child: MediaPaste(
                        controller: _reply,
                        child: TextField(
                          controller: _reply,
                          focusNode: _replyFocus,
                          minLines: 1,
                          maxLines: 6,
                          textCapitalization: TextCapitalization.sentences,
                          contentInsertionConfiguration: mediaInsertion(context, _reply),
                          decoration: const InputDecoration(hintText: 'Write a comment…', isDense: true),
                        ),
                      ),
                    ),
                  ),
                  MediaUploadButton(controller: _reply, compact: true),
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

class _CommentTile extends StatelessWidget {
  const new({
    super.key,
    required this.comment,
    required this.post,
    required this.onReacted,
    required this.onVote,
    required this.onMenu,
    this.highlight = false,
    this.muted = false,
  });

  final Comment comment;
  final Post post;
  final VoidCallback onReacted;
  final bool highlight;

  /// The author's comments on this post don't notify the current user.
  final bool muted;
  final void Function(int) onVote;
  final void Function(String) onMenu;

  @override
  Widget build(BuildContext context) {
    final nc = context.nc;
    final c = comment;
    final scheme = Theme.of(context).colorScheme;
    return ContextMenu(
      items: () => _menuItems(context),
      onSelected: onMenu,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        padding: const EdgeInsets.fromLTRB(10, 8, 2, 2),
        decoration: BoxDecoration(
          // the comment a notification led to stands out for a moment
          color: highlight ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.12), scheme.surface) : scheme.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: highlight ? scheme.primary : nc.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Avatar(info: c.from, size: 32, onTap: () => openUser(context, c.from.id)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => openUser(context, c.from.id),
                        child: Text(c.from.username, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(width: 6),
                      Tooltip(
                        message: fullTime(c.time),
                        child: Text(shortTime(c.time), style: TextStyle(color: nc.muted, fontSize: 12)),
                      ),
                      if (c.revisions > 0) ...[
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => onMenu('history'),
                          child: Text(
                            'edited',
                            style: TextStyle(color: nc.muted, fontSize: 12, decoration: TextDecoration.underline),
                          ),
                        ),
                      ],
                      if (muted) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: "Muted: this user's comments here don't notify you",
                          child: Icon(Icons.notifications_off_outlined, size: 13, color: nc.muted),
                        ),
                      ],
                      const Spacer(),
                      SizedBox(
                        height: 28,
                        child: PopupMenuButton<String>(
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          tooltip: 'More',
                          icon: Icon(Icons.more_horiz, color: nc.muted),
                          onSelected: onMenu,
                          itemBuilder: (_) => _menuItems(context),
                        ),
                      ),
                    ],
                  ),
                  MessageView(c.message, selectable: true),
                  ReactionBar(target: ReactionTarget.comment(post, c), onChanged: onReacted),
                  MessageActions(
                    child: Row(
                      children: [
                        _small(context, Icons.arrow_upward, c.vote == 1, nc.good, () => onVote(1)),
                        VotesButton(
                          load: (api) => api.commentVotes(post, c),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                            child: Text(
                              '${c.rate}',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: c.rate > 0 ? nc.good : (c.rate < 0 ? nc.bad : nc.muted),
                              ),
                            ),
                          ),
                        ),
                        _small(context, Icons.arrow_downward, c.vote == -1, nc.bad, () => onVote(-1)),
                        ReactionButton(target: ReactionTarget.comment(post, c), onChanged: onReacted, size: 16),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<PopupMenuEntry<String>> _menuItems(BuildContext context) {
    final c = comment;
    return [
      const PopupMenuItem(value: 'quote', child: Text('Quote')),
      if (c.canEdit) const PopupMenuItem(value: 'edit', child: Text('Edit')),
      if (c.canDelete) const PopupMenuItem(value: 'delete', child: Text('Delete')),
      const PopupMenuItem(value: 'votes', child: Text('Who voted')),
      if (c.reactions.isNotEmpty) const PopupMenuItem(value: 'reactions', child: Text('Who reacted')),
      if (c.revisions > 0) const PopupMenuItem(value: 'history', child: Text('Edit history')),
      if (c.from.id != context.read<AppState>().myId) ...[
        PopupMenuItem(
          value: 'mute',
          child: Text(muted ? "Notify me of ${c.from.username}'s comments" : 'Mute ${c.from.username} on this post'),
        ),
        const PopupMenuItem(value: 'report', child: Text('Report')),
      ],
    ];
  }

  Widget _small(BuildContext context, IconData icon, bool active, Color color, VoidCallback onTap) => IconButton(
    visualDensity: VisualDensity.compact,
    iconSize: 16,
    icon: Icon(icon, color: active ? color : context.nc.muted),
    onPressed: onTap,
  );
}
