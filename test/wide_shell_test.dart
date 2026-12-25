import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/main.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/deck.dart';
import 'package:nerdz/state/notification_center.dart';
import 'package:nerdz/state/page_spec.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/account_settings_page.dart';
import 'package:nerdz/ui/conversation_page.dart';
import 'package:nerdz/ui/feed_page.dart';
import 'package:nerdz/ui/login_page.dart';
import 'package:nerdz/ui/media_page.dart';
import 'package:nerdz/ui/notifications_page.dart';
import 'package:nerdz/ui/post_page.dart';
import 'package:nerdz/ui/profile_page.dart';
import 'package:nerdz/ui/search_page.dart';
import 'package:nerdz/ui/settings_page.dart';
import 'package:nerdz/ui/shell.dart';
import 'package:nerdz/widgets/logo.dart';
import 'package:nerdz/widgets/media_drop.dart';
import 'package:nerdz/widgets/mouse_back.dart';
import 'package:nerdz/widgets/page_keys.dart';
import 'package:nerdz/widgets/post_card.dart';
import 'package:nerdz/widgets/post_extras.dart';
import 'package:nerdz/widgets/tour.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _info(int id, String username) => {
  'id': id,
  'name': username,
  'username': username,
  'website': '',
  'image': '',
  'closed': false,
  'type': 'user',
};

const _names = {1: 'tester', 2: 'ada', 3: 'nessuno', 4: 'doch'};

Post _post(int pid) => Post.fromJson({
  'hpid': pid,
  'pid': pid,
  'message': 'text of post $pid',
  'time': '2026-12-13T08:10:00Z',
  'from': _info(pid % 3 + 2, _names[pid % 3 + 2]!),
  'to': _info(pid % 3 + 2, _names[pid % 3 + 2]!),
  'type': 'user',
  'canComment': true,
  'canBookmark': true,
  'canLurk': true,
  'comments': 1,
});

class _FakeApi extends NerdzApi {
  final sent = <String>[];
  final read = <String>[];
  final uploads = <String>[];

  /// What the uploads wait for, when a test holds them.
  Completer<void>? upload;
  bool manyComments = false;
  bool manyMessages = false;

  /// The messages of the conversations, when they come in pages of 10.
  int pagedMessages = 0;
  bool failsOlder = false;

  /// Written by the tests, by pid.
  final written = <int, List<Comment>>{};

  UserProfile _user(int id) => UserProfile.fromJson({'info': _info(id, _names[id]!), 'personal': <String, Object>{}});

  @override
  Future<UserProfile> me() async => _user(1);

  @override
  Future<UserProfile> user(Object id) async => _user(id is int ? id : 2);

  @override
  Future<Settings> settings() async => Settings.fromJson({
    'boardLang': 'it',
    'languages': ['en', 'it'],
  });

  @override
  Future<List<Post>> home({Post? older, bool following = false, String? lang, int n = 20}) async => older == null
      ? [for (var i = newest; i > max(0, newest - 9); i--) _post(i)..comments = i == 9 ? commentsOf9 : 1]
      : [];

  /// The last post of the home, and the comments of the post 9.
  int newest = 9;
  int commentsOf9 = 1;

  @override
  Future<List<Post>> boardPosts(BoardType type, int id, {Post? older, int n = 20}) async =>
      older == null ? [_post(20 + id)] : [];

  @override
  Future<List<(Post, DateTime)>> bookmarks({DateTime? before}) async => [];

  @override
  Future<Post> postOf(BoardType type, int boardId, int pid) async => _post(pid);

  @override
  Future<List<Info>> mutedUsers(Post p) async => [];

  @override
  Future<List<Comment>> comments(Post p, {int? older, int n = 20}) async => [
    for (var i = 0; i < (manyComments ? 15 : 1); i++)
      Comment.fromJson({
        'hcid': p.pid * 100 + i,
        'hpid': p.hpid,
        'message': manyComments ? 'comment number $i' : 'comment on ${p.pid}',
        'time': '2026-12-13T09:10:00Z',
        'from': _info(1, 'tester'),
        'to': _info(1, 'tester'),
      }),
    ...?written[p.pid],
  ];

  @override
  Future<Comment> newComment(Post p, String message) async {
    sent.add('${p.pid}: $message');
    final c = Comment.fromJson({
      'hcid': p.pid * 100 + 50 + sent.length,
      'hpid': p.hpid,
      'message': message,
      'time': '2026-12-13T10:10:00Z',
      'from': _info(1, 'tester'),
      'to': _info(1, 'tester'),
      'canDelete': true,
    });
    (written[p.pid] ??= []).add(c);
    return c;
  }

  @override
  Future<void> deleteComment(Post p, Comment c) async => written[p.pid]!.removeWhere((o) => o.hcid == c.hcid);

  @override
  Future<void> voteComment(Post p, Comment c, int vote) async {}

  static final _votes = [
    Vote(Info.fromJson(_info(3, 'nessuno')), -1),
    Vote(Info.fromJson(_info(2, 'ada')), 1),
    Vote(Info.fromJson(_info(4, 'doch')), 1),
  ];

  @override
  Future<List<Vote>> postVotes(Post p) async => _votes;

  @override
  Future<List<Vote>> commentVotes(Post p, Comment c) async => _votes;

  @override
  Future<void> votePost(Post p, int vote) async {}

  @override
  Future<Counts> counts() async => const Counts(2, 1);

  @override
  Future<Counts> markRead({Post? post}) => counts();

  @override
  Future<Counts> markNotificationRead(NotificationItem n) => counts();

  @override
  Future<List<NotificationItem>> notifications({DateTime? before, bool unreadOnly = false, int n = 30}) async => [
    if (unreadOnly)
      NotificationItem.fromJson({
        'type': 'user_comment',
        'from': _info(2, 'ada'),
        'board': _info(3, 'nessuno'),
        'pid': 4,
        'hpid': 4,
        'time': '2026-12-13T09:10:00Z',
        'count': 1,
      }),
  ];

  @override
  Future<List<Conversation>> conversations() async => [
    for (final id in [2, 3])
      Conversation.fromJson({
        'from': _info(id, _names[id]!),
        'to': _info(1, 'tester'),
        'lastMessage': 'last of ${_names[id]}',
        'time': '2026-12-13T09:10:00Z',
      }),
  ];

  @override
  Future<List<Pm>> conversation(int other, {int? older, int n = 30}) async {
    if (pagedMessages > 0) {
      if (older != null && failsOlder) throw ApiException(0, 'offline');
      final newest = (older ?? pagedMessages + 1) - 1;
      return [
        for (var i = newest; i > max(0, newest - 10); i--)
          Pm.fromJson({
            'pmid': i,
            'from': _info(other, _names[other]!),
            'to': _info(1, 'tester'),
            'message': 'message number $i',
            'time': '2026-12-13T09:10:00Z',
          }),
      ];
    }
    // all of them are in the first page
    if (older != null) return [];
    read.add(_names[other]!);
    return [
      for (final (i, mine) in [
        for (var i = 0; i < (manyMessages ? 15 : 1); i++) ...[false, true],
      ].indexed)
        Pm.fromJson({
          'pmid': i + 1,
          'from': mine ? _info(1, 'tester') : _info(other, _names[other]!),
          'to': mine ? _info(other, _names[other]!) : _info(1, 'tester'),
          'message': '${mine ? 'to' : 'from'} ${_names[other]}',
          'time': '2026-12-13T09:10:00Z',
        }),
    ];
  }

  @override
  Future<Post> newPost(BoardType type, int board, String message, {String? lang, bool news = false}) async {
    sent.add('post on ${type.name} $board: $message');
    return _post(40 + sent.length);
  }

  @override
  Future<MediaFile> uploadMedia(String name, int length, Stream<List<int>> Function() open, {bool retry = true}) async {
    uploads.add(name);
    await upload?.future;
    return MediaFile.fromJson({'id': name, 'type': 'image', 'url': 'https://i.nerdz.eu/$name'});
  }

  @override
  Future<void> deleteConversation(int other) async {}

  @override
  Future<Pm> sendPm(int other, String message) async {
    sent.add('pm $other: $message');
    return (await conversation(other)).first;
  }

  @override
  Future<List<UserProfile>> searchUsers(String q) async => [];

  @override
  Future<List<ProjectProfile>> searchProjects(String q) async => [];

  @override
  Future<List<Post>> searchPosts(String q, {Post? older}) async => [];

  @override
  Future<Trends> trends() async => Trends.fromJson({'popular': <Object>[], 'newest': <Object>[]});
}

/// Without the plugins and the websocket.
class _FakeCenter extends NotificationCenter {
  new(super.api);
  final live = StreamController<LiveEvent>.broadcast();

  @override
  Stream<LiveEvent> get events => live.stream;

  @override
  Future<void> start({required bool enabled}) => refresh();
}

const _wide = Size(1500, 900);
const _narrow = Size(420, 900);

