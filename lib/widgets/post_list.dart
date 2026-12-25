import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:nerdz/api/models.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/post_card.dart';

/// Loads the page of posts that follows [current] (empty: the first page).
typedef PostLoader = Future<List<Post>> Function(List<Post> current);

class PostListController {
  _PostListState? _state;
  Future<void> refresh() => _state?._refresh() ?? Future.value();

  /// Loads the list again, from the top.
  void reload() => _state?._reload();
  void prepend(Post p) => _state?._prepend(p);

  /// Goes to the top, with the posts written meanwhile.
  void scrollToTop() => _state?._scrollToTop();

  /// Looks for new posts, and leaves the list as the user is reading it.
  Future<void> check() => _state?._check() ?? Future.value();
}

/// An infinite list of posts with pull to refresh.
class PostList extends StatefulWidget {
  const new({
    super.key,
    required this.loader,
    this.controller,
    this.header,
    this.emptyMessage = 'Nothing here yet',
    this.emptyIcon = Icons.forum_outlined,
  });

  final PostLoader loader;
  final PostListController? controller;
  final Widget? header;
  final String emptyMessage;
  final IconData emptyIcon;

  @override
  State<PostList> createState() => _PostListState();
}

class _PostListState extends State<PostList> {
  final _posts = <Post>[];
  final _scroll = ScrollController();
  bool _loading = false;
  bool _done = false;
  Object? _error;

  /// The first page, when it has new posts that wait for the user: shown at once they would move
  /// what is being read.
  List<Post>? _waiting;
  bool _checking = false;

  static String _idOf(Post p) => '${p.type}${p.hpid}';

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 800) _more();
    });
    _more();
  }

  @override
  void didUpdateWidget(PostList old) {
    super.didUpdateWidget(old);
    widget.controller?._state = this;
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    _scroll.dispose();
    super.dispose();
  }

  /// Bumped by a refresh: a page asked for before it belongs to the old list
  int _generation = 0;

  Future<void> _more() async {
    if (_loading || _done) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.loader(List.unmodifiable(_posts));
      if (!mounted || generation != _generation) return;
      final seen = _posts.map(_idOf).toSet();
      setState(() {
        _posts.addAll(page.where((p) => !seen.contains(_idOf(p))));
        _done = page.isEmpty;
      });
    } on Object catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    _generation++;
    setState(() {
      _posts.clear();
      _waiting = null;
      _done = false;
      _loading = false;
    });
    await _more();
  }

  void _reload() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_refresh());
  }

  /// Asks for the first page again. The posts already here get its votes and counters; the new
  /// ones are shown at the top, or wait there if the user is reading further down, or writing.
  Future<void> _check() async {
    // the first page is on its way
    if (_checking || (_loading && _posts.isEmpty)) return;
    _checking = true;
    final generation = _generation;
    try {
      final page = await widget.loader(const []);
      if (!mounted || generation != _generation) return;
      final fresh = {for (final p in page) _idOf(p): p};
      setState(() {
        for (final p in _posts) {
          final now = fresh[_idOf(p)];
          if (now != null) p.update(now);
        }
        _waiting = _newOf(page).isEmpty ? null : page;
        if (_waiting != null && _atTop && !_writing) _showWaiting();
      });
    } on Object catch (_) {
      // offline: the next check
    } finally {
      _checking = false;
    }
  }

  bool get _atTop => !_scroll.hasClients || _scroll.position.pixels <= 8;

  /// A text field of the list has the focus: a comment, or a new post.
  bool get _writing {
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused != null &&
        focused.findAncestorWidgetOfExactType<EditableText>() != null &&
        focused.findAncestorStateOfType<_PostListState>() == this;
  }

  List<Post> _newOf(List<Post> page) {
    final seen = _posts.map(_idOf).toSet();
    return page.where((p) => !seen.contains(_idOf(p))).toList();
  }

  void _showWaiting() {
    final page = _waiting;
    if (page == null) return;
    _waiting = null;
    final added = _newOf(page);
    if (added.length == page.length) {
      // nothing in common with the list: other posts may be missing in between, so it starts again
      _generation++;
      _posts
        ..clear()
        ..addAll(page);
      _done = false;
      _loading = false;
      _error = null;
      return;
    }
    // by time: the user may have written one after them
    for (final p in added.reversed) {
      final i = _posts.indexWhere((o) => !o.time.isAfter(p.time));
      _posts.insert(i < 0 ? _posts.length : i, p);
    }
  }

  void _prepend(Post p) => setState(() => _posts.insert(0, p));

  void _scrollToTop() {
    if (_waiting != null) setState(_showWaiting);
    unawaited(_check());
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    Widget footer;
    if (_error != null) {
      footer = EmptyState(icon: Icons.cloud_off, message: '$_error', onRetry: _more);
    } else if (_loading) {
      footer = const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (_posts.isEmpty) {
      footer = EmptyState(icon: widget.emptyIcon, message: widget.emptyMessage);
    } else {
      footer = const SizedBox(height: 80);
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: Stack(
        children: [
          _list(footer),
          if (_waiting case final page?)
            Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: FilledButton.icon(
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  label: Text(_newLabel(_newOf(page).length, page.length)),
                  onPressed: _scrollToTop,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// With a whole page of them, there may be more.
  static String _newLabel(int added, int page) => switch (added) {
    1 => '1 new post',
    _ when added == page => 'New posts',
    _ => '$added new posts',
  };

  Widget _list(Widget footer) {
    final header = widget.header;
    final extra = header == null ? 0 : 1;
    return ListView.builder(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      itemCount: _posts.length + extra + 1,
      // the posts that move down keep their state: the comments open below them, a video
      findChildIndexCallback: (key) {
        final i = _posts.indexWhere((p) => ValueKey(_idOf(p)) == key);
        return i < 0 ? null : i + extra;
      },
      itemBuilder: (context, i) {
        if (header != null && i == 0) return header;
        final k = i - extra;
        if (k == _posts.length) return footer;
        final p = _posts[k];
        return PostCard(key: ValueKey(_idOf(p)), post: p, onDeleted: (d) => setState(() => _posts.remove(d)));
      },
    );
  }
}

/// Loader for the lists paginated with the last post (home, boards, search).
PostLoader olderLoader(Future<List<Post>> Function(Post? older) f) =>
    (current) => f(current.isEmpty ? null : current.last);
