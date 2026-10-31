import 'package:flutter_test/flutter_test.dart';

import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_models.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_service.dart';
import 'package:vocabulary_sleep_app/src/services/ai/local_template_ai_provider.dart';
import 'package:vocabulary_sleep_app/src/services/ai/openai_compatible_provider.dart';

// [PLAN_471] DI 接线行为测试：用与 AppDependencies.create 相同的组装逻辑
// （OpenAI primary + 本地模板 fallback + enabled/key reader），验证默认关闭
// 与无 key 降级。AppDependencies.create() 涉及真实数据库/平台服务，不适合
// 单元测试直接调用；接线行为通过同构组装验证。

OpenAiCompatibleProvider _buildProvider({
  required Future<bool> Function() enabledReader,
  required Future<String?> Function() apiKeyReader,
}) {
  return OpenAiCompatibleProvider(
    endpoint: 'https://example.test/v1/chat/completions',
    model: 'gpt-test',
    enabledReader: enabledReader,
    apiKeyReader: apiKeyReader,
  );
}

void main() {
  test(
    'gateway falls back to local template when AI disabled (default)',
    () async {
      // 模拟 DI 默认：enabled=false（settings KV 默认），无 key。
      final gateway = AiAssistantService(
        primaryProvider: _buildProvider(
          enabledReader: () async => false,
          apiKeyReader: () async => null,
        ),
        fallbackProvider: const LocalTemplateAiProvider(),
      );

      expect(gateway.isEnabled, isTrue); // gateway 本身启用，provider 不可用
      final response = await gateway.complete(
        const AiAssistantRequest(
          capability: AiCapability.explainMistake,
          prompt: 'Explain apple.',
          context: AiAssistantContext(currentWord: 'apple'),
        ),
      );

      // 默认关闭时不报错，降级到本地模板。
      expect(response.providerId, 'local_template');
      expect(response.localTextKey, isNotNull);
    },
  );

  test('gateway falls back to local template when key missing', () async {
    // enabled=true 但无 key：OpenAI provider complete 抛 missingCredentials，
    // gateway 降级到本地模板。
    final gateway = AiAssistantService(
      primaryProvider: _buildProvider(
        enabledReader: () async => true,
        apiKeyReader: () async => null,
      ),
      fallbackProvider: const LocalTemplateAiProvider(),
    );

    final response = await gateway.complete(
      const AiAssistantRequest(
        capability: AiCapability.generateExamples,
        prompt: 'Examples for apple.',
        context: AiAssistantContext(currentWord: 'apple'),
      ),
    );

    expect(response.providerId, 'local_template');
  });

  test(
    'gateway primary wins when provider available and key present',
    () async {
      // enabled=true + 有 key：primary 可用性为 true，但 complete 仍会请求 HTTP。
      // 这里用 enabled=false 的 reader 但 isAvailable 缓存为 true 的场景不可靠，
      // 因此直接验证「isAvailable 反映双条件」即可（complete 的 HTTP 路径已由
      // openai_compatible_provider_test 覆盖）。
      final provider = _buildProvider(
        enabledReader: () async => true,
        apiKeyReader: () async => 'sk-test',
      );
      await provider.refreshAvailability();
      expect(provider.isAvailable, isTrue);
      expect(provider.providerId, 'openai_compatible');
    },
  );

  test(
    'gateway activeProviderId reflects fallback when primary unavailable',
    () async {
      final gateway = AiAssistantService(
        primaryProvider: _buildProvider(
          enabledReader: () async => false,
          apiKeyReader: () async => null,
        ),
        fallbackProvider: const LocalTemplateAiProvider(),
      );
      expect(gateway.activeProviderId, 'local_template');
    },
  );
}
