/**
 * PixAP Zero-ID Anonymous Update & Active User Counter Worker
 *
 * Privacy guarantees (fully auditable):
 * - NEVER reads, hashes, logs, or stores client IP, device ID, cookies, or User-Agent.
 * - Only parses `?f=` containing a subset of {'d', 'w', 'm'} (UTC day / ISO week / month).
 * - Only stores aggregate integer counters in D1 table `active_counts(period_type, period_key, count)`.
 */

import {
  extractDownloadSummaryFromGitHubReleases,
  handleStatsDashboard,
  persistDownloadSummary,
} from "./stats.js";

const GITHUB_REPO = "Duke486/PixAP";
const GITHUB_API_LATEST = `https://api.github.com/repos/${GITHUB_REPO}/releases/latest`;
const GITHUB_API_RELEASES = `https://api.github.com/repos/${GITHUB_REPO}/releases?per_page=15`;
const GITHUB_ATOM_URL = `https://github.com/${GITHUB_REPO}/releases.atom`;
const GITHUB_WEB_LATEST = `https://github.com/${GITHUB_REPO}/releases/latest`;
const RELEASE_NOTES_ASSET_NAME = "release-notes.json";
const MAX_LOCALIZED_NOTES_BYTES = 128 * 1024;
const MAX_RECENT_RELEASES = 6; // Latest + up to 5 prior stable releases
const CACHE_KEY = "latest_release_v3";
const CACHE_TTL_SECONDS = 300; // Refresh cached release metadata at most once every 5 minutes
const DEGRADED_CACHE_TTL_SECONDS = 30; // Short TTL when upstream degraded to tag-only payload without notes
const UPSTREAM_TIMEOUT_MS = 4000;
const LOCALIZED_NOTES_TIMEOUT_MS = 6000;
const REFRESH_FAILURE_BACKOFF_SECONDS = 30;

// Isolate-level memory cache & single-flight promise to prevent D1/upstream cache stampedes.
let memoryReleaseCache = null; // { payload: string, etag: string, fetchedAt: number, hasNotes: boolean }
let inFlightRefreshPromise = null;
let lastRefreshFailedAt = 0;

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (path === "/latest.json") {
      if (request.method !== "GET" && request.method !== "HEAD") {
        return jsonResponse({ error: "method_not_allowed" }, 405);
      }
      return handleLatest(request, url, env, ctx);
    }

    if (path === "/stats") {
      if (request.method !== "GET") {
        return jsonResponse({ error: "method_not_allowed" }, 405);
      }
      return handleStatsDashboard(request, url, env, {
        repo: GITHUB_REPO,
        cacheKey: CACHE_KEY,
        cacheTtlSeconds: CACHE_TTL_SECONDS,
        isAuthorizedStatsRequest,
        getUTCBucket,
        isPrereleaseTag,
        jsonResponse,
      });
    }

    if (path === "/" || path === "/health") {
      return jsonResponse({
        service: "pixap-update",
        endpoints: ["/latest.json"],
        privacy: "Zero-ID anonymous UTC period counters only; no IPs, device IDs, or personal data stored.",
        source: `https://github.com/${GITHUB_REPO}`,
      });
    }

    return jsonResponse({ error: "not_found" }, 404);
  },
};

// MARK: - /latest.json (Cached Release Metadata + Optional Zero-ID Counter)

