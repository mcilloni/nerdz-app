import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/composer_page.dart';
import 'package:nerdz/ui/post_page.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/message_view.dart';
import 'package:nerdz/widgets/post_drag.dart';
import 'package:nerdz/widgets/post_extras.dart';
import 'package:nerdz/widgets/reactions.dart';
import 'package:nerdz/widgets/report_dialog.dart';
import 'package:nerdz/widgets/selectable_message.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

/// Tells the cards that show the same post (the wide layout can have it in the home and in a
/// column) that it changed.
class PostChanges extends ChangeNotifier {
  Post? _post;
  bool _deleted = false;

  void changed(Post p, {bool deleted = false}) {
    _post = p;
    _deleted = deleted;
    notifyListeners();
  }
}

final postChanges = PostChanges();

/// A post in a list (collapsed) or on its page (full).
class PostCard extends StatefulWidget {
  const new({super.key, required this.post, this.full = false, this.onDeleted, this.onChanged});

  final Post post;
  final bool full;
  final void Function(Post)? onDeleted;
  final VoidCallback? onChanged;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> with AutomaticKeepAliveClientMixin {
  Post get post => widget.post;
  NerdzApi get api => context.read<NerdzApi>();

  final _focus = FocusNode();

  /// The comments are shown below the post (wide layout).
  bool _expanded = false;

  /// What is being written in the comments survives the scroll.
  @override
  bool get wantKeepAlive => _expanded;

  @override
  void initState() {
    super.initState();
    postChanges.addListener(_onChange);
  }

  @override
  void dispose() {
    postChanges.removeListener(_onChange);
    _focus.dispose();
    super.dispose();
  }

  void _onChange() {
    final p = postChanges._post!;
    if (p.hpid != post.hpid || p.type != post.type) return;
    if (postChanges._deleted) {
      widget.onDeleted?.call(post);
      return;
    }
    if (!identical(p, post)) post.update(p);
    setState(() {});
  }

  void _comments() {
    if (!isWide(context)) {
      openPost(context, post, focusComment: post.comments == 0);
      return;
    }
    setState(() => _expanded = !_expanded);
    updateKeepAlive();
  }

  Future<void> _vote(int v) async {
    final old = post.vote;
    final next = old == v ? 0 : v;
    setState(() {
      post.rate += next - old;
      post.vote = next;
    });
    try {
      await api.votePost(post, next);
      postChanges.changed(post);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          post.rate -= next - old;
          post.vote = old;
        });
      }
      if (mounted) showError(context, e);
    }
  }

  void _reacted() {
    if (mounted) setState(() {});
    postChanges.changed(post);
  }

  Future<void> _toggle(String what) async {
    try {
      switch (what) {
        case 'bookmark':
          final add = !post.bookmarked;
          await api.bookmark(post, add);
          if (mounted) {
            setState(() {
              post.canBookmark = !add;
              post.bookmarkers += add ? 1 : -1;
            });
          }
          if (mounted) showInfo(context, add ? 'Bookmarked' : 'Bookmark removed');
        case 'lurk':
          final add = !post.lurked;
          await api.lurk(post, add);
          if (mounted) {
            setState(() {
              post.canLurk = !add;
              post.lurkers += add ? 1 : -1;
            });
          }
          if (mounted) showInfo(context, add ? 'You will be notified of new comments' : 'You are no longer lurking');
        case 'lock':
          final add = !post.locked;
          await api.lock(post, add);
          if (mounted) setState(() => post.locked = add);
          if (mounted) {
            showInfo(context, add ? 'Notifications disabled for this post' : 'Notifications enabled for this post');
          }
      }
      widget.onChanged?.call();
      postChanges.changed(post);
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _menu(String action) async {
    switch (action) {
      case 'share':
        await SharePlus.instance.share(ShareParams(text: webUrlOf(post)));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: webUrlOf(post)));
        if (mounted) showInfo(context, 'Link copied');
      case 'browser':
        if (mounted) unawaited(openUrl(context, webUrlOf(post).replaceFirst(RegExp('^https?://'), 'https://')));
      case 'edit':
        final edited = await push<Post>(context, ComposerPage.editPost(post));
        if (edited != null) {
          if (mounted) {
            setState(() {
              post
                ..message = edited.message
                ..revisions = edited.revisions;
            });
          }
          widget.onChanged?.call();
          postChanges.changed(post);
        }
      case 'delete':
        if (!await confirm(context, 'Delete this post?')) return;
        try {
          await api.deletePost(post);
          if (mounted && widget.full) leavePage(context, post);
          postChanges.changed(post, deleted: true);
        } on Object catch (e) {
          if (mounted) showError(context, e);
        }
      case 'close':
        final close = !post.closed;
        try {
          final updated = await api.close(post, close);
          if (mounted) {
            setState(() {
              post
                ..closed = updated.closed
                ..canComment = updated.canComment;
            });
          }
          widget.onChanged?.call();
          postChanges.changed(post);
          if (mounted) showInfo(context, close ? 'Comments closed' : 'Comments open again');
        } on Object catch (e) {
          if (mounted) showError(context, e);
        }
      case 'reactions':
        await showReactions(context, ReactionTarget.post(post));
      case 'history':
        await _history();
      case 'bookmark' || 'lurk' || 'lock':
        await _toggle(action);
      case 'report':
        await reportContent(context, kind: 'post', target: post.hpid, project: post.isProject, what: 'this post');
    }
  }

  Future<void> _history() => push<void>(
    context,
    RevisionsPage(title: 'Edit history', current: post.message, load: (api) => api.postRevisions(post)),
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final nc = context.nc;
    final theme = Theme.of(context);
    final muted = TextStyle(color: nc.muted, fontSize: 12.5);
    final showTarget = post.isProject || post.from.id != post.to.id;

    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Avatar(info: post.from, size: 40, onTap: () => openUser(context, post.from.id)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                children: [
                  GestureDetector(
                    onTap: () => openUser(context, post.from.id),
                    child: Text(post.from.username, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (showTarget) ...[
                    Icon(Icons.arrow_right, size: 18, color: nc.muted),
                    GestureDetector(
                      onTap: () => post.isProject ? openProject(context, post.to.id) : openUser(context, post.to.id),
                      child: Text(
                        post.isProject ? post.to.name : post.to.username,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: post.isProject ? theme.colorScheme.primary : null,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    message: fullTime(post.time),
                    child: Text(shortTime(post.time), style: muted),
                  ),
                  if (post.news)
                    Text(
                      'NEWS',
                      style: muted.copyWith(color: nc.news, fontWeight: FontWeight.bold),
                    ),
                  if (post.closed)
                    Tooltip(
                      message: 'Comments are closed',
                      child: Icon(Icons.lock_outline, size: 13, color: nc.muted),
                    ),
                  if (post.revisions > 0)
                    InkWell(
                      onTap: _history,
                      child: Text('edited', style: muted.copyWith(decoration: TextDecoration.underline)),
                    ),
                ],
              ),
            ],
          ),
        ),
        _overflow(),
      ],
    );

    final body = ContextMenu(
      icons: true,
      items: _menuItems,
      onSelected: _menu,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: MessageView(
                post.message,
                collapsedHeight: widget.full ? null : 360,
                // in the lists a long press of the finger drags the post
                selectable: widget.full || isDesktop,
                onTap: widget.full ? null : () => openPost(context, post),
              ),
            ),
            ReactionBar(target: ReactionTarget.post(post), onChanged: _reacted),
            const SizedBox(height: 4),
            MessageActions(child: _actions()),
          ],
        ),
      ),
    );

    if (widget.full) return Card(clipBehavior: Clip.antiAlias, child: body);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PostDrag(
            post: post,
            child: InkWell(
              focusNode: _focus,
              // its own also shows for the focus of what is inside: the text, the buttons
              focusColor: Colors.transparent,
              onTap: () => openPost(context, post),
              child: ListenableBuilder(
                listenable: _focus,
                builder: (_, child) =>
                    ColoredBox(color: _focus.hasPrimaryFocus ? theme.focusColor : Colors.transparent, child: child),
                child: body,
              ),
            ),
          ),
          if (_expanded) PostPage.inline(post: post, focusComment: post.comments == 0),
        ],
      ),
    );
  }

  Widget _actions() {
    final nc = context.nc;
    return Row(
      children: [
        _VoteButton(
          icon: Icons.arrow_upward,
          active: post.vote == 1,
          color: nc.good,
          onTap: () => _vote(1),
          tooltip: 'Upvote',
        ),
        Tooltip(
          message: 'Who voted',
          child: VotesButton(
            load: (api) => api.postVotes(post),
            child: SizedBox(
              width: 28,
              height: 32,
              child: Center(
                child: Text(
                  '${post.rate}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: post.rate > 0 ? nc.good : (post.rate < 0 ? nc.bad : nc.muted),
                  ),
                ),
              ),
            ),
          ),
        ),
        _VoteButton(
          icon: Icons.arrow_downward,
          active: post.vote == -1,
          color: nc.bad,
          onTap: () => _vote(-1),
          tooltip: 'Downvote',
        ),
        const SizedBox(width: 8),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: nc.muted, visualDensity: VisualDensity.compact),
          onPressed: widget.full ? null : _comments,
          icon: Icon(_expanded ? Icons.chat_bubble : Icons.chat_bubble_outline, size: 18),
          label: Text('${post.comments}'),
        ),
        ReactionButton(target: ReactionTarget.post(post), onChanged: _reacted),
        const Spacer(),
        IconButton(
          tooltip: post.bookmarked ? 'Remove bookmark' : 'Bookmark',
          visualDensity: VisualDensity.compact,
          icon: Icon(
            post.bookmarked ? Icons.bookmark : Icons.bookmark_border,
            size: 20,
            color: post.bookmarked ? Theme.of(context).colorScheme.primary : nc.muted,
          ),
          onPressed: () => _toggle('bookmark'),
        ),
        IconButton(
          tooltip: 'Share',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.share_outlined, size: 20, color: nc.muted),
          onPressed: () => _menu('share'),
        ),
      ],
    );
  }

  Widget _overflow() => PopupMenuButton<String>(
    tooltip: 'More',
    icon: Icon(Icons.more_horiz, color: context.nc.muted),
    onSelected: _menu,
    itemBuilder: (_) => _menuItems(),
  );

  List<PopupMenuEntry<String>> _menuItems() => [
    const PopupMenuItem(
      value: 'copy',
      child: ListTile(leading: Icon(Icons.link), title: Text('Copy link')),
    ),
    const PopupMenuItem(
      value: 'browser',
      child: ListTile(leading: Icon(Icons.open_in_browser), title: Text('Open in browser')),
    ),
    PopupMenuItem(
      value: 'lurk',
      child: ListTile(
        leading: Icon(post.lurked ? Icons.visibility_off_outlined : Icons.visibility_outlined),
        title: Text(post.lurked ? 'Stop lurking' : 'Lurk (follow comments)'),
      ),
    ),
    PopupMenuItem(
      value: 'lock',
      child: ListTile(
        leading: Icon(post.locked ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
        title: Text(post.locked ? 'Enable notifications' : 'Disable notifications'),
      ),
    ),
    if (post.canEdit)
      const PopupMenuItem(
        value: 'edit',
        child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit')),
      ),
    if (post.canDelete)
      PopupMenuItem(
        value: 'close',
        child: ListTile(
          leading: Icon(post.closed ? Icons.lock_open_outlined : Icons.lock_outline),
          title: Text(post.closed ? 'Reopen comments' : 'Close comments'),
        ),
      ),
    if (post.reactions.isNotEmpty)
      const PopupMenuItem(
        value: 'reactions',
        child: ListTile(leading: Icon(Icons.add_reaction_outlined), title: Text('Who reacted')),
      ),
    if (post.revisions > 0)
      const PopupMenuItem(
        value: 'history',
        child: ListTile(leading: Icon(Icons.history), title: Text('Edit history')),
      ),
    if (post.canDelete)
      const PopupMenuItem(
        value: 'delete',
        child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Delete')),
      ),
    if (post.from.id != context.read<AppState>().myId)
      const PopupMenuItem(
        value: 'report',
        child: ListTile(leading: Icon(Icons.flag_outlined), title: Text('Report')),
      ),
  ];
}

class _VoteButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.active,
    required this.color,
    required this.onTap,
    required this.tooltip,
  });
  final IconData icon;
  final bool active;
  final Color color;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      isSelected: active,
      icon: Icon(icon, size: 20, color: active ? color : context.nc.muted),
      onPressed: onTap,
    );
  }
}
