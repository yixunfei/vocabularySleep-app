import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vocabulary_sleep_app/src/repositories/settings_store_repository.dart';
import 'package:vocabulary_sleep_app/src/services/secure_key_value_store.dart';
import 'package:vocabulary_sleep_app/src/services/settings_service.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_study_controller.dart';

class ClosingAiTestClient extends MockClient {
  ClosingAiTestClient(super.fn, void Function() onClose) : _onClose = onClose;

  void Function()? _onClose;

  @override
  void close() {
    final onClose = _onClose;
    _onClose = null;
    super.close();
    onClose?.call();
  }
}

class AiMemorySettings implements SettingsStoreRepository {
  final values = <String, String>{};
  @override
  String? getSetting(String key) => values[key];
  @override
  void setSetting(String key, String value) {
    values[key] = value;
  }
}

class AiMemorySecrets implements SecureKeyValueStore {
  String? value;
  bool fail = false;
  @override
  Future<String?> read(String key) async {
    if (fail) throw StateError('secret store');
    return value;
  }

  @override
  Future<void> write(String key, String? value) async {
    if (fail) throw StateError('secret store');
    this.value = value;
  }
}

class AiStudyHarness {
  AiStudyHarness({
    http.Client Function()? clientFactory,
    DateTime Function()? now,
  }) {
    settings = SettingsService.fromRepository(
      store,
      secureKeyValueStore: secrets,
    );
    controller = AiStudyController(
      settings: settings,
      secureStore: secrets,
      clientFactory: clientFactory,
      now: now,
    );
  }
  final store = AiMemorySettings();
  final secrets = AiMemorySecrets();
  late final SettingsService settings;
  late final AiStudyController controller;
  Future<void> enable() => controller.save(
    enabled: true,
    endpoint: 'https://provider.test/v1/chat/completions',
    model: 'test-model',
    apiKey: 'fake-key',
  );
}
