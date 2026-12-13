import 'package:flutter/material.dart';

import '../../i18n/app_i18n.dart';
import '../../models/practice_question_type.dart';
import '../../services/learning/practice_content_policy.dart';
import '../../services/learning/spelling_comparison.dart';
import '../ai/ai_study_entry.dart';

class PracticeAnswerCoach extends StatefulWidget {
  const PracticeAnswerCoach({
    super.key,
    required this.i18n,
    required this.type,
    required this.word,
    required this.meaning,
    required this.reasonIds,
    this.submitted,
  });

  final AppI18n i18n;
  final PracticeQuestionType type;
  final String word;
  final String meaning;
  final List<String> reasonIds;
  final String? submitted;

  @override
  State<PracticeAnswerCoach> createState() => _PracticeAnswerCoachState();
}

class _PracticeAnswerCoachState extends State<PracticeAnswerCoach> {
  @override
  Widget build(BuildContext context) {
    final i18n = widget.i18n;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(i18n.t('ai.feedback.title')),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        switch (widget.type) {
          PracticeQuestionType.meaningChoice => _meaningChoice(i18n),
          PracticeQuestionType.spelling => _spelling(i18n),
          _ => PracticeRecallCheckButton(
            i18n: i18n,
            word: widget.word,
            meaning: widget.meaning,
          ),
        },
        AiStudyEntry(
          i18n: i18n,
          word: widget.word,
          meaning: widget.meaning,
          reasons: widget.reasonIds,
          submitted: widget.submitted,
          questionType: widget.type,
        ),
      ],
    );
  }

  Widget _meaningChoice(AppI18n i18n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.submitted case final answer?) ...[
        Text(i18n.t('ai.feedback.your_answer')),
        SelectableText(answer),
      ],
      Text(i18n.t('ai.feedback.correct_answer')),
      SelectableText(widget.meaning),
      Text(
        i18n.t(
          widget.submitted == null ||
                  widget.submitted!.trim() == widget.meaning.trim()
              ? 'ai.feedback.possible_hint'
              : 'ai.feedback.context_hint',
        ),
      ),
    ],
  );

  Widget _spelling(AppI18n i18n) {
    final submitted = widget.submitted;
    final expected = widget.word.characters.take(160).toList();
    final actual = submitted?.characters.take(160).toList() ?? const <String>[];
    final (actualEdits, expectedEdits) = spellingDifferences(actual, expected);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (submitted != null) ...[
          Text(i18n.t('ai.feedback.your_answer')),
          _marked(actual, actualEdits),
        ],
        Text(i18n.t('ai.feedback.correct_answer')),
        _marked(expected, submitted == null ? const {} : expectedEdits),
        TextButton(
          onPressed: () => _openAnswerSelfCheck(
            context,
            i18n: i18n,
            spelling: true,
            word: widget.word,
            meaning: widget.meaning,
          ),
          child: Text(i18n.t('ai.feedback.retry_spelling')),
        ),
      ],
    );
  }

  Widget _marked(List<String> characters, Set<int> edits) =>
      SelectableText.rich(
        TextSpan(
          children: [
            for (final (index, character) in characters.indexed)
              TextSpan(
                text: character,
                style: edits.contains(index)
                    ? TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        decoration: TextDecoration.underline,
                        fontWeight: FontWeight.bold,
                      )
                    : null,
              ),
          ],
        ),
      );
}

class PracticeRecallCheckButton extends StatelessWidget {
  const PracticeRecallCheckButton({
    super.key,
    required this.i18n,
    required this.word,
    required this.meaning,
  });

  final AppI18n i18n;
  final String word, meaning;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    onPressed: () => _openAnswerSelfCheck(
      context,
      i18n: i18n,
      spelling: false,
      word: word,
      meaning: meaning,
    ),
    child: Text(i18n.t('ai.feedback.recall_check')),
  );
}

void _openAnswerSelfCheck(
  BuildContext context, {
  required AppI18n i18n,
  required bool spelling,
  required String word,
  required String meaning,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => _AnswerSelfCheck(
      i18n: i18n,
      spelling: spelling,
      word: word,
      meaning: meaning,
    ),
  ),
);

class _AnswerSelfCheck extends StatefulWidget {
  const _AnswerSelfCheck({
    required this.i18n,
    required this.spelling,
    required this.word,
    required this.meaning,
  });

  final AppI18n i18n;
  final bool spelling;
  final String word, meaning;

  @override
  State<_AnswerSelfCheck> createState() => _AnswerSelfCheckState();
}

class _AnswerSelfCheckState extends State<_AnswerSelfCheck> {
  final _input = TextEditingController();
  bool _reveal = false;
  bool? _matched;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i18n = widget.i18n;
    final title = widget.spelling
        ? 'ai.feedback.retry_spelling'
        : 'ai.feedback.recall_check';
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t(title))),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SelectableText(widget.spelling ? widget.meaning : widget.word),
              if (widget.spelling) ...[
                TextField(
                  controller: _input,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(labelText: i18n.t(title)),
                  onChanged: (_) {
                    if (_matched != null) setState(() => _matched = null);
                  },
                ),
                FilledButton(
                  onPressed: () => setState(() {
                    _matched = matchesPracticeSpelling(
                      _input.text,
                      widget.word,
                    );
                  }),
                  child: Text(i18n.t('ai.feedback.check_spelling')),
                ),
                if (_matched case final matched?)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      i18n.t(
                        matched
                            ? 'ai.feedback.retry_matched'
                            : 'ai.feedback.retry_missed',
                      ),
                    ),
                  ),
              ] else
                Text(i18n.t('ai.feedback.restate')),
              if (_reveal)
                SelectableText(widget.spelling ? widget.word : widget.meaning),
              TextButton(
                onPressed: () => setState(() => _reveal = !_reveal),
                child: Text(
                  i18n.t(
                    _reveal ? 'reading.reader.hide_answer' : 'ai.usage.reveal',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
