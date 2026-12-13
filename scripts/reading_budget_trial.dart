import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:vocabulary_sleep_app/src/models/study_sense_snapshot.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_models.dart';
import 'package:vocabulary_sleep_app/src/services/ai/ai_assistant_service.dart';
import 'package:vocabulary_sleep_app/src/services/ai/openai_compatible_provider.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_generation.dart';

part 'reading_budget_trial_samples.dart';

const readingTrialBudgets = [800, 1600];
const readingTrialReportFormat = 'reading.budget-comparison.v1';

typedef ReadingTrialSample = ({String id, ReadingGeneration generation});
typedef ReadingTrialRates = ({
  double inputUsdPerMillion,
  double outputUsdPerMillion,
});
typedef _Attempt = ({
  String sample,
  int budget,
  double elapsedMs,
  String outcome,
  int? httpStatus,
  String? finishReason,
  ({int input, int output})? usage,
  double? estimatedUsd,
  Object? passage,
  int? coveredTargets,
});

Future<void> main(List<String> args) async {
  final hasEvidenceRoot = args.length == 3 && args[1] == '--evidence-root';
  if (args.isEmpty ||
      args.first != '--live' ||
      (args.length != 1 && !hasEvidenceRoot)) {
    stdout.writeln(
      'Usage: dart run scripts/reading_budget_trial.dart --live '
      '[--evidence-root DIRECTORY]',
    );
    stdout.writeln(
      'Set READING_TRIAL_ENDPOINT, READING_TRIAL_MODEL and '
      'READING_TRIAL_API_KEY. Pricing is optional.',
    );
    exitCode = 64;
    return;
  }
  final env = Platform.environment;
  final uri = Uri.tryParse(env['READING_TRIAL_ENDPOINT'] ?? '');
  final model = env['READING_TRIAL_MODEL']?.trim();
  final key = env['READING_TRIAL_API_KEY']?.trim();
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      model == null ||
      model.isEmpty ||
      key == null ||
      key.isEmpty) {
    stderr.writeln('Configure an HTTPS trial endpoint, model and API key.');
    exitCode = 64;
    return;
  }
  final input = env['READING_TRIAL_INPUT_USD_PER_MILLION'];
  final output = env['READING_TRIAL_OUTPUT_USD_PER_MILLION'];
  final inputRate = double.tryParse(input ?? '');
  final outputRate = double.tryParse(output ?? '');
  ReadingTrialRates? rates;
  if (input != null || output != null) {
    if (inputRate == null ||
        !inputRate.isFinite ||
        inputRate < 0 ||
        outputRate == null ||
        !outputRate.isFinite ||
        outputRate < 0) {
      stderr.writeln('Supply both nonnegative USD per million token rates.');
      exitCode = 64;
      return;
    }
    rates = (inputUsdPerMillion: inputRate, outputUsdPerMillion: outputRate);
  }
  final root = hasEvidenceRoot ? Directory(args[2]) : Directory.systemTemp;
  try {
    final directory = root.absolute.createTempSync('reading-budget-');
    stderr.writeln('Trial evidence: ${directory.path}');
    final report = await compareReadingBudgets(
      samples: readingTrialSamples(),
      endpoint: uri.toString(),
      model: model,
      apiKey: key,
      rates: rates,
      evidenceDirectory: directory,
      waitBetweenRequests: () =>
          Future<void>.delayed(const Duration(seconds: 11)),
    );
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } on FileSystemException {
    stderr.writeln('Unable to write trial evidence. Sampling stopped.');
    exitCode = 74;
  }
}

