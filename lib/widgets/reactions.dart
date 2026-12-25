import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerdz/api/client.dart';
import 'package:nerdz/api/models.dart';
import 'package:nerdz/nav.dart';
import 'package:nerdz/state/app_state.dart';
import 'package:nerdz/state/reaction_set.dart';
import 'package:nerdz/theme.dart';
import 'package:nerdz/util.dart';
import 'package:nerdz/widgets/avatar.dart';
import 'package:nerdz/widgets/steady_image.dart';
import 'package:provider/provider.dart';

/// The largest image the media host takes for a reaction.
const int maxReactionBytes = 8 * 1024 * 1024;

/// What the media host accepts as the name of a reaction.
final _validName = RegExp(r'^[a-z0-9_]{2,32}$');

/// The name to propose for the reaction in the file [name].
String reactionNameOf(String name) {
  final dot = name.lastIndexOf('.');
  final clean = (dot > 0 ? name.substring(0, dot) : name)
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9_]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return clean.length > 32 ? clean.substring(0, 32) : clean;
}

/// The message whose reactions are shown and changed, and its path in the API.
class ReactionTarget {
  const new(this.message, this.path);
  new post(Post p) : this(p, NerdzApi.postPath(p));
  new comment(Post p, Comment c) : this(c, NerdzApi.commentPath(p, c));

  /// A message of the conversation with the user [other].
  new pm(int other, Pm pm) : this(pm, NerdzApi.pmPath(other, pm.pmid));

  final Reactable message;
  final String path;
}

/// [reactions] once the user added, or removed, theirs with [image].
List<ReactionCount> withReaction(List<ReactionCount> reactions, ReactionImage image, {required bool add}) {
  final i = reactions.indexWhere((r) => r.image.name == image.name);
  if (i < 0) return add ? [...reactions, ReactionCount(image, 1, reacted: true)] : reactions;
  final old = reactions[i];
  if (old.reacted == add) return reactions;
  final count = old.count + (add ? 1 : -1);
  return [...reactions.take(i), if (count > 0) ReactionCount(old.image, count, reacted: add), ...reactions.skip(i + 1)];
}

/// Adds or removes the user's reaction with [image]: at once in [target], then on the server.
/// [changed] is called when [target] changes, also back, after an error.
Future<void> react(
  BuildContext context,
  ReactionTarget target,
  ReactionImage image, {
  required bool add,
  required VoidCallback changed,
}) async {
  final api = context.read<NerdzApi>();
  if (target.message.reactions.any((r) => r.image.name == image.name && r.reacted) == add) return;
  target.message.reactions = withReaction(target.message.reactions, image, add: add);
  changed();
  try {
    await api.react(target.path, image.name, add);
  } on Object catch (e) {
    target.message.reactions = withReaction(target.message.reactions, image, add: !add);
    changed();
    if (context.mounted) showError(context, e);
  }
}

/// The image of a reaction, [size] high; its name when it can't be loaded.
class ReactionPicture extends StatelessWidget {
  const new(this.image, {super.key, required this.size, this.animated = true});

  final ReactionImage image;
  final double size;
  final bool animated;

