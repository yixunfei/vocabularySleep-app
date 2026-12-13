/// AI 辅助接口的数据模型：能力枚举、请求/响应、错误、隐私级别与缓存键。
///
/// [风险] 本文件只承载纯数据定义，不依赖网络库与具体 provider。
/// 上下文模型刻意只包含当前词/当前题/用户主动选择的摘要，
/// 不提供整本词库或批量学习记录的字段，防止未来 provider 误传敏感数据。
library;

import 'dart:convert';

/// AI 可承担的能力类别。
enum AiCapability {
  /// 针对单个错词/弱因的讲解。
  explainMistake,

  /// 围绕当前词生成例句。
  generateExamples,

  /// 基于当前范围的智能出题建议。
  suggestQuestions,

  /// 会话/阶段学习总结。
  summarizeSession,

  /// Generate a structured passage from explicitly selected senses.
  reading,
  wordUsage,
  sentenceReview,

  /// 用户主动发起的自由问答。
  freeChat,
}

/// 上下文发送到 provider 前的隐私级别。
enum AiPrivacyLevel {
  /// 完全本地：不离开设备（本地模板 provider）。
  localOnly,

  /// 允许发送最小上下文（当前词、当前题、弱因），不含用户标识。
  minimalContext,

  /// 用户显式授权的扩展上下文（含用户主动选择的统计摘要）。
  userConsented,
}

/// 错误类别：调用方据此决定降级或提示。
enum AiAssistantErrorKind {
  rateLimited,

  /// AI 功能被关闭或无可用 provider。
  unavailable,

  /// 缺少凭据（api key slot 为空）。
  missingCredentials,

  /// 请求被取消。
  cancelled,

  /// 请求超时。
  timeout,

  /// 离线或网络不可达。
  offline,

  /// provider 返回错误。
  providerFailure,

  /// 响应无法解析。
  invalidResponse,

  /// 用户确认后，在线连接配置发生变更。
  connectionChanged,
}

class AiAssistantException implements Exception {
  const AiAssistantException(this.kind, [this.message]);

  final AiAssistantErrorKind kind;
  final String? message;

  @override
  String toString() =>
      'AiAssistantException($kind${message == null ? '' : ': $message'})';
}

/// 传给 provider 的最小学习上下文。
///
/// 所有字段都是可选的；调用方只填充用户主动触发场景所需的最小集合。
class AiAssistantContext {
  const AiAssistantContext({
    this.currentWord,
    this.currentMeaning,
    this.currentQuestion,
    this.weakReasonIds = const <String>[],
    this.sessionSummary,
    this.privacyLevel = AiPrivacyLevel.localOnly,
  });

  /// 当前词面（不含词库内其他词条）。
  final String? currentWord;

  /// 当前词的主释义。
  final String? currentMeaning;

  /// 当前题目文本（如有）。
  final String? currentQuestion;

  /// 弱因标签 id（如 recall/meaning/pronunciation/spelling）。
  final List<String> weakReasonIds;

  /// 用户主动选择共享的统计摘要（不含逐条记录）。
  final String? sessionSummary;

  final AiPrivacyLevel privacyLevel;

  /// 缓存键所需的稳定摘要：只包含影响响应内容的字段。
  String cacheScope() {
    return <String>[
      currentWord ?? '',
      currentMeaning ?? '',
      currentQuestion ?? '',
      jsonEncode(weakReasonIds),
      sessionSummary ?? '',
    ].map(jsonEncode).join('|');
  }
}

class AiAssistantRequest {
  const AiAssistantRequest({
    required this.capability,
    required this.prompt,
    this.context = const AiAssistantContext(),
    this.maxTokens,
    this.responseByteLimit,
    this.acceptsResponse,
  });

  final AiCapability capability;

  /// 已按最小必要原则裁剪后的完整 prompt 文本。
  final String prompt;

  final AiAssistantContext context;

  /// provider 侧的生成长度上限（可选）。
  final int? maxTokens;
  final int? responseByteLimit;
  final bool Function(String)? acceptsResponse;

  /// 缓存键：能力 + prompt 摘要 + 上下文摘要 + 隐私级别。
  String cacheKey() {
    return <String>[
      capability.name,
      prompt,
      context.cacheScope(),
      context.privacyLevel.name,
      maxTokens?.toString() ?? '',
    ].map(jsonEncode).join('|');
  }
}

class AiAssistantResponse {
  const AiAssistantResponse({
    required this.text,
    required this.fromCache,
    required this.providerId,
    this.modelId,
    this.localTextKey,
    this.localParams = const {},
  });

  final String text;

  /// 是否来自实际响应缓存；本地建议由 localTextKey 独立识别。
  final bool fromCache;

  /// 产生响应的 provider 标识（noop/local_template/...）。
  final String providerId;

  /// 模型标识（本地 provider 可为 null）。
  final String? modelId;
  final String? localTextKey;
  final Map<String, Object?> localParams;
}