Future<Map<String, Object?>> compareReadingBudgets({
  required List<ReadingTrialSample> samples,
  required String endpoint,
  required String model,
  required String apiKey,
  http.Client Function()? clientFactory,
  Duration? requestTimeout,
  ReadingTrialRates? rates,
  Directory? evidenceDirectory,
  Future<void> Function()? waitBetweenRequests,
}) async {
  if (samples.isEmpty ||
      samples.any((sample) => sample.id.isEmpty) ||
      samples.map((item) => item.id).toSet().length != samples.length) {
    throw ArgumentError('Sample IDs must be nonempty and distinct');
  }
  final connect = clientFactory ?? http.Client.new;
  final metadata = {
    'model': model,
    'pricingUsdPerMillion': rates == null
        ? null
        : {
            'input': rates.inputUsdPerMillion,
            'output': rates.outputUsdPerMillion,
          },
    'sampleInputs': {
      for (final sample in samples) sample.id: sample.generation.payload,
    },
  };
  final schedule = [
    for (final (index, sample) in samples.indexed)
      for (final budget
          in index.isEven ? readingTrialBudgets : readingTrialBudgets.reversed)
        (sample: sample, budget: budget),
  ];
  final evidence = evidenceDirectory == null
      ? null
      : _TrialEvidence(evidenceDirectory);
  evidence?.write('run.json', {
    'format': 'reading.budget-run.v1',
    ...metadata,
    'createdAtUtc': DateTime.now().toUtc().toIso8601String(),
    'schedule': [
      for (final (index, entry) in schedule.indexed)
        {
          'attempt': index + 1,
          'sample': entry.sample.id,
          'budget': entry.budget,
        },
    ],
  });
  final attempts = <_Attempt>[];
  for (final (index, entry) in schedule.indexed) {
    if (index > 0) await waitBetweenRequests?.call();
    final stem = (index + 1).toString().padLeft(2, '0');
    evidence?.write('$stem-started.json', {
      'sample': entry.sample.id,
      'budget': entry.budget,
      'startedAtUtc': DateTime.now().toUtc().toIso8601String(),
    });
    final row = await _sampleBudget(
      entry.sample,
      entry.budget,
      endpoint: endpoint,
      model: model,
      apiKey: apiKey,
      connect: connect,
      requestTimeout: requestTimeout,
      rates: rates,
    );
    evidence?.write('$stem-result.json', {
      ..._attemptJson(row),
      'finishedAtUtc': DateTime.now().toUtc().toIso8601String(),
    });
    attempts.add(row);
  }
  final report = {
    'format': readingTrialReportFormat,
    ...metadata,
    'summary': {
      for (final budget in readingTrialBudgets)
        '$budget': _summarize(
          attempts.where((row) => row.budget == budget).toList(),
        ),
    },
    'attempts': attempts.map(_attemptJson).toList(),
  };
  evidence?.write('comparison.json', report);
  return report;
}

Future<_Attempt> _sampleBudget(
  ReadingTrialSample sample,
  int budget, {
  required String endpoint,
  required String model,
  required String apiKey,
  required http.Client Function() connect,
  required Duration? requestTimeout,
  required ReadingTrialRates? rates,
}) async {
  final request = sample.generation.request(maxTokens: budget);
  final client = connect();
  final reader = _ResponseObserver(client, request.responseByteLimit!);
  final provider = OpenAiCompatibleProvider(
    endpoint: endpoint,
    model: model,
    apiKeyReader: () async => apiKey,
    enabledReader: () async => true,
    httpClient: reader,
  );
  final gateway = requestTimeout == null
      ? AiAssistantService(primaryProvider: provider)
      : AiAssistantService(primaryProvider: provider, timeout: requestTimeout);
  final watch = Stopwatch();
  String outcome;
  int? coveredTargets;
  Object? passage;
  try {
    await provider.refreshAvailability();
    watch.start();
    final reply = await gateway.complete(request);
    watch.stop();
    final material = sample.generation.decode(reply.text);
    coveredTargets = material.coveredTargets.length;
    passage = jsonDecode(reply.text);
    outcome = 'decoded';
  } on AiAssistantException catch (error) {
    outcome = reader.finishReason == 'length' ? 'truncated' : error.kind.name;
  } on FormatException {
    outcome = 'invalidPassage';
  } finally {
    watch.stop();
    // A gateway timeout stops waiting before the response stream is closed.
    client.close();
  }
  final usage = reader.usage;
  return (
    sample: sample.id,
    budget: budget,
    elapsedMs: watch.elapsedMicroseconds / 1000,
    outcome: outcome,
    httpStatus: reader.statusCode,
    finishReason: reader.finishReason,
    usage: usage,
    estimatedUsd: usage == null || rates == null
        ? null
        : (usage.input * rates.inputUsdPerMillion +
                  usage.output * rates.outputUsdPerMillion) /
              1000000,
    passage: passage,
    coveredTargets: coveredTargets,
  );
}

