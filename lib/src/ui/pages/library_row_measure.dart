import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';

class LibraryRowMeasure extends SingleChildRenderObjectWidget {
  const LibraryRowMeasure({
    super.key,
    required Widget child,
    required this.onSizeChanged,
  }) : super(child: child);

  final ValueChanged<Size> onSizeChanged;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _LibraryRowMeasureRenderObject(onSizeChanged);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    (renderObject as _LibraryRowMeasureRenderObject).onSizeChanged =
        onSizeChanged;
  }
}

class _LibraryRowMeasureRenderObject extends RenderProxyBox {
  _LibraryRowMeasureRenderObject(this.onSizeChanged);

  ValueChanged<Size> onSizeChanged;
  Size? _lastSize;

  @override
  void performLayout() {
    super.performLayout();
    final nextSize = size;
    if (nextSize == _lastSize) return;
    _lastSize = nextSize;
    final callback = onSizeChanged;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!attached) return;
      callback(nextSize);
    });
  }
}
