import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vocabulary_sleep_app/src/models/lexicon_entry_v2.dart';
import 'package:vocabulary_sleep_app/src/models/lexicon_revision_v2.dart';
import 'package:vocabulary_sleep_app/src/services/lexicon_wordbook_export_v2.dart';

/// Opt-in read-only probe, outside the default test/ suite. Never discovers a
/// production path. The exporter independently requires an isolation marker.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  final database = env['LEXICON_EXPORT_PROBE_DATABASE'];
  final content = env['LEXICON_EXPORT_PROBE_CONTENT'];
  final output = env['LEXICON_EXPORT_PROBE_OUTPUT'];
  final bookId = int.tryParse(env['LEXICON_EXPORT_PROBE_BOOK'] ?? '');
  test(
    'export explicit isolated real content and verify every record',
    () async {
      final before = (await sha256.bind(File(database!).openRead()).first)
          .toString();
      final watch = Stopwatch()..start();
      final result = await runLexiconWordbookExportV2(
        database,
        content!,
        bookId!,
        output!,
      );
      watch.stop();
      var rows = 0;
      final studies = <String>{};
      var overlays = 0;
      await for (final line in File(
        p.join(result.directory, 'items.jsonl'),
      ).openRead().transform(utf8.decoder).transform(const LineSplitter())) {
        final row = jsonDecode(line) as Map;
        final entry = LexiconEntryV2.fromJson(
          Map<String, Object?>.from(row['entry'] as Map),
        );
        expect(entry.revision, lexiconContentRevisionV2(entry.data));
        expect(studies.add(row['study']['study_id'] as String), isTrue);
        if (row['overlay'] == null) {
          expect(row['entry'], row['upstream']);
        } else {
          overlays++;
        }
        rows++;
      }
      expect(rows, result.itemCount);
      final after = (await sha256.bind(File(database).openRead()).first)
          .toString();
      expect(after, before);
      final payload = File(p.join(result.directory, 'items.jsonl'));
      expect(
        (await sha256.bind(payload.openRead()).first).toString(),
        result.payloadSha256,
      );
      final evidence = {
        'database': database,
        'bookId': bookId,
        'artifact': result.directory,
        'items': rows,
        'uniqueStudies': studies.length,
        'overlays': overlays,
        'payloadBytes': result.payloadBytes,
        'payloadSha256': result.payloadSha256,
        'databaseSha256Before': before,
        'databaseSha256After': after,
        'exportMilliseconds': watch.elapsedMilliseconds,
        'scope':
            'Isolated content export only; not device UI, full backup or 50k performance',
      };
      final path = p.join(
        output,
        '${p.basename(result.directory)}.evidence.json',
      );
      await File(path).writeAsString(
        const JsonEncoder.withIndent('  ').convert(evidence),
        flush: true,
      );
      // Compact location only; the user content remains in the local artifact.
      stdout.writeln('Export evidence: $path');
    },
    skip:
        database == null || content == null || output == null || bookId == null,
  );
}