void _resize(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

/// With [tour], as if the user never saw it.
Future<_FakeApi> _start(WidgetTester tester, {Size size = _wide, bool tour = false}) async {
  _resize(tester, size);
  final api = _FakeApi();
  final app = AppState(api)
    ..me = await api.me()
    ..tourWanted = tour
    ..status = SessionStatus.loggedIn;
  // when a test calls this twice the app starts again
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<NerdzApi>.value(value: api),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<NotificationCenter>(create: (_) => _FakeCenter(api)),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [rootRoutes],
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.dark),
        builder: (_, child) => MouseBack(
          navigator: navigatorKey,
          onlyNarrow: true,
          child: PageKeys(child: child!),
        ),
        home: const Shell(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

Finder get _posts => find.byType(PostPage);
Finder _column(int pid) => find.ancestor(of: find.text('comment on $pid'), matching: _posts);
Finder _button(String tooltip, {Finder? of}) =>
    of == null ? find.byTooltip(tooltip) : find.descendant(of: of, matching: find.byTooltip(tooltip));
Finder _card(int pid) => find.ancestor(of: find.text('text of post $pid'), matching: find.byType(PostCard)).first;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _doubleTap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pump(const Duration(milliseconds: 80));
  await _tap(tester, f);
}

FontStyle? _titleStyle(WidgetTester tester, String title) =>
    tester.renderObject<RenderParagraph>(find.text(title)).text.style?.fontStyle;

/// The home looks for new posts every minute.
Future<void> _minute(WidgetTester tester) async {
  await tester.pump(const Duration(minutes: 1));
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [_wide, _narrow]) {
    testWidgets('new posts appear by themselves at the top of the home (${size.width.toInt()})', (tester) async {
      final api = await _start(tester, size: size);
      api
        ..newest = 11
        ..commentsOf9 = 42;
      expect(find.text('text of post 11'), findsNothing);
      await _minute(tester);
      expect(find.text('text of post 11'), findsOneWidget);
      expect(find.textContaining('new post'), findsNothing);
      final y = [
        for (final i in [11, 10, 9]) tester.getTopLeft(find.text('text of post $i')).dy,
      ];
      expect(y, [...y]..sort());
      expect(find.descendant(of: _card(9), matching: find.text('42')), findsOneWidget);
    });
  }

  testWidgets('further down the new posts wait for the user, who does not lose the place', (tester) async {
    final api = await _start(tester, size: const Size(1500, 500));
    final list = tester.state<ScrollableState>(find.ancestor(of: _card(9), matching: find.byType(Scrollable)).first);
    list.position.jumpTo(400);
    await tester.pumpAndSettle();
    api.newest = 11;
    await _minute(tester);
    expect(list.position.pixels, 400);
    expect(find.text('text of post 11'), findsNothing);
    await _tap(tester, find.text('2 new posts'));
    expect(list.position.pixels, 0);
    expect(find.text('text of post 11'), findsOneWidget);
    expect(find.text('2 new posts'), findsNothing);
  });

  testWidgets('after a long time the home starts again from the new posts', (tester) async {
    final api = await _start(tester);
    api.newest = 60;
    await _minute(tester);
    expect(find.text('text of post 60'), findsOneWidget);
    expect(find.text('text of post 9'), findsNothing);
  });

  testWidgets('new posts wait while the user writes, and the comments below a post stay open', (tester) async {
    final api = await _start(tester);
    await _tap(tester, find.descendant(of: _card(9), matching: find.byIcon(Icons.chat_bubble_outline)));
    expect(find.text('comment on 9'), findsOneWidget);
    final field = find.descendant(of: _card(9), matching: find.byType(TextField));
    await tester.tap(field);
    await tester.enterText(field, 'half a comment');
    api.newest = 10;
    await _minute(tester);
    expect(find.text('text of post 10'), findsNothing);
    await _tap(tester, find.text('1 new post'));
    expect(find.text('text of post 10'), findsOneWidget);
    expect(find.text('comment on 9'), findsOneWidget);
    expect(find.text('half a comment'), findsOneWidget);
  });

  testWidgets('a click on the votes opens a small menu with who voted, a tap the panel', (tester) async {
    await _start(tester);
    final votes = find.descendant(of: _card(9), matching: find.byType(VotesButton));
    await tester.tap(votes, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.byType(VotesList), findsNothing);
    expect(find.text('2 up · 1 down'), findsOneWidget);
    // the upvotes first
    final names = [
      for (final b in tester.widgetList<MenuItemButton>(find.byType(MenuItemButton))) (b.child! as Text).data,
    ];
    expect(names, ['ada', 'doch', 'nessuno']);
    // next to the number
    final distance = tester.getTopLeft(find.text('2 up · 1 down')) - tester.getBottomLeft(votes);
    expect(distance.distance, lessThan(60));
    // again, and it closes
    await tester.tap(votes, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    // and with a click elsewhere
    await tester.tap(votes, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(1400, 700), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    // a voter opens their profile, in a column
    await tester.tap(votes, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(MenuItemButton, 'doch'));
    expect(find.byType(MenuItemButton), findsNothing);
    expect(find.byType(ProfilePage), findsOneWidget);
    await _tap(tester, votes);
    expect(find.byType(VotesList), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the votes of a comment have the menu too', (tester) async {
    await _start(tester);
    await _tap(tester, find.descendant(of: _card(9), matching: find.byIcon(Icons.chat_bubble_outline)));
    final votes = find.descendant(
      of: find.ancestor(of: find.text('comment on 9'), matching: find.byType(PostPage)),
      matching: find.byType(VotesButton),
    );
    await tester.tap(votes.last, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('2 up · 1 down'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('Home looks for new posts at once', (tester) async {
    final api = await _start(tester);
    api.newest = 10;
    await _tap(tester, find.byIcon(Icons.home));
    expect(find.text('text of post 10'), findsOneWidget);
  });

  testWidgets('the logo loads the home again, from the top', (tester) async {
    final api = await _start(tester, size: const Size(1500, 500));
    final list = tester.state<ScrollableState>(find.ancestor(of: _card(9), matching: find.byType(Scrollable)).first);
    list.position.jumpTo(400);
    await tester.pumpAndSettle();
    // the last one was deleted
    api.newest = 8;
    await _tap(tester, find.byType(NerdzLogo));
    expect(list.position.pixels, 0);
    expect(find.text('text of post 8'), findsOneWidget);
    expect(find.text('text of post 9'), findsNothing);
  });

  testWidgets('hidden, the app does not look for new posts; it does when it is back', (tester) async {
    final api = await _start(tester);
    void state(AppLifecycleState s) => tester.binding.handleAppLifecycleStateChanged(s);
    addTearDown(() => state(AppLifecycleState.resumed));
    state(AppLifecycleState.inactive);
    state(AppLifecycleState.hidden);
    api.newest = 10;
    await tester.pump(const Duration(minutes: 5));
    state(AppLifecycleState.inactive);
    expect(find.text('text of post 10', skipOffstage: false), findsNothing);
    state(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('text of post 10'), findsOneWidget);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    rootRoutes.routes.clear();
  });

  test('a spec survives being saved, and a broken one is skipped', () {
    final people = PageSpec.people(Info.fromJson(_info(2, 'ada')), 'following/users');
    for (final spec in [people, const PageSpec.post(BoardType.project, 'a:b', 7), const PageSpec.search('#c')]) {
      expect(PageSpec.decode(spec.encode())!.encode(), spec.encode());
    }
    expect(PageSpec.decode('{"kind":"unknown"}'), isNull);
    expect(PageSpec.decode('nonsense'), isNull);
  });

  testWidgets('the layout follows the size of the window', (tester) async {
    await _start(tester, size: _narrow);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    _resize(tester, _wide);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsOneWidget);
    // a phone held sideways
    _resize(tester, const Size(900, 400));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('a tap reuses the column, unless it is persistent', (tester) async {
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    expect(_column(9), findsOneWidget);
    await _tap(tester, find.text('text of post 8'));
    expect(_column(9), findsNothing);
    expect(_column(8), findsOneWidget);

    expect(_titleStyle(tester, 'doch.8'), FontStyle.italic);
    await _doubleTap(tester, find.text('doch.8'));
    expect(_titleStyle(tester, 'doch.8'), isNot(FontStyle.italic));
    await _tap(tester, find.text('text of post 7'));
    expect(_column(8), findsOneWidget);
    expect(_column(7), findsOneWidget);
    // already open: no copy
    await _tap(tester, find.text('text of post 8').first);
    expect(_posts, findsNWidgets(2));

    await _tap(tester, _button('Close column', of: _column(7)));
    expect(_posts, findsOneWidget);
  });

  testWidgets('a column where the user writes is not replaced, and asks before closing', (tester) async {
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    await tester.enterText(find.descendant(of: _column(9), matching: find.byType(TextField)), 'a draft');
    await _tap(tester, find.text('text of post 8'));
    expect(find.text('a draft'), findsOneWidget);
    expect(_posts, findsNWidgets(2));
    await _tap(tester, _button('Close column', of: _column(9)));
    await _tap(tester, find.text('Cancel'));
    expect(find.text('a draft'), findsOneWidget);
  });

  testWidgets('the persistent columns come back at the next start', (tester) async {
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    await _doubleTap(tester, find.text('ada.9'));
    await _tap(tester, find.text('text of post 8'));
    expect(_posts, findsNWidgets(2));

    rootRoutes.routes.clear();
    await _start(tester);
    expect(_column(9), findsOneWidget);
    expect(_posts, findsOneWidget);
    await _tap(tester, _button('Close column'));
    rootRoutes.routes.clear();
    await _start(tester);
    expect(_posts, findsNothing);
  });

  testWidgets('a post dragged to the right becomes a column', (tester) async {
    await _start(tester);
    final drag = await tester.startGesture(
      tester.getCenter(find.text('text of post 9')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(find.text('Drop here for a new column'), findsOneWidget);
    await drag.moveTo(const Offset(1300, 400));
    await tester.pumpAndSettle();
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('Drop here for a new column'), findsNothing);
    expect(_column(9), findsOneWidget);
    // a tap does not replace it
    await _tap(tester, find.text('text of post 8'));
    expect(_posts, findsNWidgets(2));

    // dropped nowhere, nothing opens
    final cancelled = await tester.startGesture(
      tester.getCenter(find.text('text of post 7')),
      kind: PointerDeviceKind.mouse,
    );
    await cancelled.moveBy(const Offset(0, 60));
    await tester.pumpAndSettle();
    await cancelled.up();
    await tester.pumpAndSettle();
    expect(find.text('Drop here for a new column'), findsNothing);
    expect(_posts, findsNWidgets(2));
  });

  group('the tour', () {
    final welcome = find.textContaining('Welcome to NERDZ');
    const rest = Duration(milliseconds: 600);
    AppState app(WidgetTester tester) => tester.element(find.byType(MaterialApp)).read<AppState>();
    Future<void> settle(WidgetTester tester) async {
      // the wait starts from the new size
      await tester.pump();
      await tester.pump(rest);
      await tester.pumpAndSettle();
    }

    testWidgets('comes up when the window rests after it got wide, once', (tester) async {
      await _start(tester, size: _narrow, tour: true);
      await settle(tester);
      expect(welcome, findsNothing);
      // still being resized
      for (var w = 900.0; w < 1500; w += 100) {
        _resize(tester, Size(w, 900));
        await tester.pump(const Duration(milliseconds: 300));
        expect(welcome, findsNothing);
      }
      await settle(tester);
      expect(welcome, findsOneWidget);
      // narrow, there is nothing to explain
      _resize(tester, _narrow);
      await settle(tester);
      expect(welcome, findsNothing);
      expect(app(tester).tourWanted, isTrue);
      _resize(tester, _wide);
      await settle(tester);
      expect(welcome, findsOneWidget);
      await _tap(tester, _button('Close'));
      expect(welcome, findsNothing);
      expect(app(tester).tourWanted, isFalse);
      expect((await SharedPreferences.getInstance()).getBool('tour'), isFalse);
      _resize(tester, _narrow);
      await settle(tester);
      _resize(tester, _wide);
      await settle(tester);
      expect(welcome, findsNothing);
    });

    testWidgets('goes through its slides, with the mouse and the keys', (tester) async {
      await _start(tester, tour: true);
      await settle(tester);
      expect(welcome, findsOneWidget);
      expect(_button('Back'), findsNothing);
      await _tap(tester, _button('Next'));
      expect(find.text('The home'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('Open things next to it'), findsOneWidget);
      await _tap(tester, _button('Back'));
      await _tap(tester, _button('Back'));
      expect(welcome, findsOneWidget);
      for (var i = 0; i < 7; i++) {
        expect(tester.takeException(), isNull);
        await _tap(tester, _button('Next'));
      }
      expect(find.text('Happy NERDZing!'), findsOneWidget);
      expect(_button('Next'), findsNothing);
      // the button that had the focus is gone
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('Private messages'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('dot 7')));
      await _tap(tester, find.widgetWithText(FilledButton, 'Close'));
      expect(find.text('Happy NERDZing!'), findsNothing);
      expect(app(tester).tourWanted, isFalse);
      expect((await SharedPreferences.getInstance()).getBool('tour'), isFalse);
    });

    testWidgets('waits for a dialog to close, fits a small window, and Esc ends it', (tester) async {
      await _start(tester, size: _narrow, tour: true);
      showDialog<void>(
        context: tester.element(find.byType(FeedPage)),
        builder: (_) => const AlertDialog(content: Text('news')),
      );
      _resize(tester, const Size(840, 480));
      await settle(tester);
      expect(welcome, findsNothing);
      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      await settle(tester);
      expect(welcome, findsOneWidget);
      for (var i = 0; i < 7; i++) {
        await _tap(tester, _button('Next'));
        expect(tester.takeException(), isNull);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Happy NERDZing!'), findsNothing);
    });

    testWidgets('starts again from the settings, at once or at the next switch', (tester) async {
      await _start(tester);
      await settle(tester);
      expect(welcome, findsNothing);
      await _tap(tester, _button('Settings'));
      final tick = find.byType(CheckboxListTile);
      bool? ticked() => tester.widget<CheckboxListTile>(tick).value;
      await tester.ensureVisible(find.text(replayTour));
      await tester.pumpAndSettle();
      await _tap(tester, tick);
      expect(ticked(), isTrue);
      // not a switch
      _resize(tester, const Size(1400, 900));
      await settle(tester);
      expect(welcome, findsNothing);
      await _tap(tester, find.text(replayTour));
      expect(welcome, findsOneWidget);
      await _tap(tester, _button('Close'));
      expect(ticked(), isFalse);
      await _tap(tester, tick);
      _resize(tester, _narrow);
      await settle(tester);
      _resize(tester, _wide);
      await settle(tester);
      expect(welcome, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app(tester).tourWanted, isFalse);
    });

    testWidgets('is only for who is logged in', (tester) async {
      SharedPreferences.setMockInitialValues({});
      _resize(tester, _wide);
      final api = _FakeApi();
      final state = AppState(api)
        ..tourWanted = true
        ..status = SessionStatus.loggedOut;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<NerdzApi>.value(value: api),
            ChangeNotifierProvider<AppState>.value(value: state),
            ChangeNotifierProvider<NotificationCenter>(create: (_) => _FakeCenter(api)),
          ],
          child: const NerdzApp(),
        ),
      );
      await settle(tester);
      expect(find.byType(LoginPage), findsOneWidget);
      expect(welcome, findsNothing);
      state
        ..me = await api.me()
        ..status = SessionStatus.loggedIn
        ..notifyListeners();
      await settle(tester);
      expect(welcome, findsOneWidget);
      api.onUnauthorized!();
      await settle(tester);
      expect(find.byType(LoginPage), findsOneWidget);
      expect(welcome, findsNothing);
      expect(state.tourWanted, isTrue);
    });
  });

  testWidgets('a post dragged to the edges scrolls the columns', (tester) async {
    SharedPreferences.setMockInitialValues({
      savedColumnsKey: [
        for (final pid in [8, 6, 5, 4]) PageSpec.post(BoardType.user, 2, pid, label: 'ada').encode(),
      ],
    });
    await _start(tester);
    final bar = find.byWidgetPredicate((w) => w is Scrollbar && (w.thumbVisibility ?? false));
    final scroll = tester.widget<Scrollbar>(bar).controller!;
    final area = tester.getRect(bar);
    final drag = await tester.startGesture(
      tester.getCenter(find.text('text of post 9')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(40, 0));
    await tester.pumpAndSettle();
    // the space for the new column is at the end
    expect(scroll.offset, scroll.position.maxScrollExtent);
    await drag.moveTo(area.center);
    await tester.pumpAndSettle();
    expect(scroll.offset, scroll.position.maxScrollExtent);
    // the hand is never still: the columns only go one way, and the space stays below the pointer
    final space = find.byKey(const ValueKey('drop'));
    await drag.moveTo(area.centerLeft + const Offset(20, 0));
    for (var i = 0; i < 40; i++) {
      final before = scroll.offset;
      await drag.moveBy(Offset(i.isEven ? 1 : -1, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(scroll.offset, lessThanOrEqualTo(before));
      expect(tester.getRect(space).inflate(60).contains(area.centerLeft + const Offset(20, 0)), isTrue);
    }
    expect(scroll.offset, lessThan(scroll.position.maxScrollExtent - 100));
    // held still
    await drag.moveTo(area.centerLeft + const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    // the space follows the pointer
    expect(tester.getTopLeft(find.text('Drop here for a new column')).dx, lessThan(area.left + 360));
    await drag.moveTo(area.centerRight - const Offset(20, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(scroll.offset, greaterThan(0));
    // out of the columns it stops
    final slot = tester.getTopLeft(space).dx + scroll.offset;
    await drag.moveTo(area.centerLeft - const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(scroll.offset, lessThan(scroll.position.maxScrollExtent));
    // and the space waits where it was
    expect(tester.getTopLeft(space).dx + scroll.offset, moreOrLessEquals(slot));
    await drag.moveTo(area.centerLeft + const Offset(20, 0));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    await drag.up();
    await tester.pumpAndSettle();
    final deck = tester.element(find.byType(NavigationRail)).read<Deck>();
    expect(deck.columns, hasLength(5));
    expect(_column(9), findsOneWidget);
    expect(tester.getTopLeft(_column(9)).dx, area.left);
  });

  testWidgets('the comments open below the post, in the home', (tester) async {
    final api = await _start(tester);
    await _tap(tester, find.descendant(of: _card(9), matching: find.byIcon(Icons.chat_bubble_outline)));
    expect(find.descendant(of: _card(9), matching: find.text('comment on 9')), findsOneWidget);
    await tester.enterText(find.descendant(of: _card(9), matching: find.byType(TextField)), 'hello');
    await _tap(tester, _button('Send', of: _card(9)));
    expect(api.sent, ['9: hello']);
    await _tap(tester, find.descendant(of: _card(9), matching: find.byIcon(Icons.chat_bubble)));
    expect(find.text('comment on 9'), findsNothing);
  });

  testWidgets('a vote in a column shows in the home too', (tester) async {
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    await _tap(tester, _button('Upvote', of: _column(9)));
    expect(find.descendant(of: _card(9), matching: find.text('1')), findsNWidgets(2)); // votes, comments
  });

  testWidgets('a notification opens its post on the right, and the pane stays until closed', (tester) async {
    await _start(tester);
    await _tap(tester, _button('Notifications'));
    await _tap(tester, find.text('ada commented on nessuno.4'));
    expect(_column(4), findsOneWidget);
    expect(find.text('ada commented on nessuno.4'), findsOneWidget);
    await _tap(tester, _button('Close').first);
    expect(find.text('ada commented on nessuno.4'), findsNothing);
    expect(_column(4), findsOneWidget);
  });

  testWidgets('what is in the Me pane opens as columns', (tester) async {
    await _start(tester);
    await _tap(tester, _button('Me'));
    await _tap(tester, find.text('Bookmarks'));
    expect(find.text('No bookmarks yet'), findsOneWidget);
    await _tap(tester, find.text('View your profile'));
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.text('No bookmarks yet'), findsNothing);
    // a page opened from the column stays in it: back returns
    await _tap(tester, find.text('text of post 21'));
    expect(_column(21), findsOneWidget);
    await _tap(tester, find.byType(BackButton));
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(_posts, findsNothing);
  });

  testWidgets('the settings cover the columns, and leave them as they were', (tester) async {
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    await tester.enterText(find.descendant(of: _column(9), matching: find.byType(TextField)), 'a draft');
    await _tap(tester, _button('Settings'));
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('a draft'), findsNothing);
    await _tap(tester, _button('Home'));
    expect(find.text('a draft'), findsOneWidget);
  });

  testWidgets('conversations are columns like the others', (tester) async {
    var api = await _start(tester);
    final chats = find.byType(ConversationPage);
    Finder name(String who) => find.descendant(of: chats, matching: find.text(who));
    FontStyle? style(String who) => tester.widget<Text>(name(who)).style?.fontStyle;

    await _tap(tester, _button('Messages'));
    expect(find.text('last of ada'), findsOneWidget);
    expect(find.byType(FeedPage), findsOneWidget);
    expect(api.read, isEmpty);
    // the next page takes the place of the one opened by a tap
    await _tap(tester, find.text('last of ada'));
    expect(style('ada'), FontStyle.italic);
    await _tap(tester, find.text('last of nessuno'));
    expect(chats, findsOneWidget);
    expect(find.text('from nessuno'), findsOneWidget);
    // not the one of what the user is writing
    await tester.enterText(find.descendant(of: chats, matching: find.byType(TextField)), 'to finish');
    await _tap(tester, find.text('last of ada'));
    expect(chats, findsNWidgets(2));
    expect(find.text('to finish'), findsOneWidget);
    await _doubleTap(tester, name('ada'));
    expect(style('ada'), isNull);
    // the list closes, they stay
    await _tap(tester, _button('Close').first);
    expect(find.text('last of ada'), findsNothing);
    expect(chats, findsNWidgets(2));
    await _tap(tester, find.text('text of post 9'));
    expect(_column(9), findsOneWidget);

    rootRoutes.routes.clear();
    api = await _start(tester);
    expect(chats, findsNWidgets(2));
    expect(find.text('from ada'), findsOneWidget);
    expect(api.read, unorderedEquals(['ada', 'nessuno']));
  });

  testWidgets('deleting a conversation closes its column', (tester) async {
    await _start(tester);
    await _tap(tester, _button('Messages'));
    await _tap(tester, find.text('last of ada'));
    await _tap(
      tester,
      find.descendant(of: find.byType(ConversationPage), matching: find.byType(PopupMenuButton<String>)),
    );
    await _tap(tester, find.text('Delete conversation'));
    await _tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    expect(find.byType(ConversationPage), findsNothing);
    expect(find.text('last of nessuno'), findsOneWidget);
  });

  testWidgets('hidden pages do not count as on screen', (tester) async {
    await _start(tester);
    final center = tester.element(find.byType(Shell)).read<NotificationCenter>();
    await _tap(tester, _button('Messages'));
    await _tap(tester, find.text('last of ada'));
    await _doubleTap(tester, find.descendant(of: find.byType(ConversationPage), matching: find.text('ada')));
    await _tap(tester, _button('Close').first);
    await _tap(tester, find.text('text of post 9'));
    expect(center.openPosts.values, ['ada.9']);
    expect(center.openConversations.values, ['ada']);
    await _tap(tester, _button('Settings'));
    expect(center.openPosts, isEmpty);
    expect(center.openConversations, isEmpty);
    await _tap(tester, _button('Home'));
    expect(center.openPosts.values, ['ada.9']);
    expect(center.openConversations.values, ['ada']);
  });

  testWidgets('a conversation scrolled away is not read', (tester) async {
    final specs = [
      for (final pid in [6, 5]) PageSpec.post(BoardType.user, 2, pid, label: 'ada'),
    ];
    final chat = PageSpec.conversation(Info.fromJson(_info(2, 'ada')));
    SharedPreferences.setMockInitialValues({
      savedColumnsKey: [
        for (final s in [...specs, chat]) s.encode(),
      ],
    });
    final api = await _start(tester);
    final center = tester.element(find.byType(Shell)).read<NotificationCenter>();
    expect(center.openPosts.values, unorderedEquals(['ada.6', 'doch.5']));
    expect(center.openConversations, isEmpty);
    expect(api.read, isEmpty);
    await _tap(tester, _button('Messages'));
    await _tap(tester, find.text('last of ada'));
    expect(center.openConversations.values, ['ada']);
    expect(api.read, ['ada']);
  });

  testWidgets('what is open and written moves between the layouts', (tester) async {
    await _start(tester, size: _narrow);
    await _tap(tester, find.text('text of post 9'));
    await tester.enterText(find.byType(TextField), 'a draft');
    _resize(tester, _wide);
    await tester.pumpAndSettle();
    expect(rootRoutes.pages, hasLength(1));
    expect(_column(9), findsOneWidget);
    expect(find.text('a draft'), findsOneWidget);
    expect(find.text('text of post 8'), findsOneWidget);

    _resize(tester, _narrow);
    await tester.pumpAndSettle();
    expect(rootRoutes.pages, hasLength(2));
    expect(find.text('a draft'), findsOneWidget);
    await _tap(tester, find.byType(BackButton));
    expect(find.byType(NavigationBar), findsOneWidget);

    await _tap(tester, find.byIcon(Icons.mail_outline));
    await _tap(tester, find.text('last of ada'));
    await tester.enterText(find.byType(TextField), 'a message');
    _resize(tester, _wide);
    await tester.pumpAndSettle();
    expect(find.text('a message'), findsOneWidget);
    expect(find.text('last of nessuno'), findsOneWidget);

    // back to the narrow layout, with the messages of both alive
    _resize(tester, _narrow);
    await tester.pumpAndSettle();
    expect(find.text('a message'), findsOneWidget);
    await _tap(tester, find.byType(BackButton));
    await _tap(tester, find.text('last of nessuno'));
    expect(find.text('from nessuno'), findsOneWidget);
  });

  testWidgets('back closes what is open over the home', (tester) async {
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    await _tap(tester, _button('Notifications'));
    await _tap(tester, _button('Settings'));
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await back();
    expect(find.byType(SettingsPage), findsNothing);
    final deck = tester.element(_column(9)).read<Deck>();
    expect(deck.pane, DeckPane.notifications);
    await back();
    expect(deck.pane, isNull);
    await back();
    expect(_posts, findsNothing);
  });

  testWidgets('back in the narrow layout does not touch the hidden columns', (tester) async {
    await _start(tester);
    await _tap(tester, _button('Notifications'));
    final deck = tester.element(find.byType(NavigationRail)).read<Deck>();
    _resize(tester, _narrow);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(deck.pane, DeckPane.notifications);
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets('the back button of the mouse leaves the page, in the narrow layout', (tester) async {
      await _start(tester, size: _narrow);
      Future<void> back() async {
        await tester.tapAt(const Offset(200, 400), buttons: kBackMouseButton, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
      }

      await _tap(tester, find.text('text of post 9'));
      expect(_posts, findsOneWidget);
      await back();
      // on Android the system does it: here it would go back twice
      expect(_posts, platform == TargetPlatform.linux ? findsNothing : findsOneWidget);
      if (platform == TargetPlatform.android) return;
      // nothing to leave
      await back();
      expect(find.byType(FeedPage), findsOneWidget);
      _resize(tester, _wide);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('text of post 9'));
      await back();
      expect(_posts, findsOneWidget);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('the back button of the mouse goes back in the column under it', (tester) async {
    await _start(tester);
    Future<void> back(Finder over) async {
      await tester.tapAt(tester.getCenter(over), buttons: kBackMouseButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
    }

    final profile = find.byType(ProfilePage);
    openUser(tester.element(_card(9)), 2);
    await tester.pumpAndSettle();
    await _tap(tester, find.descendant(of: profile, matching: find.text('text of post 22')));
    expect(_column(22), findsOneWidget);
    expect(profile, findsNothing);
    // the home has nowhere to go
    await back(find.byType(FeedPage));
    expect(_column(22), findsOneWidget);
    await back(_column(22));
    expect(_column(22), findsNothing);
    expect(profile, findsOneWidget);
    // the first page of the column stays
    await back(profile);
    expect(profile, findsOneWidget);

    await _tap(tester, _button('Settings'));
    await _tap(tester, find.text('Blacklist and whitelist'));
    expect(find.byType(UserListsPage), findsOneWidget);
    await back(find.byType(UserListsPage));
    expect(find.byType(UserListsPage), findsNothing);
    expect(find.byType(SettingsPage), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a persistent search comes back with its last text', (tester) async {
    await _start(tester);
    openHashtag(tester.element(_card(9)), 'c');
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, '#c');
    await tester.enterText(field, '#dart');
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    await _doubleTap(tester, find.text('Search').last);
    rootRoutes.routes.clear();
    await _start(tester);
    expect(find.widgetWithText(TextField, '#dart'), findsOneWidget);
  });

  for (final platform in TargetPlatform.values) {
    testWidgets('ctrl+enter sends a comment and a message', (tester) async {
      final api = await _start(tester);
      Future<void> ctrlEnter() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await _tap(tester, find.text('text of post 9'));
      await tester.enterText(find.descendant(of: _column(9), matching: find.byType(TextField)), 'in the column');
      await ctrlEnter();
      await _tap(tester, find.descendant(of: _card(8), matching: find.byIcon(Icons.chat_bubble_outline)));
      await tester.enterText(find.descendant(of: _card(8), matching: find.byType(TextField)), 'in the home');
      await ctrlEnter();
      await _tap(tester, _button('Messages'));
      await _tap(tester, find.text('last of ada'));
      await tester.enterText(find.byType(TextField).last, 'a message');
      await ctrlEnter();
      expect(api.sent, ['9: in the column', '8: in the home', 'pm 2: a message']);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a reply of many lines pushes the thread up', (tester) async {
    final api = await _start(tester, size: const Size(1500, 500));
    api.manyComments = true;
    await _tap(tester, find.text('text of post 9'));
    final list = find.descendant(of: _posts, matching: find.byType(Scrollable)).first;
    await tester.drag(list, const Offset(0, -3000));
    await tester.pumpAndSettle();
    final field = find.descendant(of: _posts, matching: find.byType(TextField));
    double gap() => tester.getBottomLeft(list).dy - tester.getBottomLeft(find.text('comment number 14')).dy;
    final before = gap();
    final top = tester.getTopLeft(field).dy;
    await tester.enterText(field, 'one\ntwo\nthree\nfour\nfive');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(field).dy, lessThan(top - 50));
    expect(gap(), moreOrLessEquals(before, epsilon: 1));
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(gap(), moreOrLessEquals(before, epsilon: 1));

    // from the middle of the thread too
    await tester.drag(list, const Offset(0, 300));
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(list).position;
    final bottom = position.pixels + position.viewportDimension;
    await tester.enterText(field, 'one\ntwo\nthree\nfour\nfive');
    await tester.pumpAndSettle();
    expect(position.pixels + position.viewportDimension, moreOrLessEquals(bottom, epsilon: 1));
  });

  testWidgets('the home rests on the left, and moves to the edge when a column opens', (tester) async {
    await _start(tester);
    final rail = tester.getTopRight(find.byType(NavigationRail)).dx;
    double gap() => tester.getTopLeft(find.byType(FeedPage)).dx - rail;
    expect(gap(), inInclusiveRange(10, 40));
    await _tap(tester, find.text('text of post 9'));
    expect(gap(), lessThan(2));
    await _tap(tester, _button('Close column'));
    expect(gap(), inInclusiveRange(10, 40));
  });

  testWidgets('the comments of a post in the home and in a column are the same', (tester) async {
    await _start(tester);
    final home = find.byType(FeedPage);
    Finder count(Finder of, int n) => find.descendant(
      of: of,
      matching: find.descendant(of: find.byWidgetPredicate((w) => w is TextButton), matching: find.text('$n')),
    );
    await _tap(tester, find.text('text of post 9'));
    final column = find.byWidgetPredicate((w) => w is PostPage && !w.inline);
    await _tap(tester, find.descendant(of: _card(9), matching: find.byIcon(Icons.chat_bubble_outline)));

    // written in the home, then in the column
    await tester.enterText(find.descendant(of: _card(9), matching: find.byType(TextField)), 'from the home');
    await _tap(tester, _button('Send', of: _card(9)));
    expect(find.descendant(of: column, matching: find.text('from the home')), findsOneWidget);
    await tester.enterText(find.descendant(of: column, matching: find.byType(TextField)), 'from the column');
    await _tap(tester, _button('Send', of: column));
    expect(find.descendant(of: home, matching: find.text('from the column')), findsOneWidget);
    expect(count(_card(9), 3), findsOneWidget);
    expect(count(column, 3), findsOneWidget);

    // voted and deleted
    Finder tile(Finder of) => find
        .ancestor(
          of: find.descendant(of: of, matching: find.text('from the home')),
          matching: find.byType(Row),
        )
        .first;
    Finder comment(Finder of) => find.ancestor(of: tile(of), matching: find.byType(AnimatedContainer)).first;
    Finder text(Finder of, String s) => find.descendant(of: of, matching: find.text(s));
    await _tap(tester, find.descendant(of: comment(column), matching: find.byIcon(Icons.arrow_upward)));
    expect(text(comment(home), '1'), findsOneWidget);
    await _tap(tester, _button('More', of: comment(column)));
    await _tap(tester, find.text('Delete'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete'));
    expect(find.text('from the home'), findsNothing);
    expect(count(_card(9), 2), findsOneWidget);
    expect(count(column, 2), findsOneWidget);
  });

  testWidgets('a live comment is counted once, with the post open twice', (tester) async {
    final api = await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    await _tap(tester, find.descendant(of: _card(9), matching: find.byIcon(Icons.chat_bubble_outline)));
    final center = tester.element(find.byType(Shell)).read<NotificationCenter>() as _FakeCenter;
    await api.newComment(_post(9), 'live');
    center.live.add(LiveEvent({'type': 'user_comment', 'profile': 'ada', 'pid': '9'}));
    await tester.pumpAndSettle();
    expect(find.text('live'), findsNWidgets(2));
    expect(find.widgetWithText(TextButton, '2'), findsNWidgets(2));
  });

  testWidgets('the filters are next to the logo in the wide layout, below it in the narrow one', (tester) async {
    await _start(tester);
    final logo = find.byType(NerdzLogo);
    final filter = find.text('Everything');
    expect(tester.getCenter(filter).dy, moreOrLessEquals(tester.getCenter(logo).dy, epsilon: 6));
    _resize(tester, _narrow);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(filter).dy, greaterThan(tester.getBottomLeft(logo).dy));
  });

  testWidgets('the logo is in the middle of the login page', (tester) async {
    _resize(tester, _narrow);
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => AppState(_FakeApi()),
        child: MaterialApp(theme: buildTheme(Brightness.dark), home: const LoginPage()),
      ),
    );
    expect(tester.getCenter(find.byType(NerdzLogo)).dx, _narrow.width / 2);
    expect(tester.getSize(find.byType(NerdzLogo)).width, lessThan(300));
  });

  testWidgets('the home keeps room for the buttons of the editor', (tester) async {
    await _start(tester);
    void check() {
      final last = tester.getTopRight(find.byIcon(Icons.format_list_bulleted)).dx;
      expect(last, lessThan(tester.getTopLeft(find.byType(SegmentedButton<bool>)).dx));
    }

    check();
    await _tap(tester, find.text('text of post 9'));
    check();
    // too small for both: only the columns scroll
    await _tap(tester, _button('Close column'));
    _resize(tester, const Size(840, 900));
    await tester.pumpAndSettle();
    check();
    await _tap(tester, find.text('text of post 8'));
    check();
    final home = tester.getRect(find.byType(FeedPage));
    expect(home.left, inInclusiveRange(60, 70));
    expect(tester.getTopLeft(_column(8)).dx, moreOrLessEquals(home.right, epsilon: 2));
    await tester.dragFrom(Offset(home.right + 40, 400), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(FeedPage)), home);
    expect(tester.getTopRight(_column(8)).dx, lessThanOrEqualTo(840));
    // a drag brings its space in sight
    final drag = await tester.startGesture(
      tester.getCenter(find.text('text of post 7')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(40, 0));
    await tester.pumpAndSettle();
    await drag.moveTo(const Offset(800, 400));
    await tester.pumpAndSettle();
    await drag.up();
    await tester.pumpAndSettle();
    expect(_column(7), findsOneWidget);
    expect(_column(8), findsOneWidget);
  });

  testWidgets('the window grows when a column does not fit', (tester) async {
    final grown = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('eu.nerdz.app/window'), (
      c,
    ) async {
      if (c.method == 'grow') grown.add(c.arguments);
      return null;
    });
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    expect(grown, isEmpty);
    await _tap(tester, _button('Close column'));
    _resize(tester, const Size(1000, 900));
    await tester.pumpAndSettle();
    expect(grown, isEmpty);
    await _tap(tester, find.text('text of post 9'));
    expect(grown, [725 + 360 - (1000 - 65)]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a window that gets wide starts from the home', (tester) async {
    final grown = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('eu.nerdz.app/window'), (
      c,
    ) async {
      if (c.method == 'grow') grown.add(c.arguments);
      return null;
    });
    const spec = PageSpec.post(BoardType.user, 2, 6, label: 'ada');
    SharedPreferences.setMockInitialValues({
      savedColumnsKey: [spec.encode()],
    });
    await _start(tester, size: _narrow);
    void atHome(int columns) {
      final home = tester.getRect(find.byType(FeedPage));
      expect(home.left, inInclusiveRange(60, 70));
      expect(tester.getTopLeft(_posts.first).dx, moreOrLessEquals(home.right, epsilon: 2));
      expect(_posts, findsNWidgets(columns));
    }

    await _tap(tester, find.text('text of post 9'));
    _resize(tester, const Size(893, 900));
    await tester.pumpAndSettle();
    atHome(2);
    // also when the columns were scrolled before
    await tester.dragFrom(const Offset(800, 400), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(FeedPage)).dx, inInclusiveRange(60, 70));
    expect(tester.getTopLeft(_posts.first).dx, lessThan(600));
    grown.clear();
    _resize(tester, _narrow);
    await tester.pumpAndSettle();
    _resize(tester, const Size(893, 900));
    await tester.pumpAndSettle();
    atHome(2);
    // the user is resizing: the window does not change size by itself
    expect(grown, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  for (final platform in [TargetPlatform.android, TargetPlatform.linux]) {
    testWidgets('the mouse scrolls the columns with the bar and the wheel', (tester) async {
      SharedPreferences.setMockInitialValues({
        savedColumnsKey: [
          for (final pid in [9, 8, 6, 5]) PageSpec.post(BoardType.user, 2, pid, label: 'ada').encode(),
        ],
      });
      await _start(tester);
      final bar = find.byWidgetPredicate((w) => w is Scrollbar && (w.thumbVisibility ?? false));
      double offset() => tester.widget<Scrollbar>(bar).controller!.offset;
      final area = tester.getRect(bar);
      final onBar = area.bottomLeft + const Offset(60, -5);
      // the columns end above it
      double space() => area.bottom - tester.getRect(_posts.first).bottom;
      expect(space(), platform == TargetPlatform.android ? 4 : 12);

      if (platform == TargetPlatform.android) {
        // a finger does not take the bar
        await tester.dragFrom(onBar, const Offset(0, -30));
        await tester.pumpAndSettle();
        expect(tester.widget<Scrollbar>(bar).interactive, isFalse);
        expect(offset(), 0);
      }

      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      Future<void> wheel(Offset at, Offset delta) async {
        await tester.sendEventToBinding(mouse.hover(at));
        await tester.sendEventToBinding(mouse.scroll(delta));
        await tester.pumpAndSettle();
      }

      const down = Offset(0, 50);
      final header = area.topLeft + const Offset(60, 28);
      await wheel(header, down);
      expect(offset(), 50);
      await wheel(onBar, down);
      expect(offset(), 100);
      // in a thread it scrolls the thread, and the columns with shift
      await wheel(area.center, down);
      expect(offset(), 100);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await wheel(area.center, down);
      expect(offset(), 150);
      await wheel(header, down);
      expect(offset(), 200);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      // the sideways wheel, or two fingers on a touchpad
      await wheel(area.center, const Offset(-150, 0));
      expect(offset(), 50);
      await wheel(header, const Offset(0, -500));
      expect(offset(), 0);

      await tester.dragFrom(onBar, const Offset(100, 0), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(offset(), greaterThan(100));
      expect(space(), 12);
      // they fit
      _resize(tester, const Size(2600, 900));
      await tester.pumpAndSettle();
      expect(tester.getRect(_posts.first).bottom, 900);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a middle click on the header closes a column or a pane', (tester) async {
    await _start(tester);
    Future<void> middle(Offset at) async {
      await tester.tapAt(at, buttons: kTertiaryButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
    }

    await _tap(tester, find.text('text of post 9'));
    final header = tester.getTopLeft(_column(9)) + const Offset(60, 28);
    // not on what is below the header
    await middle(header + const Offset(0, 200));
    expect(_column(9), findsOneWidget);
    await tester.enterText(find.descendant(of: _column(9), matching: find.byType(TextField)), 'a draft');
    await middle(header);
    await _tap(tester, find.text('Cancel'));
    expect(_column(9), findsOneWidget);
    await middle(header);
    await _tap(tester, find.text('Discard'));
    expect(_posts, findsNothing);

    await _tap(tester, _button('Notifications'));
    final pane = find.byType(NotificationsPage);
    await middle(tester.getTopLeft(pane) + const Offset(60, 28));
    expect(pane.hitTestable(), findsNothing);
    // the home has nothing to close
    await middle(tester.getTopLeft(find.byType(FeedPage)) + const Offset(60, 28));
    expect(find.byType(FeedPage), findsOneWidget);
  });

  for (final platform in TargetPlatform.values) {
    testWidgets('ctrl+enter posts, once', (tester) async {
      final api = await _start(tester);
      Future<void> ctrlEnter() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      final home = find.descendant(of: find.byType(FeedPage), matching: find.byType(TextField)).first;
      await tester.enterText(home, 'from the home');
      await ctrlEnter();
      expect(api.sent, ['post on user 1: from the home']);
      expect(tester.widget<TextField>(home).controller!.text, isEmpty);
      // on the board of a user
      openUser(tester.element(_card(9)), 2);
      await tester.pumpAndSettle();
      final profile = find.byType(ProfilePage);
      await _tap(tester, find.descendant(of: profile, matching: find.byType(FloatingActionButton)));
      await tester.enterText(find.byType(TextField).last, 'on a board');
      await ctrlEnter();
      expect(api.sent.skip(1), ['post on user 2: on a board']);
      expect(profile, findsOneWidget);
    }, variant: TargetPlatformVariant.only(platform));
  }

  group('the text of the messages', () {
    const desktop = TargetPlatformVariant({TargetPlatform.linux, TargetPlatform.macOS, TargetPlatform.windows});
    const mobile = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
    late List<String> copied;
    setUp(() => copied = []);

    void clipboard(WidgetTester tester) =>
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
          if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text'] as String);
          return null;
        });

    /// Drags the mouse over the whole of [text].
    Future<void> select(WidgetTester tester, Finder text) async {
      final box = tester.getRect(text);
      final mouse = await tester.startGesture(box.centerLeft + const Offset(1, 0), kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= 10; i++) {
        await mouse.moveTo(Offset.lerp(box.centerLeft, box.centerRight, i / 10)!);
        await tester.pump();
      }
      await mouse.up();
      await tester.pumpAndSettle();
    }

    Future<void> click(WidgetTester tester, Offset at, {int buttons = kPrimaryButton}) async {
      await tester.tapAt(at, kind: PointerDeviceKind.mouse, buttons: buttons);
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
    }

    PopupMenuItem<String> copy(WidgetTester tester) =>
        tester.widget(find.ancestor(of: find.text('Copy selected text'), matching: find.byType(PopupMenuItem<String>)));

    testWidgets('is selected with the mouse in the home, and copied from the menu', (tester) async {
      await _start(tester);
      clipboard(tester);
      final text = find.text('text of post 9');
      await select(tester, text);
      // neither opened nor dragged
      expect(_posts, findsNothing);
      await click(tester, tester.getTopLeft(text) + const Offset(20, 8), buttons: kSecondaryButton);
      expect(find.text('Copy link'), findsOneWidget);
      expect(find.text('Open in browser'), findsOneWidget);
      expect(copy(tester).enabled, isTrue);
      await _tap(tester, find.text('Copy selected text'));
      expect(copied, ['text of post 9']);
      expect(_posts, findsNothing);
    }, variant: desktop);

    testWidgets('still opens its post with a click, once', (tester) async {
      await _start(tester);
      final text = find.text('text of post 9');
      await click(tester, tester.getCenter(text));
      expect(_column(9), findsOneWidget);
      // the menu of a post with nothing selected
      await click(tester, tester.getTopLeft(_card(8)) + const Offset(200, 20), buttons: kSecondaryButton);
      expect(copy(tester).enabled, isFalse);
      expect(find.text('Copy link'), findsOneWidget);
    }, variant: desktop);

    testWidgets('of a comment has the menu of the comment', (tester) async {
      await _start(tester);
      clipboard(tester);
      await click(tester, tester.getCenter(find.text('text of post 9')));
      final text = find.text('comment on 9');
      await select(tester, text);
      await click(tester, tester.getTopLeft(text) + const Offset(20, 8), buttons: kSecondaryButton);
      expect(find.text('Quote'), findsOneWidget);
      expect(find.text('Copy link'), findsNothing);
      await _tap(tester, find.text('Copy selected text'));
      expect(copied, ['comment on 9']);
      // a selection elsewhere takes its place
      await select(tester, find.text('text of post 8'));
      await click(tester, tester.getTopLeft(text) + const Offset(20, 8), buttons: kSecondaryButton);
      expect(copy(tester).enabled, isFalse);
    }, variant: desktop);

    testWidgets('of a private message has a menu too', (tester) async {
      await _start(tester);
      clipboard(tester);
      await _tap(tester, _button('Messages'));
      await _tap(tester, find.text('last of ada'));
      final text = find.text('from ada');
      await select(tester, text);
      await click(tester, tester.getTopLeft(text) + const Offset(20, 8), buttons: kSecondaryButton);
      expect(find.text('Report'), findsOneWidget);
      await _tap(tester, find.text('Copy selected text'));
      expect(copied, ['from ada']);
    }, variant: desktop);

    testWidgets('is selected with a long press in the post and in the chat', (tester) async {
      await _start(tester, size: _narrow);
      await _tap(tester, find.text('text of post 9'));
      for (final text in ['text of post 9', 'comment on 9']) {
        await tester.longPressAt(tester.getTopLeft(find.text(text)) + const Offset(10, 8));
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsOneWidget);
      }
      await _tap(tester, find.byTooltip('Back'));
      await _tap(tester, find.byIcon(Icons.mail_outline));
      await _tap(tester, find.text('last of ada'));
      await tester.longPressAt(tester.getTopLeft(find.text('from ada')) + const Offset(10, 8));
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
      // what does not fit is in a second page of the bar
      final more = find.byTooltip('More').hitTestable();
      if (find.text('Report').evaluate().isEmpty) await _tap(tester, more);
      expect(find.text('Report'), findsOneWidget);
    }, variant: mobile);

    testWidgets('does not light up its card when it has the focus', (tester) async {
      await _start(tester, size: _narrow);
      final text = find.text('text of post 9');
      final ink = find.ancestor(of: text, matching: find.byType(InkWell)).first;
      final color = Theme.of(tester.element(ink)).focusColor.toARGB32();
      final lit = paints..something((_, args) => args.whereType<Paint>().any((p) => p.color.toARGB32() == color));
      RenderObject card() => Material.of(tester.element(ink)) as RenderObject;

      await select(tester, text);
      await click(tester, tester.getCenter(text));
      expect(_posts, findsNothing);
      expect(card(), isNot(lit));
      await click(tester, tester.getCenter(text));
      expect(_posts, findsOneWidget);
      await click(tester, tester.getCenter(find.byType(BackButton)));
      expect(card(), isNot(lit));
      // the keyboard still shows where it is
      tester.widget<InkWell>(ink).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      expect(card(), lit);
    }, variant: desktop);

    testWidgets('lets a swipe scroll the columns', (tester) async {
      SharedPreferences.setMockInitialValues({
        savedColumnsKey: [
          for (final pid in [9, 6, 3]) PageSpec.post(BoardType.user, 2, pid, label: 'ada').encode(),
        ],
      });
      await _start(tester);
      final before = tester.getTopLeft(_column(9)).dx;
      await tester.drag(find.text('comment on 9'), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(_column(9)).dx, lessThan(before - 100));
    }, variant: mobile);
  });

  testWidgets('a middle click on the field of a header pastes, and closes nothing', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('eu.nerdz.app/window'),
      (c) async => c.method == 'getPrimary' ? 'ada' : null,
    );
    await _start(tester);
    await _tap(tester, _button('Search'));
    final field = find.descendant(of: find.byType(SearchPage), matching: find.byType(TextField));
    await tester.tapAt(tester.getCenter(field), buttons: kTertiaryButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(field.hitTestable(), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a post that is open cannot be dropped again', (tester) async {
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    final drag = await tester.startGesture(
      tester.getCenter(find.descendant(of: _card(9), matching: find.text('text of post 9'))),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(40, 0));
    await drag.moveTo(const Offset(1300, 400));
    await tester.pumpAndSettle();
    expect(find.text("Can't open a pane twice"), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.text('Drop here for a new column'), findsNothing);
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text("Can't open a pane twice"), findsNothing);
    expect(_posts, findsOneWidget);
    // it is as it was: the next one takes its place
    await _tap(tester, find.text('text of post 8'));
    expect(_posts, findsOneWidget);
  });

  group('the columns move by their header', () {
    List<int> order(WidgetTester tester) => [
      for (final c in tester.element(find.byType(FeedPage)).read<Deck>().columns) c.top.spec.pid,
    ];
    Future<void> columns(WidgetTester tester, List<int> pids, {Size size = _wide}) async {
      SharedPreferences.setMockInitialValues({
        savedColumnsKey: [for (final p in pids) PageSpec.post(BoardType.user, 2, p, label: 'ada').encode()],
      });
      await _start(tester, size: size);
    }

    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      testWidgets('with ${kind.name}', (tester) async {
        await columns(tester, [9, 6]);
        await tester.enterText(find.descendant(of: _column(9), matching: find.byType(TextField)), 'a draft');
        final from = tester.getTopLeft(_column(9)) + const Offset(100, 28);
        final drag = await tester.startGesture(from, kind: kind);
        for (var i = 1; i <= 10; i++) {
          await drag.moveBy(const Offset(40, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(order(tester), [6, 9]);
        await drag.up();
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_column(6)).dx, lessThan(tester.getTopLeft(_column(9)).dx));
        expect(find.text('a draft'), findsOneWidget);
        // it is saved
        rootRoutes.routes.clear();
        await _start(tester);
        expect(order(tester), [6, 9]);
        // below the header nothing moves
        await tester.dragFrom(tester.getTopLeft(_column(6)) + const Offset(100, 500), const Offset(400, 0), kind: kind);
        await tester.pumpAndSettle();
        expect(order(tester), [6, 9]);
      });
    }

    testWidgets('and scroll at the edge', (tester) async {
      await columns(tester, [9, 6, 3, 2, 1]);
      final drag = await tester.startGesture(
        tester.getTopLeft(_column(9)) + const Offset(100, 28),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(30, 0));
      await drag.moveTo(const Offset(1490, 28));
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(order(tester).last, 9);
      expect(order(tester).toSet(), {9, 6, 3, 2, 1});
    });
  });

  group('a comment just sent is in sight', () {
    void inSight(WidgetTester tester, Finder comment, Finder field) {
      expect(comment.hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(comment).dy, lessThan(tester.getTopLeft(field).dy));
      expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(tester.view.physicalSize.height));
    }

    for (final (name, size) in [('column', const Size(1500, 500)), ('narrow layout', const Size(420, 500))]) {
      testWidgets('in the $name', (tester) async {
        final api = await _start(tester, size: size);
        api.manyComments = true;
        await _tap(tester, find.text('text of post 9'));
        final field = find.descendant(of: _posts, matching: find.byType(TextField));
        // from the top of the thread
        expect(find.text('comment number 14').hitTestable(), findsNothing);
        await tester.enterText(field, 'just\nsent');
        await tester.pumpAndSettle();
        await _tap(tester, _button('Send', of: _posts));
        inSight(tester, find.text('just\nsent'), field);
      });
    }

    testWidgets('in the home', (tester) async {
      await _start(tester, size: const Size(1500, 500));
      final icon = find.descendant(of: _card(9), matching: find.byIcon(Icons.chat_bubble_outline));
      await _tap(tester, icon);
      final field = find.descendant(of: _card(9), matching: find.byType(TextField));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      final feed = tester.state<ScrollableState>(find.ancestor(of: _card(9), matching: find.byType(Scrollable)).first);
      // the field at the bottom: the new comment pushes it out
      feed.position.jumpTo(feed.position.pixels + tester.getBottomLeft(field).dy - 490);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'just sent');
      await tester.pumpAndSettle();
      await _tap(tester, _button('Send', of: _card(9)));
      inSight(tester, find.text('just sent'), field);
    });
  });

  testWidgets('an image opens in a window over the wide layout, in a page in the narrow one', (tester) async {
    const url = 'https://example.com/a.png';
    await _start(tester);
    await _tap(tester, find.text('text of post 9'));
    final window = find.byType(Dialog);
    Future<void> open() async {
      openImage(tester.element(_posts), url);
      // the image never loads here
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await open();
    expect(window, findsOneWidget);
    expect(find.byType(FeedPage), findsOneWidget);
    // over the whole layout, not in the column
    expect(tester.getCenter(window).dx, _wide.width / 2);
    await tester.tap(find.descendant(of: window, matching: _button('Close')));
    await tester.pumpAndSettle();
    expect(window, findsNothing);
    // the background and Esc close it too
    await open();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(window, findsNothing);
    await open();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(window, findsNothing);
    expect(_column(9), findsOneWidget);

    _resize(tester, _narrow);
    await tester.pumpAndSettle();
    final pages = rootRoutes.pages.length;
    await open();
    expect(window, findsNothing);
    expect(rootRoutes.pages, hasLength(pages + 1));
  });

  testWidgets('the older messages load when the list gets near the top', (tester) async {
    for (final size in [_wide, _narrow]) {
      final api = await _start(tester, size: size);
      api.pagedMessages = 95;
      final spec = PageSpec.conversation(Info.fromJson(_info(2, 'ada')));
      unawaited(open<void>(tester.element(find.text('text of post 9')), spec));
      await tester.pumpAndSettle();
      final page = find.byType(ConversationPage);
      final list = tester.state<ScrollableState>(
        find.descendant(of: page, matching: find.byType(Scrollable)).hitTestable().first,
      );
      expect(find.text('message number 95'), findsOneWidget);
      expect(list.position.pixels, 0);

      // they do not move what is being read
      final extent = list.position.maxScrollExtent;
      list.position.jumpTo(extent - 100);
      await tester.pump();
      final bubble = find.descendant(of: page, matching: find.textContaining('message number')).hitTestable().first;
      final shown = find.text(tester.widget<Text>(bubble).textSpan!.toPlainText());
      final at = tester.getTopLeft(shown);
      await tester.pumpAndSettle();
      expect(list.position.maxScrollExtent, greaterThan(extent));
      expect(tester.getTopLeft(shown), at);

      api.failsOlder = true;
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final retry = find.text('Load older messages');
      expect(retry, findsOneWidget);
      api.failsOlder = false;
      await _tap(tester, retry);
      expect(retry, findsNothing);

      for (var i = 0; i < 20 && find.text('message number 1').evaluate().isEmpty; i++) {
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('message number 1'), findsOneWidget);
      expect(find.descendant(of: page, matching: find.byType(CircularProgressIndicator)), findsNothing);
    }
  });

  group('files of the other apps', () {
    late Directory dir;
    late String photo;
    late String text;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('nerdz_test');
      photo = (File('${dir.path}/photo.png')..writeAsBytesSync([1, 2, 3])).path;
      text = (File('${dir.path}/notes.txt')..writeAsStringSync('notes')).path;
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    Future<void> native(WidgetTester tester, String event, Object? args) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        filesChannel.name,
        filesChannel.codec.encodeMethodCall(MethodCall(event, args)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    List<double> at(WidgetTester tester, Finder f) => [tester.getCenter(f).dx, tester.getCenter(f).dy];
    Future<void> drop(WidgetTester tester, Finder on, List<String> files) =>
        native(tester, 'drop', {'at': at(tester, on), 'files': files});
    String written(WidgetTester tester, Finder page) =>
        tester.widget<TextField>(find.descendant(of: page, matching: find.byType(TextField)).last).controller!.text;
    const uploaded = '[img]https://i.nerdz.eu/photo.png[/img]';
    final linux = TargetPlatformVariant.only(TargetPlatform.linux);

    testWidgets('dropped on a thread go in its comment', (tester) async {
      final api = await _start(tester);
      await _tap(tester, find.text('text of post 9'));
      final comment = find.text('comment on 9');
      await native(tester, 'dragMove', at(tester, comment));
      expect(find.descendant(of: _posts, matching: find.text('Drop to upload')), findsOneWidget);
      await native(tester, 'dragLeave', null);
      expect(find.text('Drop to upload'), findsNothing);
      await drop(tester, comment, [text, photo]);
      expect(api.uploads, ['photo.png']);
      expect(written(tester, _posts), contains(uploaded));

      await drop(tester, comment, [text]);
      expect(api.uploads, hasLength(1));
      expect(find.text('Only images and videos can be uploaded'), findsOneWidget);
    }, variant: linux);

    testWidgets('dropped on a chat go in the message', (tester) async {
      final api = await _start(tester);
      await _tap(tester, find.byTooltip('Messages'));
      await _tap(tester, find.text('last of ada'));
      await drop(tester, find.text('from ada'), [photo]);
      expect(api.uploads, ['photo.png']);
      expect(written(tester, find.byType(ConversationPage)), contains(uploaded));
    }, variant: linux);

    testWidgets('are not taken behind a dialog', (tester) async {
      final api = await _start(tester);
      await _tap(tester, find.text('text of post 9'));
      final point = at(tester, find.text('comment on 9'));
      openImage(tester.element(_posts), 'https://example.com/a.png');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        filesChannel.name,
        filesChannel.codec.encodeMethodCall(
          MethodCall('drop', {
            'at': point,
            'files': [photo],
          }),
        ),
        (_) {},
      );
      await tester.pump();
      expect(api.uploads, isEmpty);
    }, variant: linux);

    testWidgets('copied are uploaded by a paste, and the text is pasted', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      Object? copied;
      messenger
        ..setMockMethodCallHandler(filesChannel, (_) async => copied)
        ..setMockMethodCallHandler(
          SystemChannels.platform,
          (c) async => c.method == 'Clipboard.getData' ? {'text': 'plain'} : null,
        );
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final api = await _start(tester);
      await _tap(tester, find.text('text of post 9'));
      await _tap(tester, find.descendant(of: _posts, matching: find.byType(TextField)));
      Future<void> paste() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await paste();
      expect(written(tester, _posts), 'plain');
      copied = {
        'files': [photo],
      };
      await paste();
      copied = {
        'image': Uint8List.fromList([1, 2]),
      };
      await paste();
      expect(api.uploads, ['photo.png', 'image.png']);
      expect(written(tester, _posts), startsWith('plain\n\n$uploaded'));
    }, variant: linux);

    testWidgets('finish in the draft when its field is gone', (tester) async {
      final api = await _start(tester);
      final hold = api.upload = Completer<void>();
      final composer = find.descendant(of: find.byType(FeedPage), matching: find.byType(TextField)).first;
      await drop(tester, composer, [photo]);
      String draft() => tester.widget<TextField>(composer).controller!.text;
      expect(draft(), contains('Uploading photo.png'));
      // the narrow layout has no composer in the home
      _resize(tester, _narrow);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
      _resize(tester, _wide);
      await tester.pumpAndSettle();
      expect(draft(), uploaded);
    }, variant: linux);
  });

  testWidgets('the media of a user open in a column', (tester) async {
    await _start(tester);
    unawaited(open<void>(tester.element(find.text('text of post 9')), PageSpec.media(Info.fromJson(_info(2, 'ada')))));
    await tester.pumpAndSettle();
    expect(find.byType(FeedPage), findsOneWidget);
    expect(find.byType(MediaPage), findsOneWidget);
    expect(find.text('Media of ada'), findsOneWidget);
    await _tap(tester, _button('Close column'));
    expect(find.byType(MediaPage), findsNothing);
  });

  group('the keys that scroll', () {
    ScrollPosition list(WidgetTester tester, Finder page) => tester
        .stateList<ScrollableState>(find.descendant(of: page, matching: find.byType(Scrollable)))
        .firstWhere((s) => s.widget.axis == Axis.vertical && s.position.maxScrollExtent > 100)
        .position;
    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('scroll the list under the mouse, by a page', (tester) async {
      final api = await _start(tester, size: const Size(1500, 500));
      api.manyComments = true;
      await _tap(tester, find.text('text of post 9'));
      final (home, thread) = (list(tester, find.byType(FeedPage)), list(tester, _posts));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byType(FeedPage)));
      await mouse.moveBy(const Offset(1, 1));
      await press(tester, LogicalKeyboardKey.pageDown);
      final page = home.viewportDimension - 40;
      expect(home.pixels, page);
      expect(thread.pixels, 0);
      // the header of a column is of its list
      await mouse.moveTo(tester.getTopLeft(_posts) + const Offset(60, 20));
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(home.pixels, page);
      expect(thread.pixels, thread.viewportDimension - 40);
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(thread.pixels, 0);
      // two quick ones are two pages
      await mouse.moveTo(tester.getCenter(find.byType(FeedPage)));
      await press(tester, LogicalKeyboardKey.pageUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(home.pixels, 2 * page);
      // the mouse is there, but the user writes in the column
      await _tap(tester, find.descendant(of: _posts, matching: find.byType(TextField)));
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(home.pixels, 2 * page);
      expect(thread.pixels, greaterThan(0));
    });

    testWidgets('work without a mouse, and not behind a dialog', (tester) async {
      await _start(tester, size: _narrow);
      final home = list(tester, find.byType(FeedPage));
      await press(tester, LogicalKeyboardKey.pageDown);
      final page = home.viewportDimension - 40;
      expect(home.pixels, min(page, home.maxScrollExtent));
      final before = home.pixels;
      showDialog<void>(context: tester.element(find.byType(FeedPage)), builder: (_) => const AlertDialog());
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(home.pixels, before);
    });

    testWidgets('the arrows scroll by a click of the wheel', (tester) async {
      final api = await _start(tester, size: const Size(1500, 500));
      api.manyComments = true;
      await _tap(tester, find.text('text of post 9'));
      final (home, thread) = (list(tester, find.byType(FeedPage)), list(tester, _posts));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(_posts));
      await mouse.moveBy(const Offset(1, 1));
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(thread.pixels, 53);
      // kept down
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(thread.pixels, 5 * 53);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(thread.pixels, 4 * 53);
      expect(home.pixels, 0);

      // in a field they move the cursor
      final field = find.descendant(of: _posts, matching: find.byType(TextField));
      await tester.enterText(field, 'one\ntwo');
      await tester.pumpAndSettle();
      final before = thread.pixels;
      final text = tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText)));
      expect(text.controller.selection.baseOffset, 7);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(text.controller.selection.baseOffset, 3);
      expect(thread.pixels, before);
    });

    testWidgets('the arrows choose in the menu of a column', (tester) async {
      final api = await _start(tester, size: const Size(1500, 500));
      api.manyComments = true;
      await _tap(tester, find.text('text of post 9'));
      final thread = list(tester, _posts);
      final menu = find.descendant(of: _posts, matching: find.byIcon(Icons.more_horiz)).first;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(menu));
      await mouse.moveBy(const Offset(1, 1));
      await _tap(tester, menu);
      final items = find.byWidgetPredicate((w) => w is PopupMenuItem);
      expect(items, findsWidgets);
      final focus = FocusManager.instance.primaryFocus;
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(thread.pixels, 0);
      expect(FocusManager.instance.primaryFocus, isNot(focus));
    });

    testWidgets('go the right way in a conversation', (tester) async {
      final api = await _start(tester, size: const Size(1500, 500));
      api.manyMessages = true;
      await _tap(tester, _button('Messages'));
      await _tap(tester, find.text('last of ada'));
      final chat = find.byType(ConversationPage);
      await _tap(tester, find.descendant(of: chat, matching: find.byType(TextField)));
      final messages = list(tester, chat);
      expect(messages.pixels, 0);
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(messages.pixels, greaterThan(100));
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(messages.pixels, 0);
    });
  });

  group('a text field loses the focus', () {
    bool focused(WidgetTester tester, Finder field) =>
        tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).focusNode.hasFocus;

    testWidgets('with a click elsewhere', (tester) async {
      await _start(tester);
      await _tap(tester, find.text('text of post 9'));
      final field = find.descendant(of: _posts, matching: find.byType(TextField));
      final column = tester.getRect(_posts);
      final places = {
        'the header': column.topLeft + const Offset(150, 25),
        'the thread': column.center,
        'the home': tester.getTopLeft(find.byType(FeedPage)) + const Offset(4, 300),
        'the rail': const Offset(30, 400),
      };
      for (final MapEntry(key: name, value: at) in places.entries) {
        await tester.tap(field, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(focused(tester, field), isTrue);
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle(const Duration(milliseconds: 400));
        expect(focused(tester, field), isFalse, reason: name);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('with Esc, that in a dialog closes it', (tester) async {
      await _start(tester);
      await _tap(tester, find.text('text of post 9'));
      final field = find.descendant(of: _posts, matching: find.byType(TextField));
      await tester.enterText(field, 'a draft');
      await tester.pumpAndSettle();
      expect(focused(tester, field), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(focused(tester, field), isFalse);
      expect(find.text('a draft'), findsOneWidget);

      showDialog<void>(
        context: tester.element(_posts),
        builder: (_) => const AlertDialog(content: TextField(autofocus: true)),
      );
      await tester.pumpAndSettle();
      expect(focused(tester, find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField))), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}
