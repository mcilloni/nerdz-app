import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/bbcode/bbcode.dart';
import 'package:nerdz/nav.dart' show PostFocus;
import 'package:nerdz/state/push.dart';
import 'package:nerdz/state/push_device.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:workmanager/workmanager.dart';

/// A real time event received from /stream/me/notifications.
class LiveEvent {
  new(this.data);
  final Map<String, dynamic> data;

  String get type => '${data['type'] ?? ''}';

  /// Sent escaped, like every name; [tagName] is the one in the tags of the notifications (nerdz-api, push.go).
  String get username => unescapeHtml(tagName);
  String get tagName => '${data['username'] ?? ''}';
  String get project => '${data['project'] ?? ''}';
  String get profile => '${data['profile'] ?? ''}';
  int get pid => int.tryParse('${data['pid'] ?? ''}') ?? 0;

  /// The user's comment that got a reaction or the votes, 0 when it was the post or a message.
  int get hcid => int.tryParse('${data['hcid'] ?? ''}') ?? 0;
  bool get aboutVotes => type == 'user_votes' || type == 'project_votes';
  bool get aboutReaction => type == 'user_reaction' || type == 'project_reaction' || type == 'pm_reaction';
  String get message => '${data['message'] ?? ''}';

  /// Something was read elsewhere (another device, the website): [what] is 'notification' or 'pm'.
  bool get isRead => type == 'read';
  String get what => '${data['what'] ?? ''}';

  /// A new private message, or private messages read elsewhere.
  bool get aboutPms => type == 'pm' || (isRead && what == 'pm');

  /// When what is notified happened: the comment's time for the comments.
  DateTime? get time {
    final ts = double.tryParse('${data['timestamp'] ?? ''}');
    return ts == null ? null : DateTime.fromMicrosecondsSinceEpoch((ts * 1e6).round(), isUtc: true).toLocal();
  }

  /// Title and body of the notification shown to the user: the body is the preview of the
  /// text, like in the notification list, when the event is about a message.
  (String, String) describe() {
    final text = notificationPreview(message);
    String or(String fallback) => text.isEmpty ? fallback : text;
    switch (type) {
      case 'pm':
        return (username, or('New message'));
      case 'user_comment':
        return ('$username commented', or('New comment'));
      case 'project_comment':
        return ('$username commented in $project', or('New comment'));
      case 'user_post':
        return ('$username wrote on your profile', or('New post'));
      case 'project_post':
        return ('New post in $project', or('$username wrote in $project'));
      case 'follower':
        return ('New follower', '$username is following you');
      case 'project_follower':
        return ('New follower', '$username is following $project');
      case 'project_member':
        return (project, 'You are now a member of $project');
      case 'project_owner':
        return (project, 'You are now the owner of $project');
      case 'user_mention' || 'project_mention':
        return ('$username mentioned you', or('$username mentioned you'));
      case 'user_reaction' || 'project_reaction' || 'pm_reaction':
        final what = type == 'pm_reaction' ? 'message' : (hcid == 0 ? 'post' : 'comment');
        return ('$username reacted to your $what', or('$username reacted to your $what'));
      case 'user_votes' || 'project_votes':
        final title = 'Your ${hcid == 0 ? 'post' : 'comment'} received ${data['votes']} votes';
        return (title, or(title));
    }
    return ('NERDZ', 'You have a new notification');
  }
}

/// Where a notification leads.
sealed class NotificationTarget {
  const new();

  static NotificationTarget? fromData(Map<String, dynamic> d) {
    final e = LiveEvent(d);
    switch (e.type) {
      case 'pm' || 'pm_reaction':
        return ConversationTarget(e.username);
      case 'user_post':
        return PostTarget(BoardType.user, e.profile, e.pid);
      case 'project_post':
        return PostTarget(BoardType.project, e.project, e.pid);
      case 'user_comment' || 'user_mention':
        return PostTarget(BoardType.user, e.profile, e.pid, PostFocus(at: e.time, fromName: e.username));
      case 'project_comment' || 'project_mention':
        return PostTarget(BoardType.project, e.project, e.pid, PostFocus(at: e.time, fromName: e.username));
      case 'user_reaction' || 'user_votes' || 'project_reaction' || 'project_votes':
        final project = e.type.startsWith('project');
        return PostTarget(
          project ? BoardType.project : BoardType.user,
          project ? e.project : e.profile,
          e.pid,
          PostFocus(hcid: e.hcid == 0 ? null : e.hcid, votes: e.aboutVotes),
        );
      case 'follower':
        return UserTarget(e.username);
      case 'project_follower' || 'project_member' || 'project_owner':
        return ProjectTarget(e.project);
      case 'notifications':
        return const NotificationsTarget();
    }
    return null;
  }
}

