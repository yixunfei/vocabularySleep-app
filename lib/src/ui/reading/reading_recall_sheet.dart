import 'package:flutter/material.dart';

Future<void> showReadingRecallSheet(
  BuildContext context, {
  required WidgetBuilder builder,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 1),
  constraints: const BoxConstraints(maxWidth: 600),
  builder: builder,
);
