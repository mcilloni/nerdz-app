import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/notification_center.dart';
import 'package:nerdz/ui/composer_page.dart';
import 'package:nerdz/widgets/logo.dart';
import 'package:nerdz/widgets/media_upload.dart';
import 'package:nerdz/widgets/post_list.dart';
import 'package:provider/provider.dart';

enum FeedFilter { all, following, italian, english }

/// The home: the latest posts from users and projects.
class FeedPage extends StatefulWidget {
  const new({required this.controller, super.key, this.leading});
  final PostListController controller;
  final Widget? leading;

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> with WidgetsBindingObserver {
  /// The API tells of the notifications as they come, not of the new posts: they are asked for.
  static const _every = Duration(minutes: 1);
  Timer? _checks;

  FeedFilter _filter = FeedFilter.all;
  late final PostListController _list = widget.controller;

  /// The post being written in the wide layout: kept when the window gets narrow.
  final _draft = DraftController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checks = Timer.periodic(_every, (_) => _list.check());
  }

  /// Not while the app is hidden; at once when it is back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!NotificationCenter.isVisible(state)) {
      _checks?.cancel();
      _checks = null;
    } else if (_checks == null) {
      _checks = Timer.periodic(_every, (_) => _list.check());
      unawaited(_list.check());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _checks?.cancel();
    _draft.dispose();
    super.dispose();
  }

  Future<List<Post>> Function(Post?) _loader(NerdzApi api) =>
      (older) => switch (_filter) {
        FeedFilter.all => api.home(older: older),
        FeedFilter.following => api.home(older: older, following: true),
        FeedFilter.italian => api.home(older: older, lang: 'it'),
        FeedFilter.english => api.home(older: older, lang: 'en'),
      };

  Future<void> _write() async {
    final post = await push<Post>(context, ComposerPage.newPost(draft: _draft.text.trim().isEmpty ? null : _draft));
    if (post != null) _list.prepend(post);
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<NerdzApi>();
    final wide = isWide(context);
    const labels = {
      FeedFilter.all: 'Everything',
      FeedFilter.following: 'Following',
      FeedFilter.italian: 'Italiano',
      FeedFilter.english: 'English',
    };
    // as on the website, it loads the home again
    final logo = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: _list.reload,
        child: const NerdzLogo(style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1)),
      ),
    );
    final filters = ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      children: [
        for (final f in FeedFilter.values)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              label: Text(labels[f]!),
              selected: _filter == f,
              onSelected: (_) => setState(() => _filter = f),
            ),
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        leading: widget.leading,
        title: wide
            ? Row(
                children: [
                  logo,
                  const SizedBox(width: 12),
                  Expanded(child: SizedBox(height: 48, child: filters)),
                ],
              )
            : logo,
        bottom: wide
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: SizedBox(height: 48, child: filters),
              ),
      ),
      floatingActionButton: wide
          ? null
          : FloatingActionButton(
              heroTag: 'feed-write',
              tooltip: 'New post',
              onPressed: _write,
              child: const Icon(Icons.edit),
            ),
      body: PostList(
        key: ValueKey(_filter),
        controller: _list,
        header: wide ? ComposerPage.inline(draft: _draft, onPosted: _list.prepend) : null,
        emptyMessage: _filter == FeedFilter.following ? 'Follow someone to see their posts here' : 'No posts',
        loader: olderLoader(_loader(api)),
      ),
    );
  }
}
