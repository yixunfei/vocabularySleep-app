import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../services/ai/ai_assistant_gateway.dart';
import '../../services/ai/ai_assistant_models.dart';
import '../../services/ai/ai_study_request.dart';
import '../../state/app_state_provider.dart';
import 'ai_settings_page.dart';
import 'ai_study_provider.dart';

class AiStudyPage extends ConsumerStatefulWidget {
  const AiStudyPage({
    super.key,
    this.word = '',
    this.meaning = '',
    this.reasons = const [],
    this.summary = '',
    this.initialCapability,
  });
  final String word;
  final String meaning;
  final List<String> reasons;
  final String summary;
  final AiCapability? initialCapability;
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

  Future<void> _generate(AppI18n i18n) async {
    final controller = ref.read(aiStudyProvider);
    if (controller == null || _busy) return;
    if (_capability == AiCapability.freeChat && _question.text.trim().isEmpty) {
      setState(() => _errorKey = 'ai.question_required');
      return;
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
          capability: _capability,
          languageCode: i18n.languageCode,
          word: widget.word,
          meaning: widget.meaning,
          reasons: widget.reasons,
          summary: widget.summary,
          question: _capability == AiCapability.freeChat
              ? _question.text.trim()
              : '',
          online: controller.isEnabled,
        ),
        cancellation: token,
      );
      if (mounted && _token == token && !token.isCancelled) {
        setState(() => _response = response);
      }
    } on AiAssistantException catch (e) {
      if (mounted && _token == token && !token.isCancelled) {
        setState(
          () => _errorKey = e.kind == AiAssistantErrorKind.rateLimited
              ? 'ai.rate_limited'
              : 'ai.failed',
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
          if (widget.word.isNotEmpty) Text(widget.word),
          if (widget.meaning.isNotEmpty) Text(widget.meaning),
          if (widget.reasons.isNotEmpty) Text(widget.reasons.join(', ')),
          if (widget.summary.isNotEmpty) Text(widget.summary),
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
    return Scaffold(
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
              Text(
                i18n.t(
                  controller?.isEnabled == true
                      ? 'ai.online_notice'
                      : 'ai.local_notice',
                ),
              ),
              const SizedBox(height: 12),
              if (widget.word.isNotEmpty || widget.summary.isNotEmpty)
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
  }
}

String aiCapabilityKey(AiCapability capability) => switch (capability) {
  AiCapability.explainMistake => 'ai.capability.explain',
  AiCapability.generateExamples => 'ai.capability.examples',
  AiCapability.suggestQuestions => 'ai.capability.questions',
  AiCapability.summarizeSession => 'ai.capability.summary',
  AiCapability.freeChat => 'ai.capability.chat',
};
