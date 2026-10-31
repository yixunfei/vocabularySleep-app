import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../secure_key_value_store.dart';
import '../settings_service.dart';
import 'ai_assistant_gateway.dart';
import 'ai_assistant_models.dart';
import 'ai_assistant_service.dart';
import 'local_template_ai_provider.dart';
import 'openai_compatible_provider.dart';

/// Owns opt-in networking and ephemeral AI state, independent of learning writes.
class AiStudyController extends ChangeNotifier implements AiAssistantGateway {
  AiStudyController({
    required this.settings,
    required this.secureStore,
    http.Client Function()? clientFactory,
    DateTime Function()? now,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _now = now ?? DateTime.now;

  static const apiKeySlot = 'ai_assistant.api_key.v1';
  static const defaultEndpoint = 'https://api.openai.com/v1/chat/completions';
  static const defaultModel = 'gpt-4o-mini';
  final SettingsService settings;
  final SecureKeyValueStore secureStore;
  final http.Client Function() _clientFactory;
  final DateTime Function() _now;
  final _cache = <String, (DateTime, AiAssistantResponse)>{};
  final _clients = <http.Client, AiCancellationToken>{};
  final _starts = <DateTime>[];
  int _generation = 0;
  bool _saving = false;
  bool _disposed = false;

  String get endpoint =>
      settings.loadAiAssistantConnection()['endpoint'] ?? defaultEndpoint;
  String get model =>
      settings.loadAiAssistantConnection()['model'] ?? defaultModel;
  bool get saving => _saving;
  @override
  bool get isEnabled => settings.loadAiAssistantEnabled();
  @override
  String get activeProviderId =>
      isEnabled ? OpenAiCompatibleProvider.id : LocalTemplateAiProvider.id;

  static bool validEndpoint(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  Future<bool> hasApiKey() async =>
      (await secureStore.read(apiKeySlot))?.trim().isNotEmpty ?? false;

  /// null preserves the existing key; empty removes it. Never return key text.
  Future<void> save({
    required bool enabled,
    required String endpoint,
    required String model,
    String? apiKey,
  }) async {
    if (_disposed) {
      throw const AiAssistantException(AiAssistantErrorKind.cancelled);
    }
    if (_saving) {
      throw const AiAssistantException(AiAssistantErrorKind.rateLimited);
    }
    // Revoking consent and removing credentials must work even with invalid drafts.
    if (enabled &&
        (!validEndpoint(endpoint.trim()) ||
            model.trim().isEmpty ||
            model.length > 120)) {
      throw const AiAssistantException(AiAssistantErrorKind.invalidResponse);
    }
    _saving = true;
    _invalidate();
    try {
      // Disable first: storage failure must not leave partially changed consent active.
      settings.saveAiAssistantEnabled(false);
      notifyListeners();
      if (apiKey != null) {
        await secureStore.write(
          apiKeySlot,
          apiKey.trim().isEmpty ? null : apiKey.trim(),
        );
      }
      if (enabled && !await hasApiKey()) {
        throw const AiAssistantException(
          AiAssistantErrorKind.missingCredentials,
        );
      }
      settings.saveAiAssistantConnection(
        endpoint: endpoint.trim(),
        model: model.trim(),
      );
      settings.saveAiAssistantEnabled(enabled);
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _invalidate() {
    _generation++;
    _cache.clear();
    for (final entry in _clients.entries) {
      entry.value.cancel();
      entry.key.close();
    }
    _clients.clear();
  }

  @override
  Future<void> clearCache() async {
    _invalidate();
  }

  @override
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  }) async {
    final token = cancellation ?? AiCancellationToken();
    token.throwIfCancelled();
    if (_disposed || _saving) {
      throw const AiAssistantException(AiAssistantErrorKind.cancelled);
    }
    if (!isEnabled ||
        request.context.privacyLevel == AiPrivacyLevel.localOnly) {
      return const LocalTemplateAiProvider().complete(
        request,
        cancellation: token,
      );
    }
    final generation = _generation;
    final connection = (endpoint, model);
    if (!validEndpoint(connection.$1) ||
        connection.$2.trim().isEmpty ||
        (request.context.sessionSummary?.isNotEmpty == true &&
            request.context.privacyLevel != AiPrivacyLevel.userConsented)) {
      return const LocalTemplateAiProvider().complete(
        request,
        cancellation: token,
      );
    }
    final key = sha256
        .convert(
          utf8.encode(
            jsonEncode([connection.$1, connection.$2, request.cacheKey()]),
          ),
        )
        .toString();
    final cached = _cache.remove(key);
    if (cached != null &&
        _now().difference(cached.$1) < const Duration(minutes: 15)) {
      _cache[key] = cached;
      return AiAssistantResponse(
        text: cached.$2.text,
        fromCache: true,
        providerId: cached.$2.providerId,
        modelId: cached.$2.modelId,
      );
    }
    _starts.removeWhere(
      (t) => _now().difference(t) >= const Duration(minutes: 1),
    );
    if (_clients.isNotEmpty || _starts.length >= 6) {
      throw const AiAssistantException(AiAssistantErrorKind.rateLimited);
    }
    _starts.add(_now());
    final client = _clientFactory();
    _clients[client] = token;
    unawaited(
      token.whenCancelled.then((_) {
        if (_clients.containsKey(client)) client.close();
      }),
    );
    try {
      final provider = OpenAiCompatibleProvider(
        endpoint: connection.$1,
        model: connection.$2,
        apiKeyReader: () => secureStore.read(apiKeySlot),
        enabledReader: () async =>
            !_disposed && !_saving && isEnabled && generation == _generation,
        httpClient: client,
      );
      // Refresh before gateway selection; the old DI never did this and always fell back.
      await provider.refreshAvailability();
      token.throwIfCancelled();
      final response = await AiAssistantService(
        primaryProvider: provider,
        fallbackProvider: const LocalTemplateAiProvider(),
      ).complete(request, cancellation: token);
      token.throwIfCancelled();
      if (generation != _generation || !isEnabled) {
        throw const AiAssistantException(AiAssistantErrorKind.cancelled);
      }
      if (response.providerId == OpenAiCompatibleProvider.id) {
        _cache[key] = (_now(), response);
        while (_cache.length > 32) {
          _cache.remove(_cache.keys.first);
        }
      }
      return response;
    } finally {
      _clients.remove(client);
      client.close();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidate();
    super.dispose();
  }
}
