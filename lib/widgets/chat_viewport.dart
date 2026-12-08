import 'dart:async';

import 'package:flutter/material.dart';

import '../chat_scroll_memory.dart';
import '../l10n.dart';

const double _bottomThreshold = 24;
const double _jumpButtonDistance = 80;

/// Lets the screen ask the current chat viewport to jump to the newest message.
class ChatViewportController {
  ChatViewportState? _state;

  void scrollToBottom({bool animate = true}) {
    _state?.scrollToBottom(animate: animate);
  }

  bool get following => _state?._stickToBottom ?? true;

  void _attach(ChatViewportState state) {
    _state = state;
  }

  void _detach(ChatViewportState state) {
    if (identical(_state, state)) _state = null;
  }
}

/// A chronological message list with independent reading position.
///
/// While the viewport is at the bottom it follows new tokens. As soon as the
/// user scrolls up by more than [_bottomThreshold], the viewport stays where it
/// is: new messages are appended below without moving the visible text.
class ChatViewport extends StatefulWidget {
  const ChatViewport({
    super.key,
    required this.chatId,
    required this.memory,
    required this.revision,
    required this.itemCount,
    required this.itemBuilder,
    required this.padding,
    this.controller,
  });

  final String chatId;
  final ChatScrollMemory memory;
  final int revision;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsetsGeometry padding;
  final ChatViewportController? controller;

  @override
  State<ChatViewport> createState() => ChatViewportState();
}

class ChatViewportState extends State<ChatViewport> {
  late final ScrollController _controller;
  late bool _stickToBottom;
  bool _showJumpButton = false;
  bool _hasNewBelow = false;
  bool _jumpScheduled = false;
  double _lastPixels = 0;
  Timer? _rememberTimer;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
    final saved = widget.memory.read(widget.chatId);
    _stickToBottom = saved == null || saved.atBottom;
    _lastPixels = _stickToBottom ? 0 : (saved?.offset ?? 0);
    _controller = ScrollController(initialScrollOffset: _lastPixels);
    _controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      if (_stickToBottom) _scheduleJumpToBottom();
    });
  }

  @override
  void didUpdateWidget(ChatViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    final grew =
        widget.revision != oldWidget.revision ||
        widget.itemCount != oldWidget.itemCount;
    if (!grew) return;
    if (_stickToBottom) {
      _scheduleJumpToBottom();
    } else if (widget.itemCount > oldWidget.itemCount ||
        widget.revision != oldWidget.revision) {
      if (!_hasNewBelow) setState(() => _hasNewBelow = true);
    }
  }

  void _onScroll() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (!position.hasContentDimensions) return;
    _lastPixels = position.pixels;
    final atBottom =
        position.pixels >= position.maxScrollExtent - _bottomThreshold;
    if (atBottom != _stickToBottom) {
      setState(() {
        _stickToBottom = atBottom;
        if (atBottom) _hasNewBelow = false;
      });
    }
    final showJump =
        position.maxScrollExtent - position.pixels > _jumpButtonDistance;
    if (showJump != _showJumpButton) {
      setState(() => _showJumpButton = showJump);
    }
    _scheduleRemember();
  }

  void _scheduleJumpToBottom() {
    if (_jumpScheduled) return;
    _jumpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _jumpScheduled = false;
      if (!mounted || !_stickToBottom || !_controller.hasClients) return;
      final position = _controller.position;
      if (!position.hasContentDimensions) return;
      _controller.jumpTo(position.maxScrollExtent);
    });
  }

  /// Moves to the newest message and resumes following the stream.
  void scrollToBottom({bool animate = true}) {
    if (!mounted) return;
    setState(() {
      _stickToBottom = true;
      _hasNewBelow = false;
    });
    if (!_controller.hasClients) return;
    final target = _controller.position.maxScrollExtent;
    if (animate) {
      _controller.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    } else {
      _controller.jumpTo(target);
    }
  }

  void _scheduleRemember() {
    _rememberTimer?.cancel();
    _rememberTimer = Timer(const Duration(milliseconds: 300), _remember);
  }

  void _remember() {
    widget.memory.save(
      widget.chatId,
      atBottom: _stickToBottom,
      offset: _lastPixels,
    );
  }

  @override
  void dispose() {
    _rememberTimer?.cancel();
    _remember();
    widget.controller?._detach(this);
    _controller.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  /// Current pixel offset; exposed for tests and diagnostics.
  double get scrollOffset =>
      _controller.hasClients ? _controller.offset : _lastPixels;

  double get maxScrollExtent => _controller.hasClients
      ? _controller.position.maxScrollExtent
      : _lastPixels;

  bool get following => _stickToBottom;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              if (_stickToBottom) _scheduleJumpToBottom();
              return false;
            },
            child: ListView.builder(
              controller: _controller,
              padding: widget.padding,
              itemCount: widget.itemCount,
              itemBuilder: widget.itemBuilder,
            ),
          ),
        ),
        if (_showJumpButton)
          Positioned(
            right: 16,
            bottom: 12,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                FloatingActionButton.small(
                  heroTag: null,
                  onPressed: scrollToBottom,
                  tooltip: L10n.t('Вниз'),
                  child: const Icon(Icons.keyboard_double_arrow_down_rounded),
                ),
                if (_hasNewBelow)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.surface, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