async function handleLatest(request, url, env, ctx) {
  const hasPeriodParam = url.searchParams.has("f");
  const hasDebugParam = url.searchParams.has("debug");
  const isDebugRequested = request.method === "GET" && url.searchParams.get("debug") === "1";
  const shouldRecordDebug =
    isDebugRequested &&
    (shouldCountAnonymousRequest(request) || (await isAuthorizedStatsRequest(request, url, env)));
  const disableCache = hasPeriodParam || hasDebugParam;

  // Fetch release FIRST so 502 upstream failures never inflate D1 counters on client retries.
  const release = await getLatestReleaseCached(env, ctx);
  if (!release) {
    return jsonResponse({ error: "upstream_unavailable" }, 502, {
      "Cache-Control": "no-store",
    });
  }

  const etag = release.etag;
  const cacheControl =
    disableCache || !release.hasNotes ? "no-store" : `public, max-age=${CACHE_TTL_SECONDS}`;
  const ifNoneMatch = request.headers.get("If-None-Match");
  const isNotModified =
    !disableCache && release.hasNotes && Boolean(ifNoneMatch && stripWeakETag(ifNoneMatch) === stripWeakETag(etag));

  if (shouldRecordDebug && env.DB) {
    // Debug pings from the app's hidden debug menu increment an isolated counter only and never touch real DAU/WAU/MAU rows.
    await incrementDebugCount(env.DB);
  } else if (!hasDebugParam && request.method === "GET" && hasPeriodParam && env.DB && shouldCountAnonymousRequest(request)) {
    const periods = parsePeriodFlags(url.searchParams.get("f"));
    if (periods.size > 0) {
      const bucket = getUTCBucket(new Date());
      ctx.waitUntil(recordAnonymousMetrics(env.DB, periods, bucket));
    }
  }

  if (isNotModified) {
    return new Response(null, {
      status: 304,
      headers: {
        ETag: etag,
        "Cache-Control": cacheControl,
      },
    });
  }

  const responseHeaders = {
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": cacheControl,
  };
  if (release.hasNotes) {
    responseHeaders.ETag = etag;
  }

  return new Response(request.method === "HEAD" ? null : release.payload, {
    status: 200,
    headers: responseHeaders,
  });
}

function shouldCountAnonymousRequest(request) {
  const accept = (request.headers.get("Accept") || "").toLowerCase();
  if (!accept.includes("application/json")) return false;
  const secFetchSite = (request.headers.get("Sec-Fetch-Site") || "").toLowerCase();
  if (secFetchSite === "cross-site" || secFetchSite === "same-site") return false;
  const secFetchMode = (request.headers.get("Sec-Fetch-Mode") || "").toLowerCase();
  if (secFetchMode === "no-cors" || secFetchMode === "navigate") return false;
  const secFetchDest = (request.headers.get("Sec-Fetch-Dest") || "").toLowerCase();
  if (secFetchDest && secFetchDest !== "empty") return false;
  if (request.headers.get("Origin")) return false;
  return true;
}

// 用户决策：保留 ?token= 查询参数与 Authorization: Bearer 双方式鉴权，方便直接在浏览器通过书签打开统计面板。
async function isAuthorizedStatsRequest(request, url, env) {
  const expectedToken = env.STATS_TOKEN;
  if (typeof expectedToken !== "string" || !expectedToken) return false;
  const authHeader = request.headers.get("Authorization") || "";
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  const bearerToken = match ? match[1].trim() : "";
  const queryToken = (url.searchParams.get("token") || "").trim();
  const provided = bearerToken || queryToken;
  if (!provided) return false;
  return timingSafeEqualString(provided, expectedToken);
}

function parsePeriodFlags(raw) {
  const flags = new Set();
  if (!raw || typeof raw !== "string") return flags;
  // Strictly accept at most 3 unique whitelist characters: 'd', 'w', 'm'.
  for (const ch of raw.slice(0, 8)) {
    if (ch === "d" || ch === "w" || ch === "m") {
      flags.add(ch);
    }
  }
  return flags;
}

function getUTCBucket(now = new Date()) {
  const year = now.getUTCFullYear();
  const month = now.getUTCMonth() + 1;
  const day = now.getUTCDate();
  const pad2 = (n) => String(n).padStart(2, "0");

  // ISO-8601 week calculation in UTC (matches Swift Calendar(identifier: .iso8601) + UTC)
  const target = new Date(Date.UTC(year, now.getUTCMonth(), day));
  const dayNum = target.getUTCDay() || 7; // Mon=1 .. Sun=7
  target.setUTCDate(target.getUTCDate() + 4 - dayNum);
  const isoYear = target.getUTCFullYear();
  const yearStart = new Date(Date.UTC(isoYear, 0, 1));
  const isoWeek = Math.ceil(((target - yearStart) / 86400000 + 1) / 7);

  return {
    dayKey: `${year}-${pad2(month)}-${pad2(day)}`,
    weekKey: `${isoYear}-W${pad2(isoWeek)}`,
    monthKey: `${year}-${pad2(month)}`,
  };
}

