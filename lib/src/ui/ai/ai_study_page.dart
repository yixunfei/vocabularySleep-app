import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/module_system/module_id.dart';
import '../../i18n/app_i18n.dart';
import '../../models/practice_question_type.dart';
import '../../models/study_sense_snapshot.dart';
import '../../services/ai/ai_assistant_gateway.dart';
import '../../services/ai/ai_assistant_models.dart';
import '../../services/ai/ai_study_controller.dart';
import '../../services/ai/ai_study_request.dart';
import '../../state/app_state_provider.dart';
import '../module/module_access.dart';
import '../pages/practice_page.dart';
import '../pages/practice_review_page.dart';
import '../pages/practice_support.dart';
import '../ui_copy.dart';
import 'ai_settings_page.dart';
import 'ai_study_provider.dart';
import 'ai_word_picker_page.dart';

class AiStudyPage extends ConsumerStatefulWidget {
  const AiStudyPage({
    super.key,
    this.word = '',
    this.meaning = '',
    this.reasons = const [],
    this.summary = '',
    this.initialCapability,
    this.submitted,
    this.questionType,
  });
  final String word;
  final String meaning;
  final List<String> reasons;
  final String summary;
  final AiCapability? initialCapability;
  final String? submitted;
  final PracticeQuestionType? questionType;
  @override
  ConsumerState<AiStudyPage> createState() => _AiStudyPageState();
}

class _AiStudyPageState extends ConsumerState<AiStudyPage> {
  final _question = TextEditingController();
  late AiCapability _capability;
  AiCancellationToken? _token;
  AiAssistantResponse? _response;
  String? _errorKey;
  bool _busy = false;
  bool _confirming = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _capability =
        widget.initialCapability ??
        (widget.word.isNotEmpty
            ? AiCapability.explainMistake
            : widget.summary.isNotEmpty
            ? AiCapability.summarizeSession
            : AiCapability.freeChat);
  }

  void _cancel() {
    _token?.cancel();
    setState(() {
      _busy = false;
      _token = null;
    });
  }

  Future<bool?> _confirmSummary(
    AppI18n i18n,
    AiOnlineConnection connection,
    String summary,
  ) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(i18n.t('ai.summary.confirm')),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(connection.model),
          Text(connection.endpoint),
          const SizedBox(height: 8),
          Text(summary),
        ],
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

  Future<void> _generate(AppI18n i18n) async {
    var controller = ref.read(aiStudyProvider);
    if (controller == null || _busy || _confirming || _leaving) return;
    final capability = _capability;
    final question = _question.text.trim();
    if (capability == AiCapability.freeChat && question.isEmpty) {
      setState(() => _errorKey = 'ai.question_required');
      return;
    }
    final summary = capability == AiCapability.summarizeSession
        ? clipStudyText(widget.summary, 600)
        : '';
    final connection = controller.onlineConnection;
    final summaryConnection = summary.isNotEmpty ? connection : null;
    if (summaryConnection != null) {
      _confirming = true;
      final confirmed = await _confirmSummary(i18n, summaryConnection, summary);
      _confirming = false;
      if (!mounted || _leaving || confirmed != true) return;
      final current = ref.read(aiStudyProvider);
      if (current == null ||
          !current.isCurrentOnlineConnection(summaryConnection)) {
        setState(() => _errorKey = 'ai.connection_changed');
        return;
      }
      controller = current;
    }
    final token = AiCancellationToken();
    _token = token;
    setState(() {
      _busy = true;
      _errorKey = null;
      _response = null;
    });
    try {
      final response = await controller.complete(
        buildAiStudyRequest(
          capability: capability,
          languageCode: i18n.languageCode,
          word: widget.word,
          meaning: widget.meaning,
          reasons: widget.reasons,
          summary: summary,
          submitted: widget.submitted,
          questionType: widget.questionType?.storageValue,
          question: question,
          online: controller.isEnabled,
          summaryConfirmed: summaryConnection != null,
        ),
        cancellation: token,
        confirmedConnection: summaryConnection,
      );
      if (mounted && _token == token && !token.isCancelled) {
        if (connection != null &&
            ref.read(aiStudyProvider)?.isCurrentOnlineConnection(connection) !=
                true) {
          throw const AiAssistantException(
            AiAssistantErrorKind.connectionChanged,
          );
        }
        setState(() => _response = response);
      }
    } on AiAssistantException catch (e) {
      if (mounted && _token == token && !token.isCancelled) {
        setState(
          () => _errorKey = switch (e.kind) {
            AiAssistantErrorKind.connectionChanged => 'ai.connection_changed',
            AiAssistantErrorKind.rateLimited => 'ai.rate_limited',
            _ => 'ai.failed',
          },
        );
      }
    } catch (_) {
      if (mounted && _token == token && !token.isCancelled) {
        setState(() => _errorKey = 'ai.failed');
      }
    } finally {
      if (mounted && _token == token) {
        setState(() {
          _busy = false;
          _token = null;
        });
      }
    }
  }

  void _cancelOnExit(bool didPop, void result) {
    if (!didPop) return;
    _leaving = true;
    _token?.cancel();
    _token = null;
  }

  @override
  void dispose() {
    _token?.cancel();
    _question.dispose();
    super.dispose();
  }

  Widget _contextCard(AppI18n i18n) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(i18n.t('ai.context')),
          if (_capability == AiCapability.summarizeSession)
            Text(clipStudyText(widget.summary, 600))
          else ...[
            if (widget.word.isNotEmpty) Text(widget.word),
            if (widget.meaning.isNotEmpty) Text(widget.meaning),
            if (_capability == AiCapability.explainMistake) ...[
              if (widget.reasons.isNotEmpty)
                Text(
                  widget.reasons
                      .map(
                        (reason) => widget.questionType == null
                            ? reason
                            : practiceWeakReasonLabel(i18n, reason),
                      )
                      .join(' · '),
                ),
              if (widget.submitted != null && widget.questionType != null)
                Text(
                  i18n.t(
                    'ai.feedback.submitted_preview',
                    params: {'answer': widget.submitted},
                  ),
                ),
            ],
          ],
        ],
      ),
    ),
  );

  Widget _responseCard(AppI18n i18n, AiAssistantResponse response) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            i18n.t(
              response.localTextKey != null
                  ? 'ai.source.local'
                  : response.fromCache
                  ? 'ai.source.cache'
                  : 'ai.source.online',
            ),
          ),
          const SizedBox(height: 8),
          SelectableText(
            response.localTextKey == null
                ? response.text
                : i18n.t(response.localTextKey!, params: response.localParams),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(aiStudyProvider);
    final i18n = AppI18n(
      ref.watch(appStateProvider.select((s) => s.uiLanguage)),
    );
    final capabilities = [
      if (widget.word.isNotEmpty) ...[
        AiCapability.explainMistake,
        AiCapability.generateExamples,
        AiCapability.suggestQuestions,
      ],
      if (widget.summary.isNotEmpty) AiCapability.summarizeSession,
      AiCapability.freeChat,
    ];
    final page = Scaffold(
      appBar: AppBar(
        title: Text(i18n.t('ai.title')),
        actions: [
          IconButton(
            tooltip: i18n.t('ai.settings.title'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: _busy
                ? null
                : () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AiSettingsPage(),
                      ),
                    );
                    if (mounted) {
                      setState(() {
                        _response = null;
                        _errorKey = null;
                      });
                    }
                  },
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.word.isEmpty && widget.summary.isEmpty)
                const _AiStudySources(),
              Text(
                i18n.t(
                  controller?.isEnabled == true
                      ? 'ai.online_notice'
                      : 'ai.local_notice',
                ),
              ),
              const SizedBox(height: 12),
              if (_capability == AiCapability.summarizeSession ||
                  (_capability != AiCapability.freeChat &&
                      widget.word.isNotEmpty))
                _contextCard(i18n),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final capability in capabilities)
                    ChoiceChip(
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      label: Text(i18n.t(aiCapabilityKey(capability))),
                      selected: _capability == capability,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() {
                              _capability = capability;
                              _response = null;
                              _errorKey = null;
                            }),
                    ),
                ],
              ),
              if (_capability == AiCapability.freeChat)
                TextField(
                  controller: _question,
                  enabled: !_busy,
                  minLines: 2,
                  maxLines: 5,
                  maxLength: 1000,
                  decoration: InputDecoration(labelText: i18n.t('ai.question')),
                ),
              const SizedBox(height: 12),
              if (_busy) ...[
                const LinearProgressIndicator(),
                Text(i18n.t('ai.loading')),
                TextButton(
                  onPressed: _cancel,
                  child: Text(i18n.t('ai.cancel')),
                ),
              ] else
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  key: const ValueKey('ai-generate'),
                  onPressed: controller == null ? null : () => _generate(i18n),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: Text(i18n.t('ai.generate')),
                ),
              if (_errorKey != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    i18n.t(_errorKey!),
                    key: const ValueKey('ai-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_response case final response?) _responseCard(i18n, response),
            ],
          ),
        ),
      ),
    );
    return PopScope<void>(onPopInvokedWithResult: _cancelOnExit, child: page);
  }
}

