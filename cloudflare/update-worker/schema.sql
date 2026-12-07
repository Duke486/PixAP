CREATE TABLE IF NOT EXISTS active_counts (
  -- 'd' = UTC day (YYYY-MM-DD), 'w' = ISO-8601 UTC week (YYYY-Www), 'm' = UTC month (YYYY-MM)
  period_type TEXT NOT NULL,
  period_key  TEXT NOT NULL,
  count       INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (period_type, period_key)
);

-- Caches the latest public GitHub release metadata to avoid rate limits and serve fast responses.
CREATE TABLE IF NOT EXISTS release_cache (
  cache_key   TEXT PRIMARY KEY,
  payload     TEXT NOT NULL,
  etag        TEXT NOT NULL,
  fetched_at  INTEGER NOT NULL
);
