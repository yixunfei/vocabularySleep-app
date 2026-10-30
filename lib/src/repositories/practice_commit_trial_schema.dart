/// 仅供显式测试库试验；不属于 AppDatabaseService 启动迁移。
const practiceCommitTrialSchema = '''
CREATE TABLE IF NOT EXISTS trial_sessions (
  session_id TEXT PRIMARY KEY,
  total INTEGER NOT NULL,
  cursor INTEGER NOT NULL DEFAULT 0,
  remembered INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS trial_queue (
  session_id TEXT NOT NULL,
  question_index INTEGER NOT NULL,
  word_id INTEGER,
  PRIMARY KEY(session_id, question_index)
);
CREATE TABLE IF NOT EXISTS trial_answers (
  session_id TEXT NOT NULL,
  question_index INTEGER NOT NULL,
  payload TEXT NOT NULL,
  PRIMARY KEY(session_id, question_index)
);
CREATE TABLE IF NOT EXISTS trial_progress (
  word_id INTEGER PRIMARY KEY,
  revision INTEGER NOT NULL,
  payload TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS trial_events (
  session_id TEXT NOT NULL,
  question_index INTEGER NOT NULL,
  word_id INTEGER NOT NULL,
  payload TEXT NOT NULL,
  PRIMARY KEY(session_id, question_index)
);
CREATE TABLE IF NOT EXISTS trial_counts (
  date_key TEXT PRIMARY KEY,
  reviewed INTEGER NOT NULL,
  remembered INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS trial_history (
  session_id TEXT PRIMARY KEY,
  total INTEGER NOT NULL,
  remembered INTEGER NOT NULL
);
''';
