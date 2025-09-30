// lib/teams/animated_dialog.dart
import 'package:flutter/material.dart';

Future<T?> showAnimatedDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dialog',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, __, ___) => const SizedBox.shrink(),
    transitionBuilder: (ctx, anim, _, __) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return Transform.scale(
        scale: Tween<double>(begin: 0.95, end: 1).evaluate(curved),
        child: Opacity(
          opacity: Tween<double>(begin: 0, end: 1).evaluate(curved),
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: Builder(builder: builder),
            ),
          ),
        ),
      );
    },
  );
}
