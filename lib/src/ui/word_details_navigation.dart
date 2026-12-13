import 'package:flutter/material.dart';

import '../i18n/app_i18n.dart';
import '../models/word_entry.dart';
import '../state/app_state.dart';

Future<WordEntry?> loadWordDetailsForNavigation(
  BuildContext context,
  AppState state,
  WordEntry word,
) async {
  try {
    final details = await state.wordDetailsForEntry(word);
    return context.mounted && details.sameEntryAs(word) ? details : null;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppI18n(state.uiLanguage).t('wordbook.details.load_failed'),
          ),
        ),
      );
    }
    return null;
  }
}