class ConversationTarget extends NotificationTarget {
  const new(this.username);
  final String username;
}

class PostTarget extends NotificationTarget {
  const new(this.type, this.board, this.pid, [this.focus]);
  final BoardType type;
  final String board;
  final int pid;

  /// What the notification is about, when it is not the post.
  final PostFocus? focus;
}

class UserTarget extends NotificationTarget {
  const new(this.username);
  final String username;
}

class ProjectTarget extends NotificationTarget {
  const new(this.name);
  final String name;
}

class NotificationsTarget extends NotificationTarget {
  const new();
}

const _channelId = 'nerdz';
const _backgroundTask = 'eu.nerdz.app.check';
const _lastSeenKey = 'notifications_last_seen';

final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();

bool get _mobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

Future<void> _initLocal(void Function(NotificationResponse)? onTap) async {
  const settings = InitializationSettings(
    android: AndroidInitializationSettings('@drawable/ic_stat_nerdz'),
    iOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
    linux: LinuxInitializationSettings(defaultActionName: 'Open'),
  );
  await _local.initialize(settings: settings, onDidReceiveNotificationResponse: onTap);
}

Future<void> _show(int id, String title, String body, Map<String, dynamic> payload) async {
  const details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      'NERDZ',
      channelDescription: 'Messages, comments, mentions and followers',
      importance: Importance.high,
      priority: Priority.high,
      icon: 'ic_stat_nerdz',
      color: Color(0xFF6AA1FF),
    ),
    iOS: DarwinNotificationDetails(),
    linux: LinuxNotificationDetails(),
  );
  try {
    await _local.show(id: id, title: title, body: body, notificationDetails: details, payload: jsonEncode(payload));
  } on Object catch (e) {
    // e.g. no notification server, or rate limited by it: the in-app badges still update
    debugPrint('notification not shown: $e');
  }
}

/// The id of a pushed notification: the notifications of the same kind on the same post (or
/// the messages of the same user) replace each other, as FCM does with its tag.
@visibleForTesting
int pushNotificationId(Map<String, dynamic> data) {
  final e = LiveEvent(data);
  final tag = switch (e.pid) {
    0 when e.type == 'pm' || e.type == 'pm_reaction' => '${e.type}:${e.tagName}',
    0 => e.type,
    _ => '${e.type}:${e.profile}${e.project}:${e.pid}${e.hcid == 0 ? '' : ':${e.hcid}'}',
  };
  // FNV-1a: the same id in every isolate and every run (String.hashCode is not)
  var hash = 0x811c9dc5;
  for (final unit in utf8.encode(tag)) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  // above the ids of the other notifications
  return 0x10000000 | (hash & 0x0fffffff);
}

/// Shows a pushed notification: its title and body come with it.
Future<void> _showPush(Map<String, dynamic> data) async {
  final (title, body) = LiveEvent(data).describe();
  await _show(pushNotificationId(data), '${data['title'] ?? title}', '${data['body'] ?? body}', data);
}

/// Runs in a background isolate (Android WorkManager, iOS background fetch): checks the
/// unread notifications and shows the new ones. Used when push notifications are not configured.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('notifications') ?? true)) return true;
      final api = NerdzApi();
      if (!await api.restore()) return true;
      await _initLocal(null);
      await NotificationCenter.showNewSince(api, prefs);
    } on Object catch (_) {
      // retried at the next run
    }
    return true;
  });
}

/// Counters, real time events and system notifications.
class NotificationCenter extends ChangeNotifier with WidgetsBindingObserver {
  new(this.api);

  final NerdzApi api;
  Counts counts = const Counts(0, 0);
  final _events = StreamController<LiveEvent>.broadcast();
  final _taps = StreamController<NotificationTarget>.broadcast();
  WebSocketChannel? _ws;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _reconnect;
  Timer? _poll;
  int _attempt = 0;
  bool _running = false;
  bool _connecting = false;
  bool _foreground = true;

  /// The app is on screen (resumed, or inactive under a system dialog or the notification
  /// shade): the stream keeps the user online only then.
  bool _visible = true;

