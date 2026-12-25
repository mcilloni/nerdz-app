import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/auth.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/notification_center.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/ui/conversation_page.dart';
import 'package:nerdz/widgets/post_card.dart';
import 'package:nerdz/widgets/reactions.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> _info(int id, String username) => {'id': id, 'name': username, 'username': username};

Map<String, dynamic> _image(String name, {int? from}) => {
  'name': name,
  'url': 'https://i.nerdz.eu/$name.webp',
  'still': 'https://i.nerdz.eu/$name.thumb.webp',
  'from': from == null ? null : {'id': from, 'username': 'u$from'},
};

Post _post() => Post.fromJson({
  'hpid': 8,
  'pid': 4,
  'message': 'hello',
  'time': '2026-12-13T08:10:00Z',
  'from': _info(1, 'tester'),
  'to': _info(1, 'tester'),
  'type': 'user',
  'reactions': [
    {..._image('heart'), 'count': 2, 'reacted': true},
    {..._image('joy'), 'count': 1, 'reacted': false},
  ],
});

Comment _comment() => Comment.fromJson({
  'hcid': 9,
  'hpid': 8,
  'message': 'hi',
  'time': '2026-12-13T08:10:00Z',
  'from': _info(1, 'tester'),
  'to': _info(1, 'tester'),
});

class _MemoryStore extends TokenStore {
  @override
  Future<Tokens?> read() async => null;
  @override
  Future<void> write(Tokens? tokens) async {}
}

/// The client of a fake server, and the requests it received; it refuses the ones to [refused].
Future<(NerdzApi, List<String>)> _api({String refused = '-'}) async {
  final requests = <String>[];
  final client = MockClient((r) async {
    final path = r.url.path.replaceFirst(RegExp('^.*/v1'), '');
    final json = r.headers['content-type']?.startsWith('application/json') ?? false;
    requests.add('${r.method} $path${json ? ' ${r.body}' : ''}');
    if (path.contains(refused)) {
      return http.Response(jsonEncode({'success': false, 'message': 'no', 'humanMessage': 'refused'}), 403);
    }
    final data = switch ((r.method, path)) {
      ('GET', '/reactions') => [_image('heart'), _image('rocket'), _image('mine', from: 1), _image('theirs', from: 2)],
      ('GET', '/me/pms/2') => [
        {
          'pmid': 7,
          'from': _info(2, 'ada'),
          'to': _info(1, 'tester'),
          'message': 'hi there',
          'time': '2026-12-13T09:10:00Z',
          'rate': 1,
          'vote': 0,
          'reactions': [
            {..._image('heart'), 'count': 1, 'reacted': false},
          ],
        },
      ],
      ('GET', _) => [
        {'from': _info(3, 'mitchell'), 'reaction': 'heart'},
      ],
      _ => null,
    };
    return http.Response(jsonEncode({'success': true, 'data': data, 'message': 'ok'}), 200);
  });
  final api = NerdzApi(client: client, store: _MemoryStore());
  await api.setTokens(Tokens('token', 'refresh', DateTime.now().add(const Duration(hours: 1))));
  return (api, requests);
}

Future<void> _pump(WidgetTester tester, NerdzApi api, Post post) => _pumpPage(
  tester,
  api,
  Scaffold(
    body: ListView(children: [PostCard(post: post, full: true)]),
  ),
);

Future<void> _pumpPage(WidgetTester tester, NerdzApi api, Widget page) async {
  final app = AppState(api)..me = UserProfile.fromJson({'info': _info(1, 'tester'), 'personal': <String, Object>{}});
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<NerdzApi>.value(value: api),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<NotificationCenter>(create: (_) => NotificationCenter(api)),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: page),
    ),
  );
  await tester.pumpAndSettle();
}

List<(String, int, bool)> _of(List<ReactionCount> r) => [for (final x in r) (x.image.name, x.count, x.reacted)];

