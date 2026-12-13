import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../i18n/app_i18n.dart';
import '../../models/practice_question_type.dart';
import '../../models/study_sense_snapshot.dart';
import 'ai_study_page.dart';
import 'ai_study_provider.dart';

class AiStudyEntry extends ConsumerWidget {
  const AiStudyEntry({
    super.key,
    required this.i18n,
    this.word = '',
    this.meaning = '',
    this.reasons = const [],
    this.summary = '',
    this.compact = false,
    this.submitted,
    this.questionType,
  });
  final AppI18n i18n;
  final String word;
  final String meaning;
  final List<String> reasons;
  final String summary;
  final bool compact;
  final String? submitted;
  final PracticeQuestionType? questionType;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(aiStudyProvider) == null) return const SizedBox.shrink();
    void open() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AiStudyPage(
          word: String.fromCharCodes(word.runes.take(120)),
          meaning: String.fromCharCodes(meaning.runes.take(600)),
          reasons: reasons.take(4).toList(),
          summary: String.fromCharCodes(summary.runes.take(600)),
          submitted: submitted == null ? null : clipStudyText(submitted!, 600),
          questionType: questionType,
        ),
      ),
    );
    if (compact) {
      return IconButton(
        tooltip: i18n.t('ai.title'),
        onPressed: open,
        icon: const Icon(Icons.auto_awesome_outlined),
      );
    }
    return OutlinedButton.icon(
      onPressed: open,
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: const Icon(Icons.auto_awesome_outlined),
      label: Text(i18n.t('ai.title')),
    );
  }
}