Map<String, Object?> _attemptJson(_Attempt row) => {
  'sample': row.sample,
  'budget': row.budget,
  'elapsedMs': row.elapsedMs,
  'outcome': row.outcome,
  'httpStatus': row.httpStatus,
  'finishReason': row.finishReason,
  'usage': row.usage == null
      ? null
      : {'input': row.usage!.input, 'output': row.usage!.output},
  'estimatedUsd': row.estimatedUsd,
  'coveredTargets': row.coveredTargets,
  'passage': row.passage,
};

class _TrialEvidence {
  _TrialEvidence(this.directory);

  final Directory directory;

  void write(String name, Map<String, Object?> contents) {
    final target = path.join(directory.path, name);
    final pending = File('$target.tmp')..createSync(exclusive: true);
    if (FileSystemEntity.typeSync(target, followLinks: false) !=
        FileSystemEntityType.notFound) {
      pending.deleteSync();
      throw FileSystemException('Trial evidence already exists', target);
    }
    pending.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(contents)}\n',
      flush: true,
    );
    // Publish only complete JSON. A killed writer can leave an ignored .tmp.
    pending.renameSync(target);
  }
}

Map<String, Object?> _summarize(List<_Attempt> rows) {
  final known = rows
      .where((row) => row.finishReason != null && row.finishReason != 'other')
      .length;
  final truncated = rows.where((row) => row.outcome == 'truncated').length;
  final decoded = rows.where((row) => row.outcome == 'decoded').toList();
  final usageReports = rows.where((row) => row.usage != null).length;
  return {
    'attempts': rows.length,
    'decodedPassages': decoded.length,
    'truncated': truncated,
    'knownFinishReasons': known,
    'truncationRateAmongKnown': known == 0 ? null : truncated / known,
    'latencyMs': _latency(rows),
    'decodedLatencyMs': _latency(decoded),
    'usageReports': usageReports,
    'completeEstimatedUsd': rows.every((row) => row.estimatedUsd != null)
        ? rows.fold<double>(0, (sum, row) => sum + row.estimatedUsd!)
        : null,
  };
}

Map<String, double>? _latency(List<_Attempt> rows) {
  if (rows.isEmpty) return null;
  final times = rows.map((row) => row.elapsedMs).toList()..sort();
  return {
    'p50': times[(times.length * 0.5).ceil() - 1],
    'p95': times[(times.length * 0.95).ceil() - 1],
  };
}

/// Observes only the envelope the production provider already consumes.
class _ResponseObserver extends http.BaseClient {
  _ResponseObserver(this._client, this._limit);

  final http.Client _client;
  final int _limit;
  int? statusCode;
  String? finishReason;
  ({int input, int output})? usage;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final reply = await _client.send(request);
    statusCode = reply.statusCode;
    return http.StreamedResponse(
      _observe(reply.stream),
      reply.statusCode,
      headers: reply.headers,
      contentLength: reply.contentLength,
      request: reply.request,
    );
  }

  Stream<List<int>> _observe(Stream<List<int>> chunks) async* {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in chunks) {
      if (bytes.length + chunk.length > _limit) {
        yield chunk;
        return;
      }
      bytes.add(chunk);
      yield chunk;
    }
    try {
      final envelope = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (envelope case {
        'choices': [{'finish_reason': final String reason}, ...],
      }) {
        finishReason = switch (reason) {
          'stop' ||
          'length' ||
          'content_filter' ||
          'tool_calls' ||
          'function_call' => reason,
          _ => 'other',
        };
      }
      if (envelope case {
        'usage': {
          'prompt_tokens': final int input,
          'completion_tokens': final int output,
        },
      } when input >= 0 && output >= 0) {
        usage = (input: input, output: output);
      }
    } on FormatException {
      // Invalid envelopes remain unknown. The production adapter classifies the request.
    }
  }
}
