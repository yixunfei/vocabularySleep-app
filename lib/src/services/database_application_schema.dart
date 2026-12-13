import 'package:sqlite3/sqlite3.dart';

void createApplicationSchema(Database db) {
  db.execute('''
    CREATE TABLE IF NOT EXISTS wordbooks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      path TEXT UNIQUE,
      word_count INTEGER DEFAULT 0,
      schema_version TEXT,
      metadata_json TEXT,
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS words (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      wordbook_id INTEGER NOT NULL,
      entry_uid TEXT,
      word TEXT NOT NULL,
      meaning TEXT,
      primary_gloss TEXT,
      search_word TEXT NOT NULL,
      search_meaning TEXT,
      search_details TEXT,
      search_word_compact TEXT NOT NULL,
      search_details_compact TEXT,
      schema_version TEXT,
      source_payload_json TEXT,
      sort_index INTEGER DEFAULT 0,
      extension_json TEXT,
      entry_json TEXT,
      FOREIGN KEY (wordbook_id) REFERENCES wordbooks(id) ON DELETE CASCADE
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS word_fields (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      word_id INTEGER NOT NULL,
      field_key TEXT NOT NULL,
      field_label TEXT NOT NULL,
      field_value_json TEXT NOT NULL,
      style_json TEXT,
      sort_order INTEGER DEFAULT 0,
      FOREIGN KEY (word_id) REFERENCES words(id) ON DELETE CASCADE
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS word_field_styles (
      word_field_id INTEGER PRIMARY KEY,
      background_hex TEXT,
      border_hex TEXT,
      text_hex TEXT,
      accent_hex TEXT,
      FOREIGN KEY (word_field_id) REFERENCES word_fields(id) ON DELETE CASCADE
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS word_field_tags (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      word_field_id INTEGER NOT NULL,
      tag TEXT NOT NULL,
      sort_order INTEGER DEFAULT 0,
      FOREIGN KEY (word_field_id) REFERENCES word_fields(id) ON DELETE CASCADE
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS word_field_media (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      word_field_id INTEGER NOT NULL,
      media_type TEXT NOT NULL,
      media_source TEXT NOT NULL,
      media_label TEXT,
      mime_type TEXT,
      sort_order INTEGER DEFAULT 0,
      FOREIGN KEY (word_field_id) REFERENCES word_fields(id) ON DELETE CASCADE
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS user_marks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      word_id INTEGER NOT NULL,
      type TEXT NOT NULL CHECK(type IN ('new', 'important', 'mastered')),
      note TEXT,
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (word_id) REFERENCES words(id) ON DELETE CASCADE,
      UNIQUE(word_id, type)
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS progress (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      word_id INTEGER NOT NULL,
      times_played INTEGER DEFAULT 0,
      times_correct INTEGER DEFAULT 0,
      last_played DATETIME,
      familiarity REAL DEFAULT 0,
      ease_factor REAL DEFAULT 2.5,
      interval_days INTEGER DEFAULT 0,
      next_review DATETIME,
      consecutive_correct INTEGER DEFAULT 0,
      memory_state TEXT DEFAULT 'new',
      FOREIGN KEY (word_id) REFERENCES words(id) ON DELETE CASCADE,
      UNIQUE(word_id)
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS word_memory_events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      word_id INTEGER NOT NULL,
      event_kind TEXT NOT NULL,
      quality INTEGER DEFAULT 0,
      weak_reasons_json TEXT,
      session_title TEXT,
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (word_id) REFERENCES words(id) ON DELETE CASCADE
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS todos (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      content TEXT NOT NULL,
      completed INTEGER DEFAULT 0,
      deferred INTEGER DEFAULT 0,
      priority INTEGER DEFAULT 0,
      category TEXT,
      note TEXT,
      color TEXT,
      sort_order INTEGER DEFAULT 0,
      due_at DATETIME,
      alarm_enabled INTEGER DEFAULT 0,
      sync_to_system_calendar INTEGER DEFAULT 1,
      system_calendar_notification_enabled INTEGER DEFAULT 1,
      system_calendar_notification_minutes_before INTEGER DEFAULT 0,
      system_calendar_alarm_enabled INTEGER DEFAULT 0,
      system_calendar_alarm_minutes_before INTEGER DEFAULT 10,
      created_at DATETIME,
      completed_at DATETIME
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS notes (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      content TEXT,
      color TEXT,
      sort_order INTEGER DEFAULT 0,
      created_at DATETIME,
      updated_at DATETIME
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS timer_records (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      start_time DATETIME NOT NULL,
      duration_minutes INTEGER DEFAULT 0,
      focus_duration_minutes INTEGER DEFAULT 0,
      break_duration_minutes INTEGER DEFAULT 0,
      rounds_completed INTEGER DEFAULT 0,
      focus_minutes INTEGER DEFAULT 25,
      break_minutes INTEGER DEFAULT 5,
      is_partial INTEGER DEFAULT 0
    );
  ''');

  db.execute('''
    CREATE TABLE IF NOT EXISTS downloaded_ambient_sounds (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      sound_id TEXT NOT NULL UNIQUE,
      remote_key TEXT NOT NULL,
      relative_path TEXT NOT NULL UNIQUE,
      category_key TEXT NOT NULL,
      name TEXT NOT NULL,
      file_path TEXT NOT NULL,
      downloaded_at DATETIME DEFAULT CURRENT_TIMESTAMP,
      last_accessed_at DATETIME DEFAULT CURRENT_TIMESTAMP
    );
  ''');

  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_wordbook ON words(wordbook_id);',
  );
  db.execute('CREATE INDEX IF NOT EXISTS idx_words_word ON words(word);');
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_search_word ON words(wordbook_id, search_word);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_search_meaning ON words(wordbook_id, search_meaning);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_search_details ON words(wordbook_id, search_details);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_search_word_compact ON words(wordbook_id, search_word_compact);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_search_details_compact ON words(wordbook_id, search_details_compact);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_entry_uid ON words(wordbook_id, entry_uid);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_words_sort_index ON words(wordbook_id, sort_index, id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_fields_word ON word_fields(word_id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_fields_word_sort ON word_fields(word_id, sort_order, id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_fields_key_label_word ON word_fields(field_key, field_label, word_id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_fields_key_sort ON word_fields(field_key, sort_order, word_id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_field_tags_field_sort ON word_field_tags(word_field_id, sort_order, id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_field_tags_tag ON word_field_tags(tag, word_field_id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_field_media_field_sort ON word_field_media(word_field_id, sort_order, id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_field_media_type_source ON word_field_media(media_type, media_source, word_field_id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_marks_word ON user_marks(word_id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_progress_word ON progress(word_id);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_memory_events_word_time ON word_memory_events(word_id, created_at DESC, id DESC);',
  );
  db.execute(
    'CREATE INDEX IF NOT EXISTS idx_word_memory_events_date_answer ON word_memory_events(created_at, word_id, event_kind);',
  );
}