async function recordAnonymousMetrics(db, periods, bucket) {
  try {
    const stmt = db.prepare(
      `INSERT INTO active_counts (period_type, period_key, count)
       VALUES (?1, ?2, 1)
       ON CONFLICT(period_type, period_key) DO UPDATE SET count = count + 1`
    );
    const batch = [];
    if (periods.has("d")) batch.push(stmt.bind("d", bucket.dayKey));
    if (periods.has("w")) batch.push(stmt.bind("w", bucket.weekKey));
    if (periods.has("m")) {
      batch.push(stmt.bind("m", bucket.monthKey));
      batch.push(stmt.bind("new_m", bucket.dayKey));
    }
    if (batch.length > 0) {
      await db.batch(batch);
    }
  } catch (err) {
    console.error("Failed to record anonymous aggregate counters:", err);
  }
}

async function incrementDebugCount(db) {
  try {
    await db
      .prepare(
        `INSERT INTO active_counts (period_type, period_key, count)
         VALUES ('debug', 'total', 1)
         ON CONFLICT(period_type, period_key) DO UPDATE SET count = count + 1`
      )
      .run();
  } catch (err) {
    console.error("Failed to increment debug counter:", err);
  }
}

// MARK: - Cached GitHub Release Mirror

function hasUsableReleaseNotes(releaseObj) {
  if (!releaseObj || typeof releaseObj !== "object") return false;
  if (typeof releaseObj.body === "string" && releaseObj.body.trim().length > 0) {
    return true;
  }
  const loc = releaseObj.localized_bodies;
  if (loc && typeof loc === "object" && !Array.isArray(loc)) {
    for (const value of Object.values(loc)) {
      if (typeof value === "string" && value.trim().length > 0) {
        return true;
      }
    }
  }
  return false;
}

function inspectPayloadMeta(payloadStr) {
  try {
    const obj = JSON.parse(payloadStr);
    return {
      tagName: typeof obj?.tag_name === "string" ? obj.tag_name.trim() : "",
      hasNotes: hasUsableReleaseNotes(obj),
    };
  } catch {
    return { tagName: "", hasNotes: false };
  }
}

async function getLatestReleaseCached(env, ctx) {
  const nowSec = Math.floor(Date.now() / 1000);

  // 1) Fast path: Isolate memory cache
  if (memoryReleaseCache) {
    const age = nowSec - memoryReleaseCache.fetchedAt;
    const ttl = memoryReleaseCache.hasNotes ? CACHE_TTL_SECONDS : DEGRADED_CACHE_TTL_SECONDS;
    if (age < ttl) {
      return {
        payload: memoryReleaseCache.payload,
        etag: memoryReleaseCache.etag,
        hasNotes: memoryReleaseCache.hasNotes,
      };
    }
    if (memoryReleaseCache.hasNotes && age < CACHE_TTL_SECONDS * 12) {
      ctx.waitUntil(refreshReleaseCacheSingleFlight(env));
      return {
        payload: memoryReleaseCache.payload,
        etag: memoryReleaseCache.etag,
        hasNotes: true,
      };
    }
  }

  // 2) Persistent D1 cache fallback
  let cachedRow = null;
  if (env.DB) {
    try {
      cachedRow = await env.DB.prepare(
        "SELECT payload, etag, fetched_at FROM release_cache WHERE cache_key = ?1"
      )
        .bind(CACHE_KEY)
        .first();
    } catch (err) {
      console.error("D1 release_cache read failed:", err);
    }
  }

  let cachedMeta = null;
  if (cachedRow) {
    const fetchedAt = Number(cachedRow.fetched_at) || 0;
    cachedMeta = inspectPayloadMeta(cachedRow.payload);
    memoryReleaseCache = {
      payload: cachedRow.payload,
      etag: cachedRow.etag,
      fetchedAt,
      hasNotes: cachedMeta.hasNotes,
    };
    const ttl = cachedMeta.hasNotes ? CACHE_TTL_SECONDS : DEGRADED_CACHE_TTL_SECONDS;
    if (nowSec - fetchedAt < ttl) {
      return {
        payload: cachedRow.payload,
        etag: cachedRow.etag,
        hasNotes: cachedMeta.hasNotes,
      };
    }
    // Serve slightly stale D1 cache immediately while refreshing in background via single-flight.
    if (cachedMeta.hasNotes && nowSec - fetchedAt < CACHE_TTL_SECONDS * 12) {
      ctx.waitUntil(refreshReleaseCacheSingleFlight(env));
      return {
        payload: cachedRow.payload,
        etag: cachedRow.etag,
        hasNotes: true,
      };
    }
  }

  // 3) Single-flight upstream refresh
  const fresh = await refreshReleaseCacheSingleFlight(env);
  if (fresh) return fresh;

  // Ultimate fallback: return last known cached release even if older.
  if (cachedRow) {
    return {
      payload: cachedRow.payload,
      etag: cachedRow.etag,
      hasNotes: cachedMeta ? cachedMeta.hasNotes : inspectPayloadMeta(cachedRow.payload).hasNotes,
    };
  }
  if (memoryReleaseCache) {
    return {
      payload: memoryReleaseCache.payload,
      etag: memoryReleaseCache.etag,
      hasNotes: memoryReleaseCache.hasNotes,
    };
  }
  return null;
}