  /// The open stream asked to keep the user online (nerdz.online).
  bool _wsOnline = false;
  Timer? _onlineSync;
  bool enabled = true;
  String? _pushToken;
  int _nextId = 1;

  /// Push notifications are configured and this build can receive them.
  bool get usesPush => pushAvailable && pushConfigured;

  /// The device is registered for push notifications.
  bool get pushActive => _pushToken != null;

  /// Why push notifications do not work, when the user can fix it (UnifiedPush: no
  /// distributor installed, for instance).
  String? pushProblem;

  /// The last page opened from a notification, and when: one tap opens one page.
  String? _lastTap;
  DateTime _lastTapTime = DateTime.fromMillisecondsSinceEpoch(0);

  /// Set by the UI: the users (lower case) of the conversations on screen, by the page that shows
  /// each. Their messages do not need a notification.
  final openConversations = <Object, String>{};

  /// Set by the UI: the posts on screen, by the page that shows each, as "board.pid" for users
  /// and "board:pid" for projects (lower case). Their comments are shown live, without a
  /// notification.
  final openPosts = <Object, String>{};

  static String postKey(bool project, String board, int pid) => '${board.toLowerCase()}${project ? ':' : '.'}$pid';

  Stream<LiveEvent> get events => _events.stream;

  /// Notifications tapped by the user, to open the right page.
  Stream<NotificationTarget> get taps => _taps.stream;

  bool get connected => _ws != null;

  static Future<void> initialize() async {
    if (_mobile) {
      await Workmanager().initialize(backgroundDispatcher);
    }
  }

