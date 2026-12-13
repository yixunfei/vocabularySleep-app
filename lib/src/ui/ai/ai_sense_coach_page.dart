import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../models/study_sense_snapshot.dart';
import '../../services/ai/ai_assistant_gateway.dart';
import '../../services/ai/ai_assistant_models.dart';
import '../../services/ai/ai_sense_coach.dart';
import '../../state/app_state_provider.dart';
import 'ai_study_provider.dart';

class AiSenseCoachPage extends ConsumerStatefulWidget {
  const AiSenseCoachPage({
    super.key,
    required this.sense,
    this.reviewing = false,
  });

  final StudySenseSnapshot sense;
  final bool reviewing;

  @override
  ConsumerState<AiSenseCoachPage> createState() => _AiSenseCoachPageState();
}

class _AiSenseCoachPageState extends ConsumerState<AiSenseCoachPage> {
  final _input = TextEditingController();
  AiCancellationToken? _request;
  Map<String, Object?>? _result;
  bool _example = false, _reveal = false, _confirming = false;
  bool _leaving = false;
  String? _error;

  Future<void> _run(AppI18n i18n) async {
    final connection = ref.read(aiStudyProvider)?.onlineConnection;
    if (connection == null || _request != null || _confirming || _leaving) {
      return;
    }
    final sentence = clipStudyText(_input.text.trim(), 300);
    if (widget.reviewing && sentence.isEmpty) {
      setState(() => _error = 'ai.sense.required');
      return;
    }
    final task = AiSenseCoachTask(
      sense: widget.sense,
      language: i18n.languageCode,
      example: _example ? widget.sense.example : null,
      sentence: widget.reviewing ? sentence : null,
    );
    _confirming = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(i18n.t('reading.create.preview')),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(connection.model),
              Text(connection.endpoint),
              Text(task.sense.word),
              Text(task.sense.meaning),
              if (task.example case final text?) Text(text),
              if (task.sentence case final text?) Text(text),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(i18n.t('ai.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(i18n.t('ai.generate')),
          ),
        ],
      ),
    );
    _confirming = false;
    if (!mounted || _leaving || confirmed != true) return;
    final controller = ref.read(aiStudyProvider);
    if (controller == null ||
        !controller.isCurrentOnlineConnection(connection)) {
      setState(() => _error = 'ai.connection_changed');
      return;
    }
    final token = AiCancellationToken();
    setState(() {
      _request = token;
      _result = null;
      _error = null;
      _reveal = false;
    });
    try {
      final response = await controller.complete(
        task.request(),
        cancellation: token,
        confirmedConnection: connection,
      );
      if (response.localTextKey != null)
        throw const AiAssistantException(AiAssistantErrorKind.unavailable);
      if (mounted && _request == token && !token.isCancelled) {
        if (ref.read(aiStudyProvider)?.isCurrentOnlineConnection(connection) !=
            true) {
          throw const AiAssistantException(
            AiAssistantErrorKind.connectionChanged,
          );
        }
        setState(() => _result = task.decode(response.text));
      }
    } catch (error) {
      if (mounted && _request == token && !token.isCancelled) {
        setState(
          () => _error = switch (error) {
            AiAssistantException(
              kind: AiAssistantErrorKind.connectionChanged,
            ) =>
              'ai.connection_changed',
            AiAssistantException(kind: AiAssistantErrorKind.rateLimited) =>
              'ai.rate_limited',
            _ => 'ai.failed',
          },
        );
      }
    } finally {
      if (mounted && _request == token) setState(() => _request = null);
    }
  }

  void _cancelOnExit(bool didPop, void result) {
    if (!didPop) return;
    _leaving = true;
    _request?.cancel();
    _request = null;
  }

  @override
  void dispose() {
    _request?.cancel();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n(
      ref.watch(appStateProvider.select((s) => s.uiLanguage)),
    );
    final enabled = ref.watch(aiStudyProvider)?.isEnabled == true;
    final busy = _request != null;
    final page = Scaffold(
      appBar: AppBar(
        title: Text(
          i18n.t(widget.reviewing ? 'ai.sense.sentence' : 'ai.usage.title'),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SelectableText(
                widget.sense.word,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              SelectableText(widget.sense.meaning),
              if (widget.reviewing)
                TextField(
                  controller: _input,
                  enabled: !busy,
                  maxLength: 300,
                  maxLines: 4,
                  minLines: 2,
                  onChanged: (_) {
                    if (_result != null || _error != null)
                      setState(() {
                        _result = null;
                        _error = null;
                      });
                  },
                  decoration: InputDecoration(
                    labelText: i18n.t('ai.sense.your_sentence'),
                  ),
                )
              else if (widget.sense.example case final text?)
                CheckboxListTile(
                  value: _example,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _example = value ?? false),
                  title: Text(i18n.t('ai.sense.share_example')),
                  subtitle: Text(text),
                ),
              if (!enabled) Text(i18n.t('ai.sense.connect')),
              if (busy) ...[
                const LinearProgressIndicator(),
                TextButton(
                  onPressed: () {
                    _request?.cancel();
                    setState(() => _request = null);
                  },
                  child: Text(i18n.t('ai.cancel')),
                ),
              ] else
                FilledButton(
                  onPressed: enabled ? () => _run(i18n) : null,
                  child: Text(
                    i18n.t(
                      widget.reviewing
                          ? 'ai.sense.check_sentence'
                          : 'ai.generate',
                    ),
                  ),
                ),
              if (_error case final error?)
                Semantics(liveRegion: true, child: Text(i18n.t(error))),
              if (_result case final result?) ..._response(i18n, result),
            ],
          ),
        ),
      ),
    );
    return PopScope<void>(onPopInvokedWithResult: _cancelOnExit, child: page);
  }

  List<Widget> _response(AppI18n i18n, Map<String, Object?> result) => [
    const Divider(),
    Text(i18n.t('ai.source.online')),
    if (widget.reviewing) ...[
      Text(
        i18n.t(
          result['usable'] == true ? 'ai.sense.usable' : 'ai.sense.revision',
        ),
      ),
      if (result['usable'] != true)
        SelectableText(result['revision']! as String),
      SelectableText(result['reason']! as String),
    ] else ...[
      SelectableText(result['note']! as String),
      SelectableText(result['example']! as String),
      SelectableText(result['question']! as String),
      if (_reveal) SelectableText(result['answer']! as String),
      TextButton(
        onPressed: () => setState(() => _reveal = !_reveal),
        child: Text(
          i18n.t(_reveal ? 'reading.reader.hide_answer' : 'ai.usage.reveal'),
        ),
      ),
    ],
  ];
}