class _AiStudySources extends ConsumerWidget {
  const _AiStudySources();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appStateProvider);
    final i18n = AppI18n(state.uiLanguage);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (state.isModuleEnabled(ModuleIds.study))
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => pushModuleRoute<void>(
              context,
              state: state,
              moduleId: ModuleIds.study,
              builder: (_) => const AiWordPickerPage(),
            ),
            child: Text(i18n.t('ai.usage.choose_word')),
          ),
        if (state.isModuleEnabled(ModuleIds.practice))
          ListenableBuilder(
            listenable: state.practiceRevisionListenable,
            builder: (context, child) {
              final hasHistory = state.practiceSessionHistoryCount > 0;
              return OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => pushModuleRoute<void>(
                  context,
                  state: state,
                  moduleId: ModuleIds.practice,
                  builder: (_) => hasHistory
                      ? const PracticeReviewPage()
                      : Scaffold(
                          appBar: AppBar(title: Text(pageLabelPractice(i18n))),
                          body: const SafeArea(child: PracticePage()),
                        ),
                ),
                child: Text(
                  i18n.t(
                    hasHistory
                        ? 'inline.ui.pages.practice_review_page.practice_review_ba0771'
                        : 'ai.usage.open_practice',
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

String aiCapabilityKey(AiCapability capability) => switch (capability) {
  AiCapability.explainMistake => 'ai.capability.explain',
  AiCapability.generateExamples => 'ai.capability.examples',
  AiCapability.suggestQuestions => 'ai.capability.questions',
  AiCapability.summarizeSession => 'ai.capability.summary',
  AiCapability.freeChat => 'ai.capability.chat',
  AiCapability.reading => 'reading.library.title',
  AiCapability.wordUsage => 'ai.usage.title',
  AiCapability.sentenceReview => 'ai.sense.sentence',
};
