import 'package:flutter/cupertino.dart' as Apple;
import 'package:pixez/bridge/native_feedback.dart';
import 'dart:math' as math;
import 'package:pixez/component/apple_controls.dart';
import 'package:pixez/component/glass_sheet.dart';
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/comment_emoji_text.dart';
import 'package:pixez/component/painter_avatar.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/comment_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/comment/comment_store.dart';
import 'package:pixez/component/ipad_surface.dart';
import 'package:pixez/page/report/report_items_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class ArtworkCommentButton extends StatelessWidget {
  const ArtworkCommentButton({
    super.key,
    required this.id,
    this.count = '',
    this.onPressed,
  });

  final int id;
  final String count;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextButton.icon(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        backgroundColor: colors.surfaceContainerHigh,
        foregroundColor: colors.onSurface,
      ),
      onPressed: onPressed ?? () => showArtworkComments(context, id),
      icon: const Icon(Icons.chat_bubble_outline, size: 17),
      label: Text('${I18n.of(context).view_comment}$count'),
    );
  }
}

Future<void> showArtworkComments(BuildContext context, int id) {
  if (usesAppleControls(context)) {
    return openCommentPage(context, CommentPage(id: id, inPanel: true));
  }
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final size = MediaQuery.sizeOf(dialogContext);
      return Dialog(
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: size.width * .48,
          height: size.height * .8,
          child: CommentPage(id: id, inPanel: true),
        ),
      );
    },
  );
}

Future<void> openCommentPage(BuildContext context, CommentPage page) async {
  if (!usesAppleControls(context)) {
    await Leader.push(context, page);
    return;
  }
  final dismissedByDrag = ValueNotifier<bool>(false);
  await showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (ctx, _, __) => _CommentPanel(
      dismissedByDrag: dismissedByDrag,
      child: page,
    ),
    transitionBuilder: (ctx, animation, _, child) {
      if (dismissedByDrag.value && animation.status == AnimationStatus.reverse) {
        return child;
      }
      final slide = Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
      return SlideTransition(position: slide, child: child);
    },
  );
  dismissedByDrag.dispose();
}

class _CommentPanel extends StatefulWidget {
  const _CommentPanel({required this.child, required this.dismissedByDrag});
  final Widget child;
  final ValueNotifier<bool> dismissedByDrag;
  @override
  State<_CommentPanel> createState() => _CommentPanelState();
}