  Future<void> start({required bool enabled}) async {
    if (_running) return;
    _running = true;
    this.enabled = enabled;
    WidgetsBinding.instance.addObserver(this);
    await _initLocal((r) => _onTap(r.payload));
    if (_mobile) {
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        Future.delayed(const Duration(milliseconds: 600), () => _onTap(launch!.notificationResponse?.payload));
      }
    }
    await refresh();
    unawaited(_connect());
    // a safety net if the websocket is down
    _poll = Timer.periodic(const Duration(minutes: 2), (_) => refresh());
    if (enabled) await _enableSystemNotifications();
  }

  Future<void> stop() async {
    _running = false;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _reconnect?.cancel();
    _onlineSync?.cancel();
    await _wsSub?.cancel();
    await _ws?.sink.close();
    _ws = null;
    if (_mobile) await Workmanager().cancelAll();
    await _stopPush();
    counts = const Counts(0, 0);
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    if (value) {
      await _enableSystemNotifications();
    } else {
      if (_mobile) await Workmanager().cancelAll();
      await _stopPush();
    }
    notifyListeners();
  }

  Future<void> _enableSystemNotifications() async {
    if (Platform.isAndroid) {
      await _local
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } else if (Platform.isIOS) {
      await _local.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getDouble(_lastSeenKey) == null) {
      await prefs.setDouble(_lastSeenKey, DateTime.now().millisecondsSinceEpoch / 1000);
    }
    if (!_mobile) return;
    // the periodic checks until the device is registered for push notifications
    if (!pushActive) await _startChecks();
    if (usesPush) await _startPush();
  }

  Future<void> _startChecks() => Workmanager().registerPeriodicTask(
    _backgroundTask,
    _backgroundTask,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );

  Future<void> _startPush() async {
    try {
      await startPush(
        PushHandlers(
          vapidKey: api.vapidKey,
          onDevice: _onPushDevice,
          onFailed: _onPushFailed,
          onMessage: _onPush,
          onOpen: _openData,
        ),
      );
    } on PushUnavailable catch (e) {
      _onPushFailed(e);
    } on Object catch (e) {
      debugPrint('push notifications unavailable: $e');
    }
  }

  Future<void> _onPushDevice(PushDevice device) async {
    if (!enabled || !_running) return;
    try {
      await api.registerDevice(device);
    } on Object catch (e) {
      // the periodic checks go on: the next start registers again
      debugPrint('push device not registered: $e');
      return;
    }
    _pushToken = device.token;
    pushProblem = null;
    // pushed, the notifications would be shown twice
    await Workmanager().cancelByUniqueName(_backgroundTask);
    notifyListeners();
  }

  void _onPushFailed(PushUnavailable reason) {
    pushProblem = reason.message;
    _pushToken = null;
    if (enabled && _running) unawaited(_startChecks());
    notifyListeners();
  }

  Future<void> _stopPush() async {
    final token = _pushToken;
    _pushToken = null;
    if (token != null) {
      try {
        await api.unregisterDevice(token);
      } on Object catch (_) {}
    }
    if (usesPush && _mobile) await stopPush();
  }

  /// A pushed notification (UnifiedPush), while the app runs: in foreground the websocket
  /// already shows it.
  void _onPush(Map<String, dynamic> data) {
    if (!enabled || (_foreground && connected)) return;
    _showPush(data);
    _remember(LiveEvent(data));
  }

  /// Handles the push notifications in the engine that the push service starts when the app
  /// is not running (UnifiedPush): returns false, doing nothing, when main runs for the app.
  static Future<bool> runInBackground(List<String> args) {
    final api = NerdzApi();
    return backgroundPush(
      args,
      PushHandlers(
        vapidKey: api.vapidKey,
        onDevice: (device) async {
          // the distributor changed the endpoint
          final prefs = await SharedPreferences.getInstance();
          if (!(prefs.getBool('notifications') ?? true) || !await api.restore()) return;
          await api.registerDevice(device);
        },
        // the app registers again at the next start
        onFailed: (_) {},
        onMessage: (data) async {
          final prefs = await SharedPreferences.getInstance();
          if (!(prefs.getBool('notifications') ?? true)) return;
          await _initLocal(null);
          await _showPush(data);
          final ts = double.tryParse('${data['timestamp'] ?? ''}');
          if (ts != null && ts > (prefs.getDouble(_lastSeenKey) ?? 0)) await prefs.setDouble(_lastSeenKey, ts);
        },
        onOpen: (_) {},
      ),
    );
  }

  void _onTap(String? payload) {
    if (payload == null) return;
    try {
      _openData(jsonDecode(payload) as Map<String, dynamic>);
    } on Object catch (_) {}
  }

  void _openData(Map<String, dynamic> data) {
    final target = NotificationTarget.fromData(data);
    if (target == null) return;
    // the same tap reported twice (by the system and by the plugin) opens one page
    final key = jsonEncode(data);
    final now = DateTime.now();
    if (key == _lastTap && now.difference(_lastTapTime) < const Duration(seconds: 3)) return;
    _lastTap = key;
    _lastTapTime = now;
    if (!_taps.isClosed) _taps.add(target);
  }

  Future<void> refresh() async {
    try {
      counts = await api.counts();
      notifyListeners();
    } on Object catch (_) {}
  }

  void setCounts(Counts c) {
    counts = c;
    notifyListeners();
  }

  /// Opens the live stream: only one connection at a time.
  Future<void> _connect() async {
    if (!_running || _connecting || _ws != null) return;
    _connecting = true;
    _reconnect?.cancel();
    try {
      final token = await api.accessToken();
      final online = _visible;
      final ws = WebSocketChannel.connect(
        api.streamUri(),
        protocols: [
          ...streamProtocols(online: online, mobile: _mobile),
          'access_token.$token',
        ],
      );
      await ws.ready;
      if (!_running) {
        await ws.sink.close();
        return;
      }
      _ws = ws;
      _wsOnline = online;
      _attempt = 0;
      notifyListeners();
      // shown or hidden while connecting
      if (online != _visible) _scheduleOnlineSync();
      _wsSub = ws.stream.listen(_onMessage, onDone: _scheduleReconnect, onError: (_) => _scheduleReconnect());
      // events lost while disconnected
      unawaited(refresh());
    } on Object catch (_) {
      _connecting = false;
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  /// The subprotocols of the stream: nerdz.read, the events of what is read elsewhere; with
  /// [online], nerdz.online: the API keeps the user online while connected, as the website does,
  /// on this device: nerdz.mobile (Android and iOS, tablets too) or nerdz.desktop.
  @visibleForTesting
  static List<String> streamProtocols({required bool online, required bool mobile}) => [
    'nerdz',
    'nerdz.read',
    if (online) ...['nerdz.online', if (mobile) 'nerdz.mobile' else 'nerdz.desktop'],
  ];

  /// Whether the app counts as on screen: for the online status, and the new posts of the home.
  static bool isVisible(AppLifecycleState state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  /// Reconnects the stream when it asks for the online status and the app is no longer on screen,
  /// or the other way round. Delayed, so that quick switches don't reconnect each time.
  void _scheduleOnlineSync() {
    _onlineSync?.cancel();
    _onlineSync = Timer(const Duration(seconds: 2), () async {
      final ws = _ws;
      if (!_running || ws == null || _wsOnline == _visible) return;
      // closed on purpose: no reconnection with back-off
      await _wsSub?.cancel();
      _wsSub = null;
      _ws = null;
      await ws.sink.close();
      _attempt = 0;
      await _connect();
    });
  }

  void _scheduleReconnect() {
    _ws = null;
    notifyListeners();
    if (!_running) return;
    _reconnect?.cancel();
    final seconds = min(60, pow(2, _attempt++).toInt());
    _reconnect = Timer(Duration(seconds: seconds), _connect);
  }

  void _onMessage(dynamic raw) {
    try {
      final json = jsonDecode('$raw') as Map<String, dynamic>;
      final data = json['data'] as Map<String, dynamic>;
      final event = LiveEvent(data);
      if (event.type == 'ping') return;
      _events.add(event);
      refresh();
      // read elsewhere: the counters and the lists follow, nothing to show
      if (event.isRead) return;
      _remember(event);
      if (!enabled) return;
      if (event.type == 'pm' && _foreground && openConversations.containsValue(event.username.toLowerCase())) return;
      // the comments are shown live; a reaction or a vote is not
      final live = !event.aboutReaction && !event.aboutVotes;
      if (_foreground && live && openPosts.isNotEmpty && event.pid != 0) {
        final project = event.project.isNotEmpty;
        if (openPosts.containsValue(postKey(project, project ? event.project : event.profile, event.pid))) return;
      }
      // with push notifications the system shows them when the app is in background
      if (!_foreground && usesPush && _pushToken != null) return;
      final (title, body) = event.describe();
      _show(_nextId++, title, body, data);
    } on Object catch (_) {}
  }

  /// Events seen live are not shown again by the background check.
  Future<void> _remember(LiveEvent e) async {
    final prefs = await SharedPreferences.getInstance();
    final ts = double.tryParse('${e.data['timestamp'] ?? ''}');
    if (ts != null && ts > (prefs.getDouble(_lastSeenKey) ?? 0)) await prefs.setDouble(_lastSeenKey, ts);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    final visible = isVisible(state);
    if (visible != _visible) {
      _visible = visible;
      _scheduleOnlineSync();
    }
    if (_foreground) {
      refresh();
      if (_ws == null) {
        _attempt = 0;
        _connect();
      }
      // not registered yet: the user may have installed or set up the distributor meanwhile, or
      // it lost the request (an app never opened gets no broadcasts: ntfy just installed)
      if (enabled && _running && usesPush && !pushActive && _mobile) _startPush();
    }
  }

  /// Shows the unread notifications and messages newer than the last one seen.
  static Future<void> showNewSince(NerdzApi api, SharedPreferences prefs) async {
    final lastSeen = prefs.getDouble(_lastSeenKey) ?? 0;
    var newest = lastSeen;
    final items = await api.notifications(unreadOnly: true, n: 20);
    var id = 1000;
    for (final n in items.reversed) {
      final ts = n.time.millisecondsSinceEpoch / 1000;
      if (ts <= lastSeen) continue;
      newest = max(newest, ts);
      final data = <String, dynamic>{
        'type': n.type,
        'username': n.fromName,
        if (n.boardType == BoardType.project) 'project': n.boardName else 'profile': n.boardName,
        if (n.pid != 0) 'pid': '${n.pid}',
        if (n.hcid != 0) 'hcid': '${n.hcid}',
        if (n.votes != 0) 'votes': '${n.votes}',
        // already plain text: escape it as a stored message, which describe() reads
        if (n.preview.isNotEmpty) 'message': htmlEscape.convert(n.preview),
      };
      final (title, body) = LiveEvent(data).describe();
      await _show(id++, title, n.count > 1 ? '$body (+${n.count - 1})' : body, data);
    }
    final conversations = await api.conversations();
    final me = await api.me();
    for (final c in conversations) {
      final ts = c.time.millisecondsSinceEpoch / 1000;
      if (!c.unread || ts <= lastSeen) continue;
      newest = max(newest, ts);
      final data = {'type': 'pm', 'username': c.other(me.info.id).username, 'message': c.lastMessage};
      final (title, body) = LiveEvent(data).describe();
      await _show(id++, title, body, data);
    }
    await prefs.setDouble(_lastSeenKey, newest);
  }

  bool _disposed = false;

  // stop() and the refreshes in flight finish after dispose: they must not notify then
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    _events.close();
    _taps.close();
    super.dispose();
  }
}
