-- Site users (pbkdf2 hashes), the game's sign-in tokens (sha256 of the token) and per-day usage counts.
CREATE TABLE users (
  name TEXT PRIMARY KEY,
  hash TEXT NOT NULL,
  admin INTEGER NOT NULL DEFAULT 0,
  blocked INTEGER NOT NULL DEFAULT 0,
  portraits_per_day INTEGER NOT NULL DEFAULT 10,
  figures_per_day INTEGER NOT NULL DEFAULT 2,
  created TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE app_tokens (
  id TEXT PRIMARY KEY,
  user TEXT NOT NULL REFERENCES users(name) ON DELETE CASCADE,
  label TEXT NOT NULL DEFAULT '',
  created TEXT NOT NULL DEFAULT (datetime('now')),
  last_used TEXT,
  revoked INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX app_tokens_user ON app_tokens(user);
CREATE TABLE usage (
  user TEXT NOT NULL,
  day TEXT NOT NULL,
  kind TEXT NOT NULL,
  count INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user, day, kind)
);