async function refreshReleaseCacheSingleFlight(env) {
  if (inFlightRefreshPromise) {
    return inFlightRefreshPromise;
  }
  const nowSec = Math.floor(Date.now() / 1000);
  if (lastRefreshFailedAt > 0 && nowSec - lastRefreshFailedAt < REFRESH_FAILURE_BACKOFF_SECONDS) {
    return null;
  }
  const promise = (async () => {
    try {
      const fresh = await refreshReleaseCache(env);
      if (fresh) {
        lastRefreshFailedAt = 0;
      } else {
        lastRefreshFailedAt = Math.floor(Date.now() / 1000);
      }
      return fresh;
    } catch (err) {
      console.error("Upstream release refresh failed:", err);
      lastRefreshFailedAt = Math.floor(Date.now() / 1000);
      return null;
    } finally {
      if (inFlightRefreshPromise === promise) {
        inFlightRefreshPromise = null;
      }
    }
  })();
  inFlightRefreshPromise = promise;
  return promise;
}

async function refreshReleaseCache(env) {
  let releases =
    (await fetchRecentFromGitHubAPI(env)) ||
    (await fetchRecentFromGitHubAtom());

  if (!releases || releases.length === 0) {
    const single = (await fetchFromGitHubAPI(env)) || (await fetchFromGitHubWebJSON());
    releases = single ? [single] : [];
  }

  if (!releases.length || !releases[0].tag_name) return null;

  const enrichedReleases = await Promise.all(
    releases.slice(0, MAX_RECENT_RELEASES).map(async (rel) => {
      const localizedBodies = await fetchLocalizedReleaseNotes(rel);
      const item = {
        tag_name: rel.tag_name,
        html_url: rel.html_url || GITHUB_WEB_LATEST,
        body: rel.body || "",
        published_at: rel.published_at || null,
      };
      if (localizedBodies && Object.keys(localizedBodies).length > 0) {
        item.localized_bodies = localizedBodies;
      }
      return item;
    })
  );

  const latest = enrichedReleases[0];
  const payloadObj = {
    tag_name: latest.tag_name,
    html_url: latest.html_url,
    body: latest.body,
    published_at: latest.published_at,
  };
  if (latest.localized_bodies) {
    payloadObj.localized_bodies = latest.localized_bodies;
  }
  payloadObj.recent_releases = enrichedReleases;

  const hasNotes = hasUsableReleaseNotes(payloadObj);
  const nowSec = Math.floor(Date.now() / 1000);

  // Never downgrade an existing complete cache entry for the same release tag to an empty-notes degraded payload.
  if (!hasNotes) {
    const backoffFetchedAt = Math.max(0, nowSec - CACHE_TTL_SECONDS + DEGRADED_CACHE_TTL_SECONDS);
    if (memoryReleaseCache && memoryReleaseCache.hasNotes) {
      const prevMeta = inspectPayloadMeta(memoryReleaseCache.payload);
      if (prevMeta.tagName === latest.tag_name) {
        memoryReleaseCache.fetchedAt = Math.max(memoryReleaseCache.fetchedAt, backoffFetchedAt);
        return {
          payload: memoryReleaseCache.payload,
          etag: memoryReleaseCache.etag,
          hasNotes: true,
        };
      }
    }
    if (env.DB) {
      try {
        const existingRow = await env.DB.prepare(
          "SELECT payload, etag FROM release_cache WHERE cache_key = ?1"
        )
          .bind(CACHE_KEY)
          .first();
        if (existingRow && existingRow.payload) {
          const prevMeta = inspectPayloadMeta(existingRow.payload);
          if (prevMeta.tagName === latest.tag_name && prevMeta.hasNotes) {
            memoryReleaseCache = {
              payload: existingRow.payload,
              etag: existingRow.etag,
              fetchedAt: backoffFetchedAt,
              hasNotes: true,
            };
            return {
              payload: existingRow.payload,
              etag: existingRow.etag,
              hasNotes: true,
            };
          }
        }
      } catch (err) {
        console.error("D1 release_cache guard read failed:", err);
      }
    }
  }

  const payload = JSON.stringify(payloadObj);
  const etag = await computePayloadETag(latest.tag_name, payload);

  memoryReleaseCache = { payload, etag, fetchedAt: nowSec, hasNotes };

  // Persist complete payloads to D1; skip overwriting D1 with degraded empty-notes payloads so other isolates retry quickly.
  if (env.DB && hasNotes) {
    try {
      await env.DB.prepare(
        `INSERT INTO release_cache (cache_key, payload, etag, fetched_at)
         VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT(cache_key) DO UPDATE SET
           payload = excluded.payload,
           etag = excluded.etag,
           fetched_at = excluded.fetched_at`
      )
        .bind(CACHE_KEY, payload, etag, nowSec)
        .run();
    } catch (err) {
      console.error("D1 release_cache write failed:", err);
    }
  }

  return { payload, etag, hasNotes };
}

