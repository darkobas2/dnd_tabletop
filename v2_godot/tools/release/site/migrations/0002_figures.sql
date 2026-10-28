-- 3D figures made on the DM's GPU server: the game queues a token, the runner (a user with runner = 1) takes it,
-- reports its stage and uploads the rigged figure. Files in R2: figures/in/<id>.png, figures/out/<id>.glb.
ALTER TABLE users ADD COLUMN runner INTEGER NOT NULL DEFAULT 0;
CREATE TABLE figure_jobs (
  id TEXT PRIMARY KEY,
  user TEXT NOT NULL REFERENCES users(name) ON DELETE CASCADE,
  name TEXT NOT NULL DEFAULT '',
  day TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'queued',
  stage TEXT NOT NULL DEFAULT '',
  progress REAL NOT NULL DEFAULT 0,
  message TEXT NOT NULL DEFAULT '',
  created TEXT NOT NULL DEFAULT (datetime('now')),
  heartbeat TEXT,
  finished TEXT
);
CREATE INDEX figure_jobs_queue ON figure_jobs(status, created);
CREATE INDEX figure_jobs_user ON figure_jobs(user);
