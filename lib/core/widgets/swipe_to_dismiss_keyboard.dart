import 'package:flutter/widgets.dart';

/// Closes the keyboard when the user swipes down over [child], the same way
/// the AI Coach chat does.
///
/// It watches raw pointer movement instead of relying on
/// `ScrollViewKeyboardDismissBehavior.onDrag`, which only reacts when the
/// list actually scrolls — so it also works over short or empty results.
/// Taps, horizontal swipes and scrolling are never blocked or consumed.
class SwipeDownToDismissKeyboard extends StatefulWidget {
  const SwipeDownToDismissKeyboard({
    super.key,
    required this.child,
    this.threshold = 16,
  });

  final Widget child;

  /// Downward movement, in logical pixels, before the keyboard closes.
  final double threshold;

  @override
  State<SwipeDownToDismissKeyboard> createState() =>
      _SwipeDownToDismissKeyboardState();
}

class _SwipeDownToDismissKeyboardState
    extends State<SwipeDownToDismissKeyboard> {
  int? _pointer;
  Offset? _origin;
  bool _horizontal = false;
  bool _dismissed = false;

  void _start(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _origin = event.position;
    _horizontal = false;
    _dismissed = false;
  }

  void _move(PointerMoveEvent event) {
    final origin = _origin;
    if (event.pointer != _pointer || origin == null) return;
    final movement = event.position - origin;
    final threshold = widget.threshold;
    if (movement.dx.abs() >= threshold &&
        movement.dx.abs() >= movement.dy.abs()) {
      _horizontal = true;
    }
    if (_dismissed ||
        _horizontal ||
        movement.dy < threshold ||
        movement.dy <= movement.dx.abs()) {
      return;
    }
    final focus = FocusManager.instance.primaryFocus;
    final editing =
        focus?.context?.findAncestorStateOfType<EditableTextState>() != null;
    if (focus != null && editing) {
      _dismissed = true;
      focus.unfocus();
    }
  }

  void _end(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _origin = null;
    _horizontal = false;
    _dismissed = false;
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _start,
        onPointerMove: _move,
        onPointerUp: _end,
        onPointerCancel: _end,
        child: widget.child,
      );
}