async function computePayloadETag(tagName, payload) {
  try {
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(payload));
    const hex = Array.from(new Uint8Array(digest).slice(0, 8))
      .map((b) => b.toString(16).padStart(2, "0"))
      .join("");
    return `"pixap-${tagName}-${hex}"`;
  } catch {
    return `"pixap-${tagName}"`;
  }
}

function isPrereleaseTag(tag) {
  if (!tag || typeof tag !== "string") return false;
  const trimmed = tag.trim().replace(/^v/i, "");
  const withoutBuild = trimmed.split("+")[0];
  if (withoutBuild.includes("-")) {
    const suffix = withoutBuild.slice(withoutBuild.indexOf("-") + 1).trim();
    if (suffix.length > 0) return true;
  }
  return /(?:^|[-_.])(alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[-_.\d]|$)/i.test(withoutBuild);
}

async function fetchRecentFromGitHubAPI(env) {
  try {
    const headers = {
      Accept: "application/vnd.github+json",
      "User-Agent": "PixAP-Update-Mirror",
    };
    if (env.GITHUB_TOKEN) {
      headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    }
    const resp = await fetch(GITHUB_API_RELEASES, {
      headers,
      signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
    });
    if (!resp.ok) return null;
    const list = await resp.json();
    if (!Array.isArray(list)) return null;

    // Persist public GitHub download counts alongside the refresh without altering /latest.json payload.
    const downloadSummary = extractDownloadSummaryFromGitHubReleases(list, isPrereleaseTag);
    if (downloadSummary && env.DB) {
      await persistDownloadSummary(env.DB, downloadSummary, getUTCBucket(new Date()).dayKey, {
        updateFetchedAt: false,
      });
    }

    const stable = [];
    for (const data of list) {
      if (!data || typeof data.tag_name !== "string") continue;
      const tag = data.tag_name.trim();
      if (!tag || data.prerelease || data.draft || isPrereleaseTag(tag)) continue;
      stable.push({
        tag_name: tag,
        html_url: data.html_url || GITHUB_WEB_LATEST,
        body: typeof data.body === "string" ? data.body : "",
        published_at: data.published_at || data.created_at || null,
        has_assets_list: Array.isArray(data.assets),
        localized_notes_url: findLocalizedNotesAssetURL(data.assets),
      });
      if (stable.length >= MAX_RECENT_RELEASES) break;
    }
    return stable.length > 0 ? stable : null;
  } catch {
    return null;
  }
}

async function fetchFromGitHubAPI(env) {
  try {
    const headers = {
      Accept: "application/vnd.github+json",
      "User-Agent": "PixAP-Update-Mirror",
    };
    if (env.GITHUB_TOKEN) {
      headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    }
    const resp = await fetch(GITHUB_API_LATEST, {
      headers,
      signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
    });
    if (!resp.ok) return null;
    const data = await resp.json();
    const tag = typeof data?.tag_name === "string" ? data.tag_name.trim() : "";
    if (!tag || data.prerelease || data.draft || isPrereleaseTag(tag)) return null;
    const localizedNotesUrl = findLocalizedNotesAssetURL(data.assets);
    return {
      tag_name: tag,
      html_url: data.html_url || GITHUB_WEB_LATEST,
      body: typeof data.body === "string" ? data.body : "",
      published_at: data.published_at || data.created_at || null,
      has_assets_list: Array.isArray(data.assets),
      localized_notes_url: localizedNotesUrl,
    };
  } catch {
    return null;
  }
}

