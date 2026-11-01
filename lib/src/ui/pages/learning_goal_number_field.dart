import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';

int? parseLearningGoalInteger(String? raw, int min, int max) {
  final value = int.tryParse(raw?.trim() ?? '', radix: 10);
  return value != null && value >= min && value <= max ? value : null;
}

class LearningGoalNumberField extends StatelessWidget {
  const LearningGoalNumberField({
    super.key,
    required this.i18n,
    required this.controller,
    required this.min,
    required this.max,
    required this.unit,
    this.enabled = true,
    this.onChanged,
  });

  final AppI18n i18n;
  final TextEditingController controller;
  final int min;
  final int max;
  final String unit;
  final bool enabled;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    enabled: enabled,
    keyboardType: TextInputType.number,
    autovalidateMode: AutovalidateMode.onUserInteraction,
    decoration: InputDecoration(
      border: const OutlineInputBorder(),
      suffixText: unit,
      errorMaxLines: 4,
    ),
    validator: (raw) =>
        !enabled || parseLearningGoalInteger(raw, min, max) != null
        ? null
        : i18n.t(
            'practice.learning.wizard_integer_range_error',
            params: {'min': min, 'max': max},
          ),
    onChanged: (_) => onChanged?.call(),
  );
}
