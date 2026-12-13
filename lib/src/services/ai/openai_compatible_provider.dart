/// OpenAI 兼容 chat completion provider（PLAN_470）。
///
/// 安全边界（开发指南第六章）：
/// - 默认不启用：`isAvailable` 同时要求 [enabledReader] 返回 true 且
///   [apiKeyReader] 读到非空 key；未授权/无 key 时由 gateway 降级。
/// - key 惰性读取不缓存明文、不写日志、不入备份/导出。
/// - 最小上下文：请求体仅 [AiAssistantRequest.prompt] + 单条 system 约束，
///   不含词库、学习历史或用户标识。
/// - http.Client 由调用方注入，便于测试与连接管理。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'ai_assistant_gateway.dart';
import 'ai_assistant_models.dart';

/// 读取 API key 的回调（应委托 `SecureKeyValueStore.read(slotKey)`）。
typedef AiApiKeyReader = Future<String?> Function();

/// 读取启用开关的回调（应委托用户显式授权的设置）。
typedef AiEnabledReader = Future<bool> Function();

class OpenAiCompatibleProvider implements AiAssistantProvider {
  // Keep the public constructor parameter names when initializing private fields.
  OpenAiCompatibleProvider({
    required this.endpoint,
    required this.model,
    required AiApiKeyReader apiKeyReader,
    required AiEnabledReader enabledReader,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 25),
    this.systemInstruction =
        'You are a concise vocabulary study assistant. Answer briefly.',
    // ignore: prefer_initializing_formals
  }) : _apiKeyReader = apiKeyReader,
       // ignore: prefer_initializing_formals
       _enabledReader = enabledReader,
       _httpClient = httpClient ?? http.Client(),
       // ignore: prefer_initializing_formals
       _timeout = timeout;

  static const String id = 'openai_compatible';

  /// chat completion endpoint（如 `https://HOST/v1/chat/completions`）。
  final String endpoint;

  /// 模型名（如 `gpt-4o-mini`）。
  final String model;

  /// 角色约束（单条 system 消息）。
  final String systemInstruction;

  final AiApiKeyReader _apiKeyReader;
  final AiEnabledReader _enabledReader;
  final http.Client _httpClient;
  final Duration _timeout;

  // 缓存仅用于 provider 选择，发送前仍复核开关与密钥。
  bool? _availabilityCache;

  @override
  String get providerId => id;

  @override
  bool get isAvailable => _availabilityCache ?? false;

  /// 刷新可用性（设置变更/启动时调用一次，不在 build 中自动调用）。
  Future<void> refreshAvailability() async {
    final enabled = await _safeReadEnabled();
    if (!enabled) {
      _availabilityCache = false;
      return;
    }
    final key = await _safeReadKey();
    _availabilityCache = key != null && key.trim().isNotEmpty;
  }

  Future<bool> _safeReadEnabled() async {
    try {
      return await _enabledReader();
    } catch (_) {
      return false;
    }
  }

  Future<String?> _safeReadKey() async {
    try {
      return await _apiKeyReader();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<AiAssistantResponse> complete(
    AiAssistantRequest request, {
    AiCancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (request.context.privacyLevel == AiPrivacyLevel.localOnly ||
        (request.context.sessionSummary?.isNotEmpty == true &&
            request.context.privacyLevel != AiPrivacyLevel.userConsented)) {
      throw const AiAssistantException(AiAssistantErrorKind.unavailable);
    }
    if (!await _safeReadEnabled()) {
      throw const AiAssistantException(AiAssistantErrorKind.unavailable);
    }
    final apiKey = await _safeReadKey();
    if (apiKey == null || apiKey.trim().isEmpty) {
      throw const AiAssistantException(AiAssistantErrorKind.missingCredentials);
    }
    cancellation?.throwIfCancelled();

    final body = jsonEncode(<String, Object?>{
      'model': model,
      'messages': <Map<String, String>>[
        <String, String>{'role': 'system', 'content': systemInstruction},
        <String, String>{'role': 'user', 'content': request.prompt},
      ],
      if (request.maxTokens != null) 'max_completion_tokens': request.maxTokens,
      'stream': false,
    });

    http.Response response;
    try {
      final outbound = http.Request('POST', Uri.parse(endpoint))
        // The confirmation binds the request to this endpoint.
        ..followRedirects = false
        ..headers['Authorization'] = 'Bearer $apiKey'
        ..headers['Content-Type'] = 'application/json'
        ..body = body;
      final pending = _readResponse(
        outbound,
        request.responseByteLimit,
        cancellation,
      ).timeout(_timeout);
      response = await Future.any([
        pending,
        if (cancellation != null)
          cancellation.whenCancelled.then<http.Response>(
            (_) => throw const AiAssistantException(
              AiAssistantErrorKind.cancelled,
            ),
          ),
      ]);
    } on AiAssistantException {
      rethrow;
    } on SocketException {
      throw const AiAssistantException(AiAssistantErrorKind.offline);
    } on TimeoutException {
      throw const AiAssistantException(AiAssistantErrorKind.timeout);
    } catch (_) {
      cancellation?.throwIfCancelled();
      throw const AiAssistantException(AiAssistantErrorKind.offline);
    }
    cancellation?.throwIfCancelled();

    if (response.statusCode == 429) {
      throw const AiAssistantException(AiAssistantErrorKind.rateLimited);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiAssistantException(
        AiAssistantErrorKind.providerFailure,
        'http ${response.statusCode}',
      );
    }

    final text = _extractFirstChoiceContent(response.bodyBytes);
    if (text == null) {
      throw const AiAssistantException(AiAssistantErrorKind.invalidResponse);
    }
    return AiAssistantResponse(
      text: text,
      fromCache: false,
      providerId: providerId,
      modelId: model,
    );
  }

  Future<http.Response> _readResponse(
    http.Request request,
    int? limit,
    AiCancellationToken? token,
  ) async {
    final response = await _httpClient.send(request);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // Classify the HTTP status before applying the successful content limit.
      await response.stream.listen(null).cancel();
      return http.Response('', response.statusCode);
    }
    if (limit == null) return http.Response.fromStream(response);
    final length = response.contentLength;
    final encoding = response.headers['content-encoding'];
    // For compressed HTTP bodies the declared size may differ from the bytes we read.
    if (length != null &&
        length > limit &&
        (encoding == null || encoding.toLowerCase() == 'identity')) {
      await response.stream.listen(null).cancel();
      throw const AiAssistantException(AiAssistantErrorKind.invalidResponse);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      token?.throwIfCancelled();
      if (bytes.length + chunk.length > limit) {
        throw const AiAssistantException(AiAssistantErrorKind.invalidResponse);
      }
      bytes.add(chunk);
    }
    return http.Response.bytes(bytes.takeBytes(), response.statusCode);
  }

  String? _extractFirstChoiceContent(List<int> responseBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(responseBytes));
      if (decoded is! Map) {
        return null;
      }
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) {
        return null;
      }
      final first = choices.first;
      if (first is! Map) {
        return null;
      }
      if (first['finish_reason'] == 'length') return null;
      final message = first['message'];
      if (message is! Map) {
        return null;
      }
      final content = message['content'];
      if (content is String && content.trim().isNotEmpty) {
        return content.trim();
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}