function isAllowedReleaseAssetURL(raw) {
  if (typeof raw !== "string") return false;
  const trimmed = raw.trim();
  if (!trimmed || trimmed.includes("\\")) return false;
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol !== "https:") return false;
    if (parsed.hostname.toLowerCase() !== "github.com") return false;
    if (parsed.username || parsed.password) return false;
    if (parsed.port && parsed.port !== "443") return false;
    const segments = parsed.pathname.split("/").filter(Boolean);
    if (segments.includes(".") || segments.includes("..")) return false;
    return parsed.pathname.toLowerCase().startsWith(`/${GITHUB_REPO.toLowerCase()}/releases/download/`);
  } catch {
    return false;
  }
}

function findLocalizedNotesAssetURL(assets) {
  if (!Array.isArray(assets)) return null;
  for (const asset of assets) {
    if (!asset || typeof asset.name !== "string") continue;
    if (asset.name.trim().toLowerCase() !== RELEASE_NOTES_ASSET_NAME) continue;
    if (isAllowedReleaseAssetURL(asset.browser_download_url)) {
      return asset.browser_download_url.trim();
    }
  }
  return null;
}

function normalizeLanguageKey(raw) {
  if (typeof raw !== "string") return null;
  const cleaned = raw.trim().toLowerCase().replace(/_/g, "-");
  if (!cleaned) return null;
  switch (cleaned) {
    case "en":
    case "en-us":
    case "en-gb":
    case "english":
      return "en-US";
    case "zh":
    case "zh-cn":
    case "zh-hans":
    case "zh-sg":
    case "简体中文":
    case "中文":
    case "中文（简体）":
    case "中文(简体)":
      return "zh-CN";
    case "zh-tw":
    case "zh-hant":
    case "zh-hk":
    case "zh-mo":
    case "繁體中文":
    case "繁体中文":
    case "中文（繁體）":
    case "中文(繁體)":
      return "zh-TW";
    case "ja":
    case "ja-jp":
    case "jp":
    case "japanese":
    case "日本語":
    case "日文":
      return "ja";
    case "ko":
    case "ko-kr":
    case "kr":
    case "korean":
    case "한국어":
    case "韩文":
    case "韓文":
      return "ko";
    default:
      return null;
  }
}

function parseLocalizedNotesJSON(rawObj) {
  if (!rawObj || typeof rawObj !== "object" || Array.isArray(rawObj)) return null;
  const source =
    rawObj.localized_bodies && typeof rawObj.localized_bodies === "object" && !Array.isArray(rawObj.localized_bodies)
      ? rawObj.localized_bodies
      : rawObj.notes && typeof rawObj.notes === "object" && !Array.isArray(rawObj.notes)
        ? rawObj.notes
        : rawObj;
  const normalized = {};
  for (const [key, value] of Object.entries(source)) {
    if (typeof value !== "string") continue;
    const langKey = normalizeLanguageKey(key);
    const trimmed = value.trim();
    if (langKey && trimmed) {
      normalized[langKey] = trimmed;
    }
  }
  return Object.keys(normalized).length > 0 ? normalized : null;
}

async function fetchLocalizedReleaseNotes(releaseObj) {
  // If GitHub API returned an explicit assets list without release-notes.json, skip extra 404 probe.
  if (releaseObj.has_assets_list && !releaseObj.localized_notes_url) {
    return null;
  }
  const candidateURL =
    releaseObj.localized_notes_url ||
    `https://github.com/${GITHUB_REPO}/releases/download/${encodeURIComponent(releaseObj.tag_name)}/${RELEASE_NOTES_ASSET_NAME}`;
  if (!isAllowedReleaseAssetURL(candidateURL)) return null;

  try {
    const resp = await fetch(candidateURL, {
      headers: {
        Accept: "application/json",
        "User-Agent": "PixAP-Update-Mirror",
      },
      redirect: "follow",
      signal: AbortSignal.timeout(LOCALIZED_NOTES_TIMEOUT_MS),
    });
    if (!resp.ok) return null;
    const contentLength = Number(resp.headers.get("content-length") || "0");
    if (contentLength > MAX_LOCALIZED_NOTES_BYTES) return null;
    const text = await resp.text();
    if (!text || text.length > MAX_LOCALIZED_NOTES_BYTES) return null;
    const parsed = JSON.parse(text);
    return parseLocalizedNotesJSON(parsed);
  } catch {
    return null;
  }
}