void main() {
  test('the reactions in the JSON of a post; none in an older one', () {
    final post = _post();
    expect(_of(post.reactions), [('heart', 2, true), ('joy', 1, false)]);
    expect(post.reactions.first.image.still, 'https://i.nerdz.eu/heart.thumb.webp');
    expect(_comment().reactions, isEmpty);
    expect(ReactionImage.fromJson(_image('mine', from: 1)).from, 1);
  });

  test('adding and removing a reaction', () {
    final r = _post().reactions;
    final [heart, joy] = [for (final x in r) x.image];
    expect(_of(withReaction(r, heart, add: false)), [('heart', 1, false), ('joy', 1, false)]);
    expect(_of(withReaction(r, joy, add: true)), [('heart', 2, true), ('joy', 2, true)]);
    expect(withReaction(r, heart, add: true), same(r));
    final one = withReaction(const [], joy, add: true);
    expect(_of(one), [('joy', 1, true)]);
    expect(withReaction(one, joy, add: false), isEmpty);
  });

  test('the name proposed for a file', () {
    expect(reactionNameOf('Party Cat (1).gif'), 'party_cat_1');
    expect(reactionNameOf('è.gif'), '');
    expect(reactionNameOf('${'a' * 40}.gif'), 'a' * 32);
  });

  test('the requests', () async {
    final (api, requests) = await _api();
    final post = _post();
    final comment = _comment();
    await api.react(NerdzApi.postPath(post), 'heart', true);
    await api.react(NerdzApi.commentPath(post, comment), 'heart', false);
    expect((await api.reactions(NerdzApi.commentPath(post, comment))).single.user.username, 'mitchell');
    await api.react(NerdzApi.pmPath(2, 7), 'heart', true);
    await api.votePm(2, 7, -1);
    await api.addReaction('cat', 'cat.gif', 3, () => Stream.value([1, 2, 3]));
    await api.deleteReaction('cat');
    expect(requests, [
      'POST /users/1/posts/4/reactions {"reaction":"heart"}',
      'DELETE /users/1/posts/4/comments/9/reactions/heart',
      'GET /users/1/posts/4/comments/9/reactions',
      'POST /me/pms/2/7/reactions {"reaction":"heart"}',
      'POST /me/pms/2/7/votes {"vote":-1}',
      'PUT /media/reactions/cat',
      'DELETE /media/reactions/cat',
    ]);
  });

  testWidgets('the mouse over a reaction shows who added it, with one request', (tester) async {
    final (api, requests) = await _api();
    await _pump(tester, api, _post());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    Future<void> over(String name) async {
      await mouse.moveTo(tester.getCenter(find.byKey(ValueKey('reaction-$name'))));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    Iterable<String> asked() => requests.where((r) => r == 'GET /users/1/posts/4/reactions');
    expect(asked(), isEmpty);
    await over('heart');
    expect(find.text(':heart:\nYou, mitchell'), findsOneWidget);
    // the user removes theirs, still over it
    await tester.tap(find.byKey(const ValueKey('reaction-heart')));
    await tester.pumpAndSettle();
    await over('joy');
    await over('heart');
    expect(find.text(':heart:\nmitchell'), findsOneWidget);
    expect(asked(), hasLength(1));
  });

  testWidgets('the tooltips of the bar wait a little', (tester) async {
    final (api, _) = await _api();
    await _pump(tester, api, _post());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.byIcon(Icons.arrow_upward)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Upvote'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Upvote'), findsOneWidget);
  });

  testWidgets('without the names the mouse shows the name of the reaction', (tester) async {
    final (api, _) = await _api(refused: '/reactions');
    await _pump(tester, api, _post());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byKey(const ValueKey('reaction-joy'))));
    addTearDown(mouse.removePointer);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(':joy:'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap adds or removes; a refusal puts it back', (tester) async {
    final (api, requests) = await _api(refused: '/joy');
    final post = _post();
    await _pump(tester, api, post);
    await tester.tap(find.byKey(const ValueKey('reaction-joy')));
    await tester.pumpAndSettle();
    expect(_of(post.reactions), [('heart', 2, true), ('joy', 2, true)]);
    // the server refuses to remove it
    await tester.tap(find.byKey(const ValueKey('reaction-joy')));
    await tester.pumpAndSettle();
    expect(_of(post.reactions), [('heart', 2, true), ('joy', 2, true)]);
    expect(requests.last, 'DELETE /users/1/posts/4/reactions/joy');
    expect(find.text('refused'), findsOneWidget);
  });

  testWidgets('the picker: search, choose, delete only your own', (tester) async {
    final (api, requests) = await _api();
    final post = _post();
    await _pump(tester, api, post);
    await tester.tap(find.byTooltip('Add a reaction'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('delete-mine')), findsOneWidget);
    expect(find.byKey(const ValueKey('delete-theirs')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('delete-mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(requests.last, 'DELETE /media/reactions/mine');
    expect(find.byKey(const ValueKey('choose-mine')), findsNothing);

    await tester.enterText(find.byType(TextField), 'rock');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('choose-heart')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('choose-rocket')));
    await tester.pumpAndSettle();
    expect(requests.last, 'POST /users/1/posts/4/reactions {"reaction":"rocket"}');
    expect(_of(post.reactions).last, ('rocket', 1, true));
    expect(find.byKey(const ValueKey('reaction-rocket')), findsOneWidget);
  });

  testWidgets('votes and reactions of a private message', (tester) async {
    final (api, requests) = await _api();
    await _pumpPage(tester, api, ConversationPage(other: Info.fromJson(_info(2, 'ada'))));
    expect(find.text('hi there'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reaction-heart')));
    await tester.pumpAndSettle();
    expect(requests.last, 'POST /me/pms/2/7/reactions {"reaction":"heart"}');
    expect(find.descendant(of: find.byKey(const ValueKey('reaction-heart')), matching: find.text('2')), findsOneWidget);
    await tester.tap(find.byTooltip('Upvote'));
    await tester.pumpAndSettle();
    expect(requests.last, 'POST /me/pms/2/7/votes {"vote":1}');
    expect(find.text('2'), findsNWidgets(2)); // the votes, the reactions
    // again: it is taken back
    await tester.tap(find.byTooltip('Upvote'));
    await tester.pumpAndSettle();
    expect(requests.last, 'POST /me/pms/2/7/votes {"vote":0}');
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('a refused vote of a private message goes back', (tester) async {
    final (api, requests) = await _api(refused: '/votes');
    await _pumpPage(tester, api, ConversationPage(other: Info.fromJson(_info(2, 'ada'))));
    await tester.tap(find.byTooltip('Downvote'));
    await tester.pumpAndSettle();
    expect(requests.last, 'POST /me/pms/2/7/votes {"vote":-1}');
    expect(find.text('1'), findsNWidgets(2)); // the votes, the reactions: as before
    expect(find.text('refused'), findsOneWidget);
  });

  testWidgets('who reacted', (tester) async {
    final (api, _) = await _api();
    await _pump(tester, api, _post());
    await tester.longPress(find.byKey(const ValueKey('reaction-heart')));
    await tester.pumpAndSettle();
    expect(find.text('mitchell'), findsOneWidget);
  });

  testWidgets('the name of a new reaction must be valid', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: const ReactionNameDialog(initial: 'party_cat'),
      ),
    );
    FilledButton upload() => tester.widget(find.widgetWithText(FilledButton, 'Upload'));
    expect(upload().enabled, isTrue);
    await tester.enterText(find.byType(TextField), 'no spaces');
    await tester.pump();
    expect(upload().enabled, isFalse);
  });
}
