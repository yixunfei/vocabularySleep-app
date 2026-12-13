import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../models/lexicon_application_backup_v2.dart';
import '../models/lexicon_wordbook_export_v2.dart';
import 'database_service_native.dart';
import 'lexicon_frozen_media_v2.dart';

final class LexiconPackageDirectorySelection {
  const LexiconPackageDirectorySelection._(
    this.path,
    this.name, [
    this._token,
    this._hasFrozenMedia = false,
  ]);

  static const _channel = MethodChannel(
    'vocabulary_sleep/lexicon_package_directory',
  );

  final String path;
  final String? name;
  final String? _token;
  final bool _hasFrozenMedia;

  static Future<LexiconPackageDirectorySelection?> pick(String title) =>
      _pick(title, 'pick');

  static Future<LexiconPackageDirectorySelection?> pickBackup(String title) =>
      _pick(title, 'pickBackup');

  static Future<LexiconPackageDirectorySelection?> pickCollection(
    String title,
  ) => _pick(title, 'pickCollection');

  static Future<LexiconPackageDirectorySelection?> pickBackupDestination(
    String title,
  ) => _pick(title, 'pickBackupDestination');

  static Future<LexiconPackageDirectorySelection?> _pick(
    String title,
    String method,
  ) async {
    if (Platform.isAndroid) {
      final staged = await _channel.invokeMapMethod<String, String?>(method);
      if (staged == null) return null;
      return LexiconPackageDirectorySelection._(
        staged['path']!,
        staged['name'],
        staged['token']!,
        staged['frozen'] == '1',
      );
    }
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: title,
      lockParentWindow: true,
    );
    return path == null
        ? null
        : LexiconPackageDirectorySelection._(path, p.basename(path));
  }

  Future<void> stageBackupMedia() async {
    if (!_hasFrozenMedia) return;
    final database = p.join(path, 'application.sqlite');
    final files = await Isolate.run(() {
      final db = sqlite3.open(database, mode: OpenMode.readOnly);
      try {
        db.execute('PRAGMA trusted_schema=OFF');
        assertIsolatedApplicationConnection(db);
        return {
          for (final row in lexiconFrozenMediaInventoryV2(db))
            row['sha256'] as String: row['bytes'] as int,
        };
      } finally {
        db.dispose();
      }
    });
    await _channel.invokeMethod<void>('copyBackupMedia', {
      'token': _token,
      'files': files,
    });
  }

  Future<String> publishBackup(LexiconApplicationBackupV2 backup) async {
    return _publish(backup.directory, 'publishBackup');
  }

  Future<String> publishCollection(LexiconWordbookExportV2 export) =>
      _publish(export.directory, 'publishCollection');

  Future<String> _publish(String directory, String method) async {
    final token = _token;
    if (token == null) return directory;
    final result = await _channel.invokeMethod<String>(method, {
      'token': token,
      'name': p.basename(directory),
    });
    if (result == null) throw StateError('Backup publication returned no name');
    return result;
  }

  Future<void> release() async {
    final token = _token;
    if (token != null) await _channel.invokeMethod<void>('release', token);
  }
}