class _CommentPanelState extends State<_CommentPanel>
    with SingleTickerProviderStateMixin {
  double travel = 0;
  bool _dismissing = false;
  bool _atListTop = true;
  bool _pointerActive = false;
  bool _draggingSheet = false;
  double _lastPointerY = 0;
  double _lastVelocityY = 0;
  Duration? _lastEventTime;
  late final AnimationController _settle;
  Animation<double>? _settleAnimation;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..addListener(() {
        final animation = _settleAnimation;
        if (animation == null) return;
        setState(() => travel = animation.value);
      });
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _dismissSmoothly({double releaseVelocity = 0}) {
    if (_dismissing) return;
    _dismissing = true;
    widget.dismissedByDrag.value = true;
    final exitDistance = MediaQuery.sizeOf(context).height;
    final remaining = math.max(1.0, exitDistance - travel);
    final speed = math.max(releaseVelocity, 1600.0);
    final ms = ((remaining / speed) * 1000).round().clamp(110, 220);
    _settle.stop();
    _settle.duration = Duration(milliseconds: ms);
    _settleAnimation = Tween<double>(begin: travel, end: exitDistance).animate(
      CurvedAnimation(parent: _settle, curve: Curves.easeOut),
    );
    _settle.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      Navigator.of(context).pop();
    });
  }

  void _bounceBack() {
    _settle.stop();
    _settle.duration = const Duration(milliseconds: 280);
    _settleAnimation = Tween<double>(begin: travel, end: 0).animate(
      CurvedAnimation(parent: _settle, curve: Curves.easeOutCubic),
    );
    _settle.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => travel = 0);
    });
  }

  void _onPointerDown(PointerDownEvent e) {
    if (_dismissing) return;
    _settle.stop();
    _pointerActive = true;
    _draggingSheet = false;
    _lastPointerY = e.position.dy;
    _lastVelocityY = 0;
    _lastEventTime = e.timeStamp;
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (!_pointerActive || _dismissing) return;
    final dy = e.position.dy - _lastPointerY;
    final dtMs = _lastEventTime == null
        ? 16.0
        : math.max(1.0, (e.timeStamp - _lastEventTime!).inMicroseconds / 1000.0);
    _lastVelocityY = (dy / dtMs) * 1000.0;
    _lastPointerY = e.position.dy;
    _lastEventTime = e.timeStamp;

    if (!_draggingSheet && _atListTop && dy > 0) {
      _draggingSheet = true;
    }
    if (_draggingSheet) {
      final next = math.max(0.0, travel + dy);
      if (next != travel) setState(() => travel = next);
      if (next == 0 && dy < 0) {
        _draggingSheet = false;
      }
    }
  }

  void _onPointerEnd() {
    if (!_pointerActive || _dismissing) return;
    _pointerActive = false;
    final wasDragging = _draggingSheet || travel > 0;
    _draggingSheet = false;
    if (!wasDragging) return;
    final threshold = isIPhone ? 72.0 : 56.0;
    final velocityThreshold = isIPhone ? 520.0 : 360.0;
    if (travel > threshold || _lastVelocityY > velocityThreshold) {
      _dismissSmoothly(releaseVelocity: _lastVelocityY);
    } else if (travel > 0) {
      _bounceBack();
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    _atListTop = notification.metrics.pixels <= notification.metrics.minScrollExtent + 1.5;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: SafeArea(
          bottom: !isIPhone,
          child: LayoutBuilder(
            builder: (ctx, box) {
              return Align(
                alignment: isIPhone ? Alignment.bottomCenter : Alignment.center,
                child: Transform.translate(
                  offset: Offset(0, travel),
                  child: Listener(
                    onPointerDown: _onPointerDown,
                    onPointerMove: _onPointerMove,
                    onPointerUp: (_) => _onPointerEnd(),
                    onPointerCancel: (_) => _onPointerEnd(),
                    child: SizedBox(
                      width: math.min(box.maxWidth - (isIPhone ? 12 : 32), 660),
                      height: box.maxHeight * (isIPhone ? .90 : .82),
                      child: GlassPanel(
                        child: Column(
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragStart: (_) {
                                _settle.stop();
                                _draggingSheet = true;
                              },
                              onVerticalDragUpdate: (d) => setState(
                                () => travel = math.max(0, travel + d.delta.dy),
                              ),
                              onVerticalDragCancel: _bounceBack,
                              onVerticalDragEnd: (d) {
                                final v = d.primaryVelocity ?? 0;
                                if (travel > 32 || v > 360) {
                                  _dismissSmoothly(releaseVelocity: v);
                                } else {
                                  _bounceBack();
                                }
                              },
                              child: SizedBox(
                                width: double.infinity,
                                height: 32,
                                child: Center(
                                  child: Container(
                                    width: 38,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(3),
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant
                                        .withValues(alpha: .55),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: NotificationListener<ScrollNotification>(
                              onNotification: _onScrollNotification,
                              child: widget.child,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

enum CommentArtWorkType { ILLUST, NOVEL }

class CommentPage extends StatefulWidget {
  final bool inPanel;
  final VoidCallback? onClose;
  final int id;
  final bool isReplay;
  final int? pId;
  final String? name;
  final CommentArtWorkType type;

  const CommentPage({
    Key? key,
    required this.id,
    this.inPanel = false,
    this.onClose,
    this.isReplay = false,
    this.pId,
    this.name,
    this.type = CommentArtWorkType.ILLUST,
  }) : super(key: key);

  @override
  _CommentPageState createState() => _CommentPageState();
}

class _CommentPageState extends State<CommentPage> {
  late TextEditingController _editController;
  int? parentCommentId;
  String? parentCommentName;
  late EasyRefreshController easyRefreshController;
  late CommentStore _store;
  bool _sending = false;
  final _editFocus = FocusNode();

  List<String> banList = [
    "bb8.news",
    "77k.live",
    "7mm.live",
    "p26w.com",
    "33h.live",
  ];

  @override
  void initState() {
    parentCommentId = widget.isReplay ? widget.pId : null;
    parentCommentName = widget.isReplay ? widget.name : null;
    _editController = TextEditingController();
    easyRefreshController = EasyRefreshController(
      controlFinishLoad: true,
      controlFinishRefresh: true,
    );
    _store = CommentStore(
      easyRefreshController,
      widget.id,
      widget.pId,
      widget.isReplay,
      widget.type,
    )..fetch();
    super.initState();
  }

  @override
  void dispose() {
    _editController.dispose();
    easyRefreshController.dispose();
    _editFocus.dispose();
    super.dispose();
  }

  bool _emojiPanelShow = false;

  Widget _buildEmojiPanel(BuildContext context) {
    return Container(
      height: 200,
      child: GridView.count(
        crossAxisCount: 5,
        children: [
          for (var i in emojisMap.keys)
            Padding(
              padding: const EdgeInsets.all(4.0),
              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {
                  String key = i;
                  String text = _editController.text;
                  TextSelection textSelection = _editController.selection;
                  if (!textSelection.isValid) {
                    _editController.text = "${_editController.text}${key}";
                    return;
                  }
                  String newText = text.replaceRange(
                    textSelection.start,
                    textSelection.end,
                    key,
                  );
                  final emojiLength = key.length;
                  _editController.text = newText;
                  _editController.selection = textSelection.copyWith(
                    baseOffset: textSelection.start + emojiLength,
                    extentOffset: textSelection.start + emojiLength,
                  );
                },
                child: Image.asset(
                  'assets/emojis/${emojisMap[i]}',
                  width: 32,
                  height: 32,
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool commentHateByUser(Comment comment) {
    for (var i in muteStore.banComments) {
      if (i.commentId == comment.id.toString()) {
        return true;
      }
    }
    for (var i in muteStore.banUserIds) {
      if (i.userId == comment.user?.id?.toString()) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return _buildBody(context);
  }

  Container _buildBody(BuildContext context) {
    return Container(
      child: Scaffold(
        backgroundColor: widget.inPanel ? Colors.transparent : null,
        appBar: AppBar(
          forceMaterialTransparency: widget.inPanel,
          backgroundColor: widget.inPanel ? Colors.transparent : null,
          leading: widget.inPanel
              ? CloseButton(onPressed: widget.onClose)
              : null,
          title: Text('${I18n.of(context).view_comment}'),
        ),
        body: SafeArea(
          child: Column(
            children: <Widget>[
              Expanded(
                // Pull-to-refresh is intentionally disabled: dragging down
                // from the top of the list dismisses the panel instead.
                child: EasyRefresh(
                  controller: easyRefreshController,
                  onLoad: () => _store.next(),
                  child: Observer(
                    builder: (context) {
                      if (_store.errorMessage != null) {
                        return Container(
                          child: Center(
                            child: TextButton(
                              onPressed: _store.fetch,
                              child: Text(
                                I18n.of(context).loading_failed_retry_message,
                              ),
                            ),
                          ),
                        );
                      }
                      if (_store.isEmpty) {
                        return Container(
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(
                                I18n.of(context).no_comments,
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineMedium,
                              ),
                            ),
                          ),
                        );
                      }
                      var comments = _store.comments
                          .where((element) => !commentHateByUser(element))
                          .toList();
                      return comments.isNotEmpty
                          ? ListView.separated(
                              itemCount: comments.length,
                              padding: EdgeInsets.only(top: 10),
                              itemBuilder: (context, index) =>
                                  _commentRow(comments[index], const {}),
                              separatorBuilder:
                                  (BuildContext context, int index) {
                                    if (banList
                                        .where(
                                          (element) => comments[index].comment!
                                              .contains(element),
                                        )
                                        .isNotEmpty)
                                      return Visibility(
                                        visible: false,
                                        child: Container(),
                                      );
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8.0,
                                      ),
                                      child: Divider(thickness: 0.5),
                                    );
                                  },
                            )
                          : Container(
                              child: Center(
                                child: CircularProgressIndicator(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.secondary,
                                ),
                              ),
                            );
                    },
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                      child: GlassPanel(
                        child: Row(
                          children: <Widget>[
                            if (parentCommentId != null && !widget.isReplay)
                              IconButton(
                                tooltip: I18n.of(context).cancel,
                                icon: const Icon(Apple.CupertinoIcons.xmark, size: 18),
                                onPressed: () => setState(() {
                                  parentCommentId = null;
                                  parentCommentName = null;
                                }),
                              ),
                            IconButton(
                              icon: const Icon(Icons.emoji_emotions_outlined),
                              onPressed: () {
                                setState(
                                  () => _emojiPanelShow = !_emojiPanelShow,
                                );
                                if (_emojiPanelShow) _editFocus.unfocus();
                              },
                            ),
                            Expanded(
                              child: TextField(
                                controller: _editController,
                                focusNode: _editFocus,
                                maxLength: 140,
                                minLines: 1,
                                maxLines: 3,
                                onTap: () =>
                                    setState(() => _emojiPanelShow = false),
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  filled: false,
                                  counterText: '',
                                  hintText: parentCommentName == null
                                      ? I18n.of(context).reply
                                      : '${I18n.of(context).reply_to} $parentCommentName',
                                ),
                              ),
                            ),
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _editController,
                              builder: (context, value, _) => IconButton(
                                tooltip: I18n.of(context).send_comment,
                                color: const Color(0xff007aff),
                                iconSize: 32,
                                icon: const Icon(Icons.arrow_circle_up),
                                onPressed: _sending || value.text.trim().isEmpty
                                    ? null
                                    : _send,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (MediaQuery.of(context).viewInsets.bottom == 0 &&
                        _emojiPanelShow)
                      _buildEmojiPanel(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _send() async {
    final text = _editController.text.trim();
    if (_sending || text.isEmpty || banList.any(text.contains)) return;
    final parent = parentCommentId;
    setState(() => _sending = true);
    try {
      if (widget.type == CommentArtWorkType.ILLUST) {
        await apiClient.postIllustComment(
          widget.id,
          text,
          parent_comment_id: parent,
        );
      } else {
        await apiClient.postNovelComment(
          widget.id,
          text,
          parent_comment_id: parent,
        );
      }
      if (!mounted) return;
      if (_editController.text.trim() == text) _editController.clear();
      HapticUtil.medium();
      _store.fetch();
      if (parent != null && _expanded.contains(parent)) _loadReplies(parent);
    } catch (_) {
      if (mounted) NativeFeedback.showText(text: I18n.of(context).failed);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  final _expanded = <int>{};
  final _loading = <int>{};
  final _threads = <int, List<Comment>>{};
  final _next = <int, String?>{};
  final _errors = <int>{};
  Future<void> _loadReplies(int parent, {bool more = false}) async {
    if (!_loading.add(parent)) return;
    setState(() => _errors.remove(parent));
    try {
      final response = more
          ? await apiClient.getNext(_next[parent]!)
          : widget.type == CommentArtWorkType.ILLUST
          ? await apiClient.getIllustCommentsReplies(parent)
          : await apiClient.getNovelCommentsReplies(parent);
      final result = CommentResponse.fromJson(response.data);
      if (!mounted) return;
      setState(() {
        _threads[parent] = [if (more) ...?_threads[parent], ...result.comments];
        _next[parent] = result.nextUrl;
      });
    } catch (_) {
      if (mounted) setState(() => _errors.add(parent));
    } finally {
      if (mounted) setState(() => _loading.remove(parent));
    }
  }

  Widget _replyThread(Comment comment, Set<int> ancestors) {
    final id = comment.id!;
    final expanded = _expanded.contains(id);
    final strings = I18n.of(context);
    final replies = _threads[id];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: const Color(0xff007aff)),
          icon: Icon(
            expanded ? Apple.CupertinoIcons.chevron_up : Apple.CupertinoIcons.chevron_down,
            size: 16,
          ),
          label: Text(expanded ? strings.hide : strings.view_replies),
          onPressed: () {
            setState(() {
              if (expanded) {
                _expanded.remove(id);
              } else {
                _expanded.add(id);
              }
            });
            if (!expanded && replies == null) _loadReplies(id);
          },
        ),
        if (expanded) ...[
          for (final reply in replies ?? <Comment>[])
            if (!commentHateByUser(reply))
              _commentRow(reply, {...ancestors, id}),
          if (_loading.contains(id))
            const LinearProgressIndicator(minHeight: 1)
          else if (_errors.contains(id) || _next[id]?.isNotEmpty == true)
            TextButton(
              onPressed: () =>
                  _loadReplies(id, more: _next[id]?.isNotEmpty == true),
              child: Text(_errors.contains(id) ? strings.retry : strings.more),
            )
          else if (replies?.isEmpty == true)
            Text(strings.no_result),
        ],
      ],
    );
  }

  Widget _commentRow(Comment comment, Set<int> ancestors) {
    if (comment.user?.id == null ||
        banList.any((word) => (comment.comment ?? '').contains(word)))
      return const SizedBox.shrink();
    return Container(
      child: Row(
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: ancestors.length > 1
                ? const SizedBox.shrink()
                : PainterAvatar(
                    url: comment.user!.profileImageUrls.medium,
                    id: comment.user!.id!,
                    size: ancestors.isEmpty
                        ? const Size(36, 36)
                        : const Size(24, 24),
                  ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.max,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.max,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        comment.user!.name,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.secondary,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    _buildTrailingRow(comment, context),
                  ],
                ),
                if (comment.parentComment?.user != null)
                  Text('To ${comment.parentComment!.user!.name}'),
                if (comment.stamp == null)
                  Padding(
                    padding: const EdgeInsets.only(right: 4.0),
                    child: _buildCommentContent(context, comment),
                  ),
                if (comment.stamp != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 4.0),
                    child: PixivImage(
                      comment.stamp!.stamp_url!,
                      height: 100,
                      width: 100,
                    ),
                  ),
                if (comment.hasReplies == true &&
                    comment.id != null &&
                    !ancestors.contains(comment.id))
                  _replyThread(comment, ancestors),
                Padding(
                  padding: const EdgeInsets.only(top: 8.0),
                  child: Text(
                    comment.date.toString().toShortTime(),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.secondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  SelectionArea _buildCommentContent(BuildContext context, Comment comment) {
    return SelectionArea(
      contextMenuBuilder: (context, selectableRegionState) {
        return _buildSelectionMenu(selectableRegionState, context);
      },
      child: CommentEmojiText(text: comment.comment ?? ""),
    );
  }

  Widget _buildTrailingRow(Comment comment, BuildContext context) {
    return Row(
      children: [
        GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {
            if (widget.isReplay) return;
            parentCommentId = comment.id;
            _editFocus.requestFocus();
            setState(() {
              parentCommentName = comment.user!.name;
            });
          },
          child: Text(
            widget.isReplay ? "" : I18n.of(context).reply,
            style: TextStyle(
              color: Theme.of(context).colorScheme.secondary,
              fontSize: 12,
            ),
          ),
        ),
        SizedBox.square(
          dimension: 44,
          child: usesAppleControls(context)
              ? AppleMenuButton({
                  'symbol': 'ellipsis',
                  'label': I18n.of(context).more,
                  'labels': [I18n.of(context).ban, I18n.of(context).report],
                  'symbols': ['nosign', 'flag'],
                  'fixedOrder': true,
                  'dark': Theme.of(context).brightness == Brightness.dark,
                }, (index) => _commentAction(comment, index))
              : PopupMenuButton<int>(
                  onSelected: (value) => _commentAction(comment, value),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 0, child: Text(I18n.of(context).ban)),
                    PopupMenuItem(
                      value: 1,
                      child: Text(I18n.of(context).report),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  void _commentAction(Comment comment, int index) {
    if (index == 0) {
      muteStore.insertComment(comment);
      return;
    }
    final author = comment.user?.id;
    final url = author != null
        ? Uri.https('www.pixiv.net', '/users/$author')
        : widget.type == CommentArtWorkType.NOVEL
        ? Uri.https('www.pixiv.net', '/novel/show.php', {
            'id': widget.id.toString(),
          })
        : Uri.https('www.pixiv.net', '/artworks/${widget.id}');
    Reporter.show(context, url);
  }

  AdaptiveTextSelectionToolbar _buildSelectionMenu(
    SelectableRegionState editableTextState,
    BuildContext context,
  ) {
    final List<ContextMenuButtonItem> buttonItems =
        editableTextState.contextMenuButtonItems;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: buttonItems,
    );
  }
}
