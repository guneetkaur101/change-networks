// lib/products List/navigator_utils.dart
import 'package:flutter/widgets.dart';

void popAfterFrame<T>(BuildContext context, [T? result]) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final nav = Navigator.of(context, rootNavigator: true);
    if (nav.canPop()) {
      nav.pop<T>(result);
    }
  });
}
