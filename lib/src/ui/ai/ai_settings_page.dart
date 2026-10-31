import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/app_i18n.dart';
import '../../services/ai/ai_study_controller.dart';
import '../../state/app_state_provider.dart';
import 'ai_study_provider.dart';

class AiSettingsPage extends ConsumerStatefulWidget {
  const AiSettingsPage({super.key});
  @override
  ConsumerState<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends ConsumerState<AiSettingsPage> {
  final _endpoint = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _enabled = false;
  bool? _hasKey;
  bool _removeKey = false;
  bool _busy = false;
  String? _messageKey;

  @override
  void initState() {
    super.initState();
    final controller = ref.read(aiStudyProvider);
    if (controller == null) return;
    _endpoint.text = controller.endpoint;
    _model.text = controller.model;
    _enabled = controller.isEnabled;
    _loadKeyStatus(controller);
  }

  Future<void> _loadKeyStatus(AiStudyController controller) async {
    try {
      final hasKey = await controller.hasApiKey();
      if (mounted) setState(() => _hasKey = hasKey);
    } catch (_) {
      if (mounted) setState(() => _messageKey = 'ai.settings.storage_error');
    }
  }

  Future<void> _save(AiStudyController controller) async {
    if (_busy) return;
    if (_enabled &&
        (!AiStudyController.validEndpoint(_endpoint.text.trim()) ||
            _model.text.trim().isEmpty)) {
      setState(() => _messageKey = 'ai.settings.invalid_connection');
      return;
    }
    if (_enabled &&
        _key.text.trim().isEmpty &&
        (_removeKey || _hasKey != true)) {
      setState(() => _messageKey = 'ai.settings.key_required');
      return;
    }
    setState(() {
      _busy = true;
      _messageKey = null;
    });
    try {
      await controller.save(
        enabled: _enabled,
        endpoint: _endpoint.text,
        model: _model.text,
        apiKey: _removeKey ? '' : (_key.text.isEmpty ? null : _key.text),
      );
      if (!mounted) return;
      _key.clear();
      await _loadKeyStatus(controller);
      if (mounted) {
        setState(() {
          _removeKey = false;
          _messageKey = 'ai.settings.saved';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _enabled = controller.isEnabled;
          _messageKey = 'ai.settings.storage_error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  List<Widget> _connectionFields(AppI18n i18n) => [
    TextField(
      controller: _endpoint,
      enabled: !_busy,
      autocorrect: false,
      decoration: InputDecoration(labelText: i18n.t('ai.settings.endpoint')),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _model,
      enabled: !_busy,
      maxLength: 120,
      decoration: InputDecoration(labelText: i18n.t('ai.settings.model')),
    ),
    TextField(
      controller: _key,
      enabled: !_busy && !_removeKey,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: i18n.t('ai.settings.api_key'),
        helperText: i18n.t(
          _hasKey == true
              ? 'ai.settings.key_saved'
              : 'ai.settings.key_required',
        ),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(aiStudyProvider);
    final i18n = AppI18n(
      ref.watch(appStateProvider.select((s) => s.uiLanguage)),
    );
    return Scaffold(
      appBar: AppBar(title: Text(i18n.t('ai.settings.title'))),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(i18n.t('ai.settings.privacy')),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(i18n.t('ai.settings.consent')),
                value: _enabled,
                onChanged: _busy ? null : (v) => setState(() => _enabled = v),
              ),
              ..._connectionFields(i18n),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _removeKey,
                title: Text(i18n.t('ai.settings.remove_key')),
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _removeKey = v ?? false;
                        if (_removeKey) {
                          _key.clear();
                          _enabled = false;
                        }
                      }),
              ),
              if (_messageKey != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    i18n.t(_messageKey!),
                    key: const ValueKey('ai-settings-message'),
                  ),
                ),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: controller == null || _busy
                    ? null
                    : () => _save(controller),
                child: Text(i18n.t(_busy ? 'ai.loading' : 'ai.settings.save')),
              ),
              TextButton(
                onPressed: controller == null || _busy
                    ? null
                    : () async {
                        await controller.clearCache();
                        if (mounted) {
                          setState(
                            () => _messageKey = 'ai.settings.cache_cleared',
                          );
                        }
                      },
                child: Text(i18n.t('ai.settings.clear_cache')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