async function fetchRecentFromGitHubAtom() {
  try {
    const resp = await fetch(GITHUB_ATOM_URL, {
      headers: {
        Accept: "application/atom+xml, application/xml, text/xml",
        "User-Agent": "PixAP-Update-Mirror",
      },
      signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
    });
    if (!resp.ok) return null;
    const xml = await resp.text();
    const stable = [];
    for (const entryMatch of xml.matchAll(/<entry\b[^>]*>([\s\S]*?)<\/entry>/gi)) {
      const entry = entryMatch[1];
      const hrefMatch = entry.match(/<link[^>]+href="([^"]+)"/i);
      const href = hrefMatch ? decodeXMLEntities(hrefMatch[1]) : "";
      const tagMatch = href.match(/\/releases\/tag\/([^/?#]+)/i);
      if (!tagMatch) continue;
      let tag = "";
      try {
        tag = decodeURIComponent(tagMatch[1]).trim();
      } catch {
        tag = tagMatch[1].trim();
      }
      if (!tag || isPrereleaseTag(tag)) continue;

      const updatedMatch = entry.match(/<updated>([^<]+)<\/updated>/i);
      const contentMatch = entry.match(/<content[^>]*>([\s\S]*?)<\/content>/i);
      const rawHtml = contentMatch ? decodeXMLEntities(contentMatch[1]) : "";
      const plainBody = htmlToMarkdownLite(rawHtml);

      stable.push({
        tag_name: tag,
        html_url: href.startsWith("http") ? href : `https://github.com${href}`,
        body: plainBody,
        published_at: updatedMatch ? updatedMatch[1].trim() : null,
      });
      if (stable.length >= MAX_RECENT_RELEASES) break;
    }
    return stable.length > 0 ? stable : null;
  } catch {
    return null;
  }
}

async function fetchFromGitHubWebJSON() {
  try {
    const resp = await fetch(GITHUB_WEB_LATEST, {
      headers: {
        Accept: "application/json",
        "User-Agent": "PixAP-Update-Mirror",
      },
      redirect: "follow",
      signal: AbortSignal.timeout(UPSTREAM_TIMEOUT_MS),
    });
    if (!resp.ok) return null;
    const data = await resp.json();
    if (!data || typeof data.tag_name !== "string" || !data.tag_name.trim()) return null;
    const tag = data.tag_name.trim();
    if (isPrereleaseTag(tag)) return null;
    const htmlUrl =
      typeof data.update_url === "string" && data.update_url.startsWith("/")
        ? `https://github.com${data.update_url}`
        : `https://github.com/${GITHUB_REPO}/releases/tag/${encodeURIComponent(tag)}`;
    return {
      tag_name: tag,
      html_url: htmlUrl,
      body: "",
      published_at: null,
    };
  } catch {
    return null;
  }
}

function decodeXMLEntities(str) {
  return str
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#39;|&apos;/g, "'")
    .replace(/&amp;/g, "&");
}

function htmlToMarkdownLite(html) {
  return html
    .replace(/<h[1-6][^>]*>([\s\S]*?)<\/h[1-6]>/gi, "\n### $1\n")
    .replace(/<li[^>]*>([\s\S]*?)<\/li>/gi, "- $1\n")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/p>/gi, "\n\n")
    .replace(/<[^>]+>/g, "")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

function stripWeakETag(tag) {
  return String(tag).trim().replace(/^W\//i, "");
}

// MARK: - Auth & Response Helpers

async function timingSafeEqualString(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const enc = new TextEncoder();
  const [digestA, digestB] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(a)),
    crypto.subtle.digest("SHA-256", enc.encode(b)),
  ]);
  const bytesA = new Uint8Array(digestA);
  const bytesB = new Uint8Array(digestB);
  if (bytesA.byteLength !== 32 || bytesB.byteLength !== 32) return false;
  let diff = 0;
  for (let i = 0; i < 32; i++) {
    diff |= bytesA[i] ^ bytesB[i];
  }
  return diff === 0;
}

function jsonResponse(body, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(body, null, 2), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...extraHeaders,
    },
  });
}
