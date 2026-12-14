CREATE TABLE IF NOT EXISTS active_counts (
  -- Aggregate-only integer buckets:
  -- 'd' = UTC day DAU, 'w' = ISO-8601 UTC week WAU, 'm' = UTC month MAU,
  -- 'new_m' = monthly-new devices by UTC day,
  -- 'dl_ipa' = daily public GitHub IPA download total snapshot, 'debug' = isolated debug pings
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