  @override
  Widget build(BuildContext context) => Image(
    image: SteadyNetworkImage(animated && !MediaQuery.disableAnimationsOf(context) ? image.url : image.still),
    height: size,
    fit: BoxFit.contain,
    frameBuilder: (_, child, frame, _) => frame == null ? SizedBox.square(dimension: size) : child,
    errorBuilder: (_, _, _) => Text(':${image.name}:', maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}

/// How long the mouse rests on the bar of a message before a tooltip shows.
const _tooltipDelay = Duration(milliseconds: 500);

/// The bar of a message, to vote and react: its tooltips wait a little, not to flash as the mouse
/// goes through it.
class MessageActions extends StatelessWidget {
  const new({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TooltipTheme(
    data: TooltipTheme.of(context).copyWith(waitDuration: _tooltipDelay),
    child: child,
  );
}

/// The reactions to a message, each with how many users added it: a tap adds or removes
/// the user's, a long press shows who reacted, and so does the mouse over it. Nothing when there
/// are none.
class ReactionBar extends StatefulWidget {
  const new({super.key, required this.target, required this.onChanged});

  final ReactionTarget target;
  final VoidCallback onChanged;

  @override
  State<ReactionBar> createState() => _ReactionBarState();
}

class _ReactionBarState extends State<ReactionBar> {
  /// The names in a tooltip; the long press shows them all.
  static const _maxNames = 10;

  ReactionTarget get target => widget.target;
  VoidCallback get onChanged => widget.onChanged;

  /// Who reacted, the user aside, and the reactions they were asked for: the messages only come
  /// with the counts.
  List<Reaction> _others = const [];
  String? _asked;
  Timer? _hover;

  @override
  void dispose() {
    _hover?.cancel();
    super.dispose();
  }

  /// The reactions of the others: it stays the same when the user adds or removes theirs.
  String get _current => [
    target.path,
    for (final r in target.message.reactions)
      if (r.count > (r.reacted ? 1 : 0)) '${r.image.name} ${r.count - (r.reacted ? 1 : 0)}',
  ].join(',');

  /// The mouse rests on a reaction: one request for all of them, before the tooltip shows.
  void _onEnter() {
    _hover?.cancel();
    if (_asked != _current) _hover = Timer(const Duration(milliseconds: 150), _askWho);
  }

  Future<void> _askWho() async {
    final asked = _asked = _current;
    final me = context.read<AppState>().myId;
    try {
      final all = await context.read<NerdzApi>().reactions(target.path);
      if (mounted && _asked == asked) setState(() => _others = all.where((r) => r.user.id != me).toList());
    } on Object catch (_) {
      // the name of the reaction is enough; the next time it asks again
      if (_asked == asked) _asked = null;
    }
  }

  String _who(ReactionCount r) {
    final names = [
      if (r.reacted) 'You',
      if (_asked == _current)
        for (final o in _others)
          if (o.name == r.image.name) o.user.username,
    ];
    final shown = names.take(_maxNames).join(', ');
    final more = r.count - min(names.length, _maxNames);
    return [':${r.image.name}:', if (names.isNotEmpty) '$shown${more > 0 ? ' and $more more' : ''}'].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    if (target.message.reactions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(spacing: 5, runSpacing: 5, children: [for (final r in target.message.reactions) _chip(context, r)]),
    );
  }

  Widget _chip(BuildContext context, ReactionCount r) {
    final scheme = Theme.of(context).colorScheme;
    final nc = context.nc;
    final shape = StadiumBorder(side: BorderSide(color: r.reacted ? scheme.primary : nc.border));
    return Semantics(
      button: true,
      selected: r.reacted,
      label: '${r.image.name}, ${r.count}',
      excludeSemantics: true,
      child: Tooltip(
        message: _who(r),
        textAlign: TextAlign.center,
        constraints: const BoxConstraints(maxWidth: 280),
        waitDuration: _tooltipDelay,
        // the long press is of the list of who reacted
        triggerMode: TooltipTriggerMode.manual,
        child: Material(
          color: r.reacted ? scheme.primary.withValues(alpha: 0.14) : scheme.surfaceContainerHighest,
          shape: shape,
          child: InkWell(
            key: ValueKey('reaction-${r.image.name}'),
            customBorder: shape,
            onTap: () => unawaited(react(context, target, r.image, add: !r.reacted, changed: onChanged)),
            onLongPress: () => unawaited(showReactions(context, target)),
            onHover: (over) => over ? _onEnter() : _hover?.cancel(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 40),
                    child: ReactionPicture(r.image, size: 16),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${r.count}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: r.reacted ? scheme.primary : nc.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The button that opens the picker, to react to [target].
class ReactionButton extends StatelessWidget {
  const new({super.key, required this.target, required this.onChanged, this.size = 20});

  final ReactionTarget target;
  final VoidCallback onChanged;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Add a reaction',
    visualDensity: VisualDensity.compact,
    iconSize: size,
    icon: Icon(Icons.add_reaction_outlined, color: context.nc.muted),
    onPressed: () async {
      final image = await showModalBottomSheet<ReactionImage>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => const ReactionPicker(),
      );
      if (image == null || !context.mounted) return;
      await react(context, target, image, add: true, changed: onChanged);
    },
  );
}

/// The reactions to choose from: it pops with the chosen one. The users upload theirs here, and
/// delete them.
class ReactionPicker extends StatefulWidget {
  const new({super.key});

  @override
  State<ReactionPicker> createState() => _ReactionPickerState();
}

class _ReactionPickerState extends State<ReactionPicker> {
  final _search = TextEditingController();
  List<ReactionImage>? _images;
  Object? _error;
  bool _uploading = false;

  /// What went wrong with an upload or a deletion: a snack bar would be under the sheet.
  String _problem = '';

  NerdzApi get api => context.read<NerdzApi>();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final images = await api.reactionImages();
      if (mounted) _show(images);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _show(List<ReactionImage> images) {
    setState(() => _images = images);
    context.read<ReactionSet?>()?.update(images);
  }

  Future<void> _upload() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    final file = picked.firstOrNull;
    if (file == null || !mounted) return;
    final length = await file.length() ?? 0;
    if (!mounted) return;
    if (length > maxReactionBytes) {
      setState(() => _problem = 'Too large (max ${maxReactionBytes ~/ (1024 * 1024)} MB)');
      return;
    }
    final name = await showDialog<String>(
      context: context,
      builder: (_) => ReactionNameDialog(initial: reactionNameOf(file.name)),
    );
    if (name == null || !mounted) return;
    setState(() {
      _uploading = true;
      _problem = '';
    });
    try {
      await api.addReaction(name, file.name, length, file.readAsByteStream);
      final images = await api.reactionImages();
      if (mounted) {
        _search.text = name;
        _show(images);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _problem = '$e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _delete(ReactionImage image) async {
    final sure = await confirm(
      context,
      'Delete :${image.name}:?',
      body: 'It will also leave the messages where it was used.',
    );
    if (!sure || !mounted) return;
    try {
      await api.deleteReaction(image.name);
      if (mounted) _show(_images!.where((i) => i.name != image.name).toList());
    } on Object catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        child: SizedBox(height: media.size.height * 0.5, child: _content(context)),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final images = _images;
    if (images == null) {
      if (_error == null) return const Center(child: CircularProgressIndicator());
      return EmptyState(
        icon: Icons.error_outline,
        message: '$_error',
        onRetry: () {
          setState(() => _error = null);
          unawaited(_load());
        },
      );
    }
    final query = _search.text.trim().toLowerCase();
    final found = images.where((i) => i.name.contains(query)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _search,
            decoration: const InputDecoration(
              hintText: 'Search a reaction',
              prefixIcon: Icon(Icons.search),
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Expanded(
          child: found.isEmpty
              ? const EmptyState(icon: Icons.search_off, message: 'No reaction with this name')
              : GridView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 48),
                  itemCount: found.length,
                  itemBuilder: (context, i) => _item(context, found[i]),
                ),
        ),
        if (_problem.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(_problem, style: TextStyle(color: context.nc.bad)),
          ),
        TextButton.icon(
          onPressed: _uploading ? null : () => unawaited(_upload()),
          icon: _uploading
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add_photo_alternate_outlined),
          label: const Text('Upload your own image'),
        ),
      ],
    );
  }

  Widget _item(BuildContext context, ReactionImage image) {
    final mine = image.from != null && image.from == context.read<AppState>().myId;
    return Stack(
      fit: StackFit.expand,
      children: [
        Tooltip(
          message: ':${image.name}:',
          child: InkWell(
            key: ValueKey('choose-${image.name}'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.of(context).pop(image),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Center(child: ReactionPicture(image, size: 26, animated: false)),
            ),
          ),
        ),
        if (mine)
          Align(
            alignment: Alignment.topRight,
            child: InkWell(
              key: ValueKey('delete-${image.name}'),
              customBorder: const CircleBorder(),
              onTap: () => unawaited(_delete(image)),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(Icons.cancel, size: 14, color: context.nc.bad, semanticLabel: 'Delete ${image.name}'),
              ),
            ),
          ),
      ],
    );
  }
}

/// Asks the name of a new reaction: it pops with a valid one, or null.
class ReactionNameDialog extends StatefulWidget {
  const new({super.key, required this.initial});
  final String initial;

  @override
  State<ReactionNameDialog> createState() => _ReactionNameDialogState();
}

class _ReactionNameDialogState extends State<ReactionNameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  String get _value => _name.text.trim().toLowerCase();
  bool get _valid => _validName.hasMatch(_value);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_valid) Navigator.of(context).pop(_value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Name of the reaction'),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: 32,
      decoration: const InputDecoration(helperText: 'Lowercase letters, digits and _'),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(onPressed: _valid ? _submit : null, child: const Text('Upload')),
    ],
  );
}

/// Shows who reacted to [target], and with what.
Future<void> showReactions(BuildContext context, ReactionTarget target) {
  final images = {for (final r in target.message.reactions) r.image.name: r.image};
  final reactions = context.read<NerdzApi>().reactions(target.path);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.6),
      child: FutureBuilder<List<Reaction>>(
        future: reactions,
        builder: (_, snap) {
          if (snap.hasError) return EmptyState(icon: Icons.error_outline, message: '${snap.error}');
          final list = snap.data;
          if (list == null) {
            return const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (list.isEmpty) return const EmptyState(icon: Icons.add_reaction_outlined, message: 'No reactions yet');
          return ListView(
            shrinkWrap: true,
            children: [
              for (final r in list)
                ListTile(
                  leading: Avatar(info: r.user, size: 36),
                  title: Text(r.user.username),
                  trailing: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 80),
                    child: switch (images[r.name]) {
                      final image? => ReactionPicture(image, size: 22),
                      null => Text(':${r.name}:'),
                    },
                  ),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    openUser(context, r.user.id);
                  },
                ),
            ],
          );
        },
      ),
    ),
  );
}
