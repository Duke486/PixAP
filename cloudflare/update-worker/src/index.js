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
const GITHUB_API_RELEASES = `https://api.github.com/repos/${GITHUB_REPO}/releases?per_page=20`;
const GITHUB_ATOM_URL = `https://github.com/${GITHUB_REPO}/releases.atom`;
const GITHUB_WEB_LATEST = `https://github.com/${GITHUB_REPO}/releases/latest`;
const RELEASE_NOTES_ASSET_NAME = "release-notes.json";
const MAX_LOCALIZED_NOTES_BYTES = 128 * 1024;
const MAX_RECENT_RELEASES = 6; // Latest + up to 5 prior stable releases per platform
const MAX_FETCHED_STABLE_RELEASES = 20;
const CACHE_KEY = "latest_release_v4";
const CACHE_TTL_SECONDS = 300; // Refresh cached release metadata at most once every 5 minutes
const DEGRADED_CACHE_TTL_SECONDS = 30; // Short TTL when upstream degraded to tag-only payload without notes
const UPSTREAM_TIMEOUT_MS = 8000;
const LOCALIZED_NOTES_TIMEOUT_MS = 10000;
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

function hasLocalizedTextMap(loc) {
  if (!loc || typeof loc !== "object" || Array.isArray(loc)) return false;
  for (const value of Object.values(loc)) {
    if (typeof value === "string" && value.trim().length > 0) {
      return true;
    }
  }
  return false;
}

function hasUsableReleaseNotes(releaseObj) {
  if (!releaseObj || typeof releaseObj !== "object") return false;
  if (typeof releaseObj.body === "string" && releaseObj.body.trim().length > 0) {
    return true;
  }
  if (hasLocalizedTextMap(releaseObj.localized_bodies)) {
    return true;
  }
  if (releaseObj.platforms && typeof releaseObj.platforms === "object") {
    for (const p of [releaseObj.platforms.ios, releaseObj.platforms.macos]) {
      if (!p || typeof p !== "object") continue;
      if (typeof p.body === "string" && p.body.trim().length > 0) {
        return true;
      }
      if (hasLocalizedTextMap(p.localized_bodies)) {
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
      iosTagName: typeof obj?.platforms?.ios?.tag_name === "string" ? obj.platforms.ios.tag_name.trim() : "",
      macTagName: typeof obj?.platforms?.macos?.tag_name === "string" ? obj.platforms.macos.tag_name.trim() : "",
      hasNotes: hasUsableReleaseNotes(obj),
    };
  } catch {
    return { tagName: "", iosTagName: "", macTagName: "", hasNotes: false };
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

function parseSemverTuple(raw) {
  if (typeof raw !== "string") return null;
  const parsed = parsePlatformTag(raw);
  const core = (parsed.version || "").split("+")[0].split("-")[0].trim();
  if (!core) return null;
  const rawParts = core.split(".");
  if (rawParts.length === 0 || rawParts.length > 4) return null;
  if (!rawParts.every((p) => /^\d+$/.test(p))) return null;
  return [
    Number(rawParts[0] || 0),
    Number(rawParts[1] || 0),
    Number(rawParts[2] || 0),
    Number(rawParts[3] || 0),
  ];
}

function compareSemverDesc(aVersion, bVersion) {
  const aTuple = parseSemverTuple(aVersion);
  const bTuple = parseSemverTuple(bVersion);
  if (aTuple && !bTuple) return -1;
  if (!aTuple && bTuple) return 1;
  if (aTuple && bTuple) {
    for (let i = 0; i < 4; i++) {
      if (aTuple[i] !== bTuple[i]) {
        return bTuple[i] - aTuple[i];
      }
    }
  }
  return 0;
}

function compareReleaseCandidatesDesc(a, b) {
  const semverCmp = compareSemverDesc(a?.version || a?.tag_name || "", b?.version || b?.tag_name || "");
  if (semverCmp !== 0) return semverCmp;

  const timeA = a?.published_at ? Date.parse(a.published_at) : NaN;
  const timeB = b?.published_at ? Date.parse(b.published_at) : NaN;
  const validA = Number.isFinite(timeA);
  const validB = Number.isFinite(timeB);
  if (validA && validB && timeA !== timeB) return timeB - timeA;
  if (validA && !validB) return -1;
  if (!validA && validB) return 1;

  const strA = typeof a?.published_at === "string" ? a.published_at : "";
  const strB = typeof b?.published_at === "string" ? b.published_at : "";
  if (strA !== strB) return strB.localeCompare(strA);
  return 0;
}

function selectPlatformStreams(releases) {
  // Strictly exclude macOS-tagged releases, Mac-only asset releases, and entries whose iOS package explicitly 404'd.
  const iosCandidates = releases
    .filter((r) => {
      const tagPlatform = r.tag_platform ?? parsePlatformTag(r.tag_name).tagPlatform;
      if (tagPlatform === "macos") return false;
      if (r._ios_asset_missing) return false;
      if (r.has_assets_list && r.mac_download_url && !r.ios_download_url) return false;
      return true;
    })
    .sort(compareReleaseCandidatesDesc)
    .slice(0, MAX_RECENT_RELEASES);

  // Strictly exclude iOS-tagged releases and entries whose macOS package explicitly 404'd;
  // prefer releases with a macOS package, falling back only to non-iOS releases.
  const macNonIOS = releases.filter((r) => {
    const tagPlatform = r.tag_platform ?? parsePlatformTag(r.tag_name).tagPlatform;
    if (tagPlatform === "ios") return false;
    if (r._mac_asset_missing) return false;
    return true;
  });
  const macWithPackage = macNonIOS.filter((r) => Boolean(r.mac_download_url));
  const macPool = macWithPackage.length > 0 ? macWithPackage : macNonIOS;
  const macCandidates = [...macPool]
    .sort(compareReleaseCandidatesDesc)
    .slice(0, MAX_RECENT_RELEASES);

  return { iosCandidates, macCandidates };
}

function cloneEntry(entry) {
  if (!entry || typeof entry !== "object") return null;
  const cloned = { ...entry };
  if (entry.localized_bodies && typeof entry.localized_bodies === "object" && !Array.isArray(entry.localized_bodies)) {
    cloned.localized_bodies = { ...entry.localized_bodies };
  }
  return cloned;
}

function clonePlatformStream(stream) {
  if (!stream || typeof stream !== "object") return null;
  const cloned = cloneEntry(stream);
  if (Array.isArray(stream.recent_releases)) {
    cloned.recent_releases = stream.recent_releases.map((item) => cloneEntry(item)).filter(Boolean);
  }
  return cloned;
}

function mergeEntryNotes(freshEntry, prevEntry) {
  const merged = cloneEntry(freshEntry);
  if (!merged || !prevEntry || typeof prevEntry !== "object") return merged;

  const freshBody = typeof merged.body === "string" ? merged.body : "";
  const prevBody = typeof prevEntry.body === "string" ? prevEntry.body : "";
  if (!freshBody.trim() && prevBody.trim()) {
    merged.body = prevBody;
  }

  const hadFreshLocalized = hasLocalizedTextMap(merged.localized_bodies);
  const mergedLocalized = mergeLanguageMaps(prevEntry.localized_bodies, merged.localized_bodies);
  if (mergedLocalized && Object.keys(mergedLocalized).length > 0) {
    merged.localized_bodies = mergedLocalized;
  } else {
    delete merged.localized_bodies;
  }

  if (!merged.has_platform_notes && !hadFreshLocalized && prevEntry.has_platform_notes && hasLocalizedTextMap(prevEntry.localized_bodies)) {
    merged.has_platform_notes = true;
  }
  if (!merged.download_url && prevEntry.download_url) {
    merged.download_url = prevEntry.download_url;
    if (!merged.asset_name && prevEntry.asset_name) {
      merged.asset_name = prevEntry.asset_name;
    }
  }
  return merged;
}

function buildLegacyIOSFallbackStream(prevPayload) {
  if (!prevPayload || typeof prevPayload !== "object") return null;
  if (typeof prevPayload.tag_name !== "string" || !prevPayload.tag_name.trim()) return null;
  return {
    tag_name: prevPayload.tag_name.trim(),
    body: typeof prevPayload.body === "string" ? prevPayload.body : "",
    localized_bodies: prevPayload.localized_bodies || null,
    recent_releases: Array.isArray(prevPayload.recent_releases) ? prevPayload.recent_releases : [],
  };
}

function mergePlatformStreamNotes(freshStream, prevStream) {
  if (!freshStream || !prevStream || typeof prevStream !== "object") return freshStream;
  const prevByTag = new Map();
  const registerPrev = (item) => {
    if (!item || typeof item !== "object" || typeof item.tag_name !== "string") return;
    const tag = item.tag_name.trim();
    if (!tag) return;
    const existing = prevByTag.get(tag);
    prevByTag.set(tag, existing ? mergeEntryNotes(item, existing) : cloneEntry(item));
  };
  if (Array.isArray(prevStream.recent_releases)) {
    for (const item of prevStream.recent_releases) {
      registerPrev(item);
    }
  }
  registerPrev(prevStream);

  const mergedStream = clonePlatformStream(freshStream);
  if (Array.isArray(mergedStream.recent_releases)) {
    mergedStream.recent_releases = mergedStream.recent_releases.map((entry) => {
      const prevMatch = prevByTag.get(entry.tag_name);
      return prevMatch ? mergeEntryNotes(entry, prevMatch) : entry;
    });
  }

  const latestRecent = Array.isArray(mergedStream.recent_releases) ? mergedStream.recent_releases[0] : null;
  if (latestRecent && latestRecent.tag_name === mergedStream.tag_name) {
    mergedStream.body = latestRecent.body;
    mergedStream.has_platform_notes = Boolean(latestRecent.has_platform_notes);
    if (!mergedStream.download_url && latestRecent.download_url) {
      mergedStream.download_url = latestRecent.download_url;
      mergedStream.asset_name = latestRecent.asset_name || mergedStream.asset_name || null;
    }
    if (latestRecent.localized_bodies && Object.keys(latestRecent.localized_bodies).length > 0) {
      mergedStream.localized_bodies = { ...latestRecent.localized_bodies };
    } else {
      delete mergedStream.localized_bodies;
    }
  } else {
    const prevTop = prevByTag.get(mergedStream.tag_name);
    if (prevTop) {
      const mergedTop = mergeEntryNotes(mergedStream, prevTop);
      mergedStream.body = mergedTop.body;
      mergedStream.has_platform_notes = Boolean(mergedTop.has_platform_notes);
      if (!mergedStream.download_url && mergedTop.download_url) {
        mergedStream.download_url = mergedTop.download_url;
        mergedStream.asset_name = mergedTop.asset_name || mergedStream.asset_name || null;
      }
      if (mergedTop.localized_bodies && Object.keys(mergedTop.localized_bodies).length > 0) {
        mergedStream.localized_bodies = mergedTop.localized_bodies;
      } else {
        delete mergedStream.localized_bodies;
      }
    }
  }
  return mergedStream;
}

function buildPlatformEntry(rel, platform, notesBundle) {
  const parsed = parsePlatformTag(rel.tag_name);
  const platformNotes = platform === "macos" ? notesBundle?.macos : notesBundle?.ios;
  const localizedBodies = platformNotes?.localizedBodies || notesBundle?.shared || null;
  const downloadUrl = platform === "macos" ? rel.mac_download_url || null : rel.ios_download_url || null;
  const assetName = platform === "macos" ? rel.mac_asset_name || null : rel.ios_asset_name || null;

  const entry = {
    tag_name: rel.tag_name,
    version: parsed.version || rel.tag_name,
    html_url: rel.html_url || GITHUB_WEB_LATEST,
    published_at: rel.published_at || null,
    download_url: downloadUrl,
    asset_name: assetName,
    body: rel.body || "",
    has_platform_notes: Boolean(platformNotes?.hasPlatformNotes),
  };
  if (localizedBodies && Object.keys(localizedBodies).length > 0) {
    entry.localized_bodies = localizedBodies;
  }
  return entry;
}

function buildPlatformStream(candidates, platform, notesByTag) {
  if (!candidates.length) return null;
  const recent = candidates.map((rel) =>
    buildPlatformEntry(rel, platform, notesByTag.get(rel.tag_name))
  );
  const latest = recent[0];
  const stream = {
    tag_name: latest.tag_name,
    version: latest.version,
    html_url: latest.html_url,
    published_at: latest.published_at,
    download_url: latest.download_url,
    asset_name: latest.asset_name,
    body: latest.body,
    has_platform_notes: latest.has_platform_notes,
    recent_releases: recent,
  };
  if (latest.localized_bodies) {
    stream.localized_bodies = latest.localized_bodies;
  }
  return stream;
}

function buildLegacyRecentRelease(iosEntry) {
  // Always emit canonical normalized SemVer tag (e.g. "v2.4.5" for "ios-v2.4.5") for <= v2.4.3 iOS clients,
  // while html_url and download_url continue pointing to the exact GitHub release.
  const parsed = parsePlatformTag(iosEntry.tag_name);
  const canonicalTag = parsed.normalizedTag || iosEntry.tag_name;
  const item = {
    tag_name: canonicalTag,
    html_url: iosEntry.html_url || GITHUB_WEB_LATEST,
    body: iosEntry.body || "",
    published_at: iosEntry.published_at || null,
  };
  if (iosEntry.localized_bodies && Object.keys(iosEntry.localized_bodies).length > 0) {
    item.localized_bodies = { ...iosEntry.localized_bodies };
  }
  return item;
}

function buildReleasePayload(releases, notesByTag, previousPayload = null) {
  const { iosCandidates, macCandidates } = selectPlatformStreams(releases);

  let iosStream = buildPlatformStream(iosCandidates, "ios", notesByTag);
  let macStream = buildPlatformStream(macCandidates, "macos", notesByTag);

  // Preserve previous cached platform block if a platform had 0 candidates in this refresh; never cross-leak platforms.
  const prevIOSStream =
    previousPayload?.platforms?.ios && typeof previousPayload.platforms.ios.tag_name === "string"
      ? previousPayload.platforms.ios
      : null;
  const prevMacStream =
    previousPayload?.platforms?.macos && typeof previousPayload.platforms.macos.tag_name === "string"
      ? previousPayload.platforms.macos
      : null;

  if (iosStream) {
    iosStream = mergePlatformStreamNotes(iosStream, prevIOSStream || buildLegacyIOSFallbackStream(previousPayload));
  } else if (prevIOSStream) {
    iosStream = clonePlatformStream(prevIOSStream);
  }

  if (macStream) {
    macStream = mergePlatformStreamNotes(macStream, prevMacStream);
  } else if (prevMacStream) {
    macStream = clonePlatformStream(prevMacStream);
  }

  if (!iosStream && !macStream) return null;

  const payloadObj = {
    schema_version: 2,
  };

  if (iosStream) {
    const iosRecent =
      Array.isArray(iosStream.recent_releases) && iosStream.recent_releases.length > 0
        ? iosStream.recent_releases
        : [iosStream];
    const legacyRecentReleases = iosRecent.map((entry) => buildLegacyRecentRelease(entry));
    const legacyLatest = legacyRecentReleases[0];

    // Legacy top-level fields always reflect the iOS/iPadOS stable stream with normalized SemVer tags for <= v2.4.3 clients.
    payloadObj.tag_name = legacyLatest.tag_name;
    payloadObj.html_url = legacyLatest.html_url;
    payloadObj.body = legacyLatest.body;
    payloadObj.published_at = legacyLatest.published_at;
    if (legacyLatest.localized_bodies) {
      payloadObj.localized_bodies = legacyLatest.localized_bodies;
    }
    if (iosStream.download_url) {
      payloadObj.ios_download_url = iosStream.download_url;
      if (iosStream.asset_name) {
        payloadObj.ios_asset_name = iosStream.asset_name;
      }
    }
    if (macStream?.download_url && macStream.tag_name === iosStream.tag_name) {
      payloadObj.mac_download_url = macStream.download_url;
      if (macStream.asset_name) {
        payloadObj.mac_asset_name = macStream.asset_name;
      }
    }
    payloadObj.recent_releases = legacyRecentReleases;
  } else {
    if (macStream?.download_url) {
      payloadObj.mac_download_url = macStream.download_url;
      if (macStream.asset_name) {
        payloadObj.mac_asset_name = macStream.asset_name;
      }
    }
    payloadObj.recent_releases = [];
  }

  const platforms = {};
  if (iosStream) {
    platforms.ios = iosStream;
  }
  if (macStream) {
    platforms.macos = macStream;
  }
  payloadObj.platforms = platforms;
  return payloadObj;
}

async function readExistingCachedPayload(env) {
  if (memoryReleaseCache && memoryReleaseCache.payload && memoryReleaseCache.hasNotes) {
    try {
      const parsed = JSON.parse(memoryReleaseCache.payload);
      if (parsed && typeof parsed === "object") {
        return {
          obj: parsed,
          payload: memoryReleaseCache.payload,
          etag: memoryReleaseCache.etag,
          hasNotes: true,
        };
      }
    } catch {}
  }

  if (env?.DB) {
    try {
      const existingRow = await env.DB.prepare(
        "SELECT payload, etag FROM release_cache WHERE cache_key = ?1"
      )
        .bind(CACHE_KEY)
        .first();
      if (existingRow && existingRow.payload) {
        const parsed = JSON.parse(existingRow.payload);
        if (parsed && typeof parsed === "object") {
          return {
            obj: parsed,
            payload: existingRow.payload,
            etag: existingRow.etag,
            hasNotes: hasUsableReleaseNotes(parsed),
          };
        }
      }
    } catch (err) {
      console.error("D1 release_cache guard read failed:", err);
    }
  }

  if (memoryReleaseCache && memoryReleaseCache.payload) {
    try {
      const parsed = JSON.parse(memoryReleaseCache.payload);
      if (parsed && typeof parsed === "object") {
        return {
          obj: parsed,
          payload: memoryReleaseCache.payload,
          etag: memoryReleaseCache.etag,
          hasNotes: Boolean(memoryReleaseCache.hasNotes),
        };
      }
    } catch {}
  }

  return null;
}

async function probeReleaseAssetStatus(url) {
  if (!isAllowedReleaseAssetURL(url)) return "missing";
  try {
    const resp = await fetch(url, {
      method: "HEAD",
      redirect: "manual",
      headers: { "User-Agent": "PixAP-Update-Mirror" },
      signal: AbortSignal.timeout(3000),
    });
    if (resp.status === 200 || (resp.status >= 300 && resp.status < 400)) {
      return "exists";
    }
    if (resp.status === 404 || resp.status === 410) {
      return "missing";
    }
    return "unknown";
  } catch {
    return "unknown";
  }
}

async function probeFallbackAssetsIfMissing(releases) {
  const candidates = releases
    .filter((r) => r && r.tag_name && !r.has_assets_list)
    .sort(compareReleaseCandidatesDesc)
    .slice(0, 8);
  if (!candidates.length) return;
  await Promise.all(
    candidates.map(async (rel) => {
      const tagPlatform = rel.tag_platform ?? parsePlatformTag(rel.tag_name).tagPlatform;
      const encodedTag = encodeURIComponent(rel.tag_name);
      const base = `https://github.com/${GITHUB_REPO}/releases/download/${encodedTag}`;
      const tasks = [];
      let expectedProbes = 0;
      let missingProbes = 0;
      if (!rel.ios_download_url && tagPlatform !== "macos") {
        expectedProbes += 1;
        const ipaURL = `${base}/PixAP-iOS.ipa`;
        tasks.push(
          probeReleaseAssetStatus(ipaURL).then((status) => {
            if (status === "exists") {
              rel.ios_download_url = ipaURL;
              rel.ios_asset_name = "PixAP-iOS.ipa";
            } else if (status === "missing") {
              missingProbes += 1;
              rel._ios_asset_missing = true;
            } else {
              rel._ios_probe_unknown = true;
            }
          })
        );
      }
      if (!rel.mac_download_url && tagPlatform !== "ios") {
        expectedProbes += 1;
        const dmgURL = `${base}/PixAP-macOS.dmg`;
        tasks.push(
          probeReleaseAssetStatus(dmgURL).then((status) => {
            if (status === "exists") {
              rel.mac_download_url = dmgURL;
              rel.mac_asset_name = "PixAP-macOS.dmg";
            } else if (status === "missing") {
              missingProbes += 1;
              rel._mac_asset_missing = true;
            } else {
              rel._mac_probe_unknown = true;
            }
          })
        );
      }
      if (tasks.length) {
        await Promise.all(tasks);
      }
      // GitHub releases.atom exposes newly pushed git tags before their Draft Release is published;
      // drop fallback entries whose probed package assets all explicitly 404 so unpublished tags never leak.
      if (expectedProbes > 0 && missingProbes === expectedProbes && !rel.ios_download_url && !rel.mac_download_url) {
        rel._unpublished_tag_only = true;
      }
    })
  );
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

  await probeFallbackAssetsIfMissing(releases);
  releases = releases.filter((r) => r && !r._unpublished_tag_only);
  if (!releases.length || !releases[0].tag_name) return null;

  const { iosCandidates, macCandidates } = selectPlatformStreams(releases);

  // Deduplicate by tag_name so shared releases only fetch release-notes assets once.
  const uniqueToEnrich = new Map();
  for (const rel of [...iosCandidates, ...macCandidates]) {
    if (rel && rel.tag_name && !uniqueToEnrich.has(rel.tag_name)) {
      uniqueToEnrich.set(rel.tag_name, rel);
    }
  }

  const [existingCache, notesByTag] = await Promise.all([
    readExistingCachedPayload(env),
    (async () => {
      const map = new Map();
      await Promise.all(
        Array.from(uniqueToEnrich.entries()).map(async ([tag, rel]) => {
          const bundle = await fetchReleaseNotesBundle(rel);
          map.set(tag, bundle);
        })
      );
      return map;
    })(),
  ]);

  const payloadObj = buildReleasePayload(releases, notesByTag, existingCache?.obj || null);
  if (!payloadObj) return null;

  const latestTag = typeof payloadObj.tag_name === "string" ? payloadObj.tag_name : "";
  const iosLatestTag = payloadObj.platforms?.ios?.tag_name || "";
  const macLatestTag = payloadObj.platforms?.macos?.tag_name || "";
  const etagTag = latestTag || macLatestTag || "latest";

  const hasNotes = hasUsableReleaseNotes(payloadObj);
  const relByTag = new Map(releases.map((r) => [r.tag_name, r]));
  const iosRel = iosLatestTag ? relByTag.get(iosLatestTag) : null;
  const macRel = macLatestTag ? relByTag.get(macLatestTag) : null;
  const iosNotesEntry = iosLatestTag ? notesByTag.get(iosLatestTag) : null;
  const macNotesEntry = macLatestTag ? notesByTag.get(macLatestTag) : null;
  const iosExpectsLocalized = Boolean(
    iosRel?.localized_notes_url ||
      iosRel?.ios_notes_url ||
      (iosRel && iosRel.has_assets_list === false && iosNotesEntry?.sharedStatus === "unknown")
  );
  const macExpectsLocalized = Boolean(
    macRel?.localized_notes_url ||
      macRel?.mac_notes_url ||
      (macRel && macRel.has_assets_list === false && macNotesEntry?.sharedStatus === "unknown")
  );
  const rootLocalizedMissing =
    Boolean(iosRel) && iosExpectsLocalized && !hasLocalizedTextMap(payloadObj.localized_bodies);
  const iosLocalizedMissing =
    iosExpectsLocalized && !hasLocalizedTextMap(payloadObj.platforms?.ios?.localized_bodies);
  const macLocalizedMissing =
    macExpectsLocalized && !hasLocalizedTextMap(payloadObj.platforms?.macos?.localized_bodies);
  const expectedLocalizedMissing = rootLocalizedMissing || iosLocalizedMissing || macLocalizedMissing;
  const hasUnresolvedProbe = releases.some((r) => Boolean(r?._ios_probe_unknown || r?._mac_probe_unknown));
  const fallbackAssetUnknown = Boolean(
    hasUnresolvedProbe ||
      (iosRel && iosRel.has_assets_list === false && !iosRel.ios_download_url) ||
      (macRel && macRel.has_assets_list === false && !macRel.mac_download_url)
  );
  const isCompletePayload = hasNotes && !expectedLocalizedMissing && !fallbackAssetUnknown;
  const nowSec = Math.floor(Date.now() / 1000);

  // Never downgrade an existing complete cache entry when the new payload is degraded
  // (either matching tags with missing notes, or unresolved probe failure that could mask a newer release).
  if (!isCompletePayload && existingCache && existingCache.hasNotes) {
    const prevMeta = inspectPayloadMeta(existingCache.payload);
    const sameTags =
      prevMeta.tagName === latestTag &&
      prevMeta.iosTagName === iosLatestTag &&
      prevMeta.macTagName === macLatestTag;
    if (sameTags || hasUnresolvedProbe) {
      const backoffFetchedAt = Math.max(0, nowSec - CACHE_TTL_SECONDS + DEGRADED_CACHE_TTL_SECONDS);
      memoryReleaseCache = {
        payload: existingCache.payload,
        etag: existingCache.etag,
        fetchedAt: Math.max(memoryReleaseCache?.fetchedAt || 0, backoffFetchedAt),
        hasNotes: true,
      };
      return {
        payload: existingCache.payload,
        etag: existingCache.etag,
        hasNotes: true,
      };
    }
  }

  const payload = JSON.stringify(payloadObj);
  const etag = await computePayloadETag(etagTag, payload);

  memoryReleaseCache = { payload, etag, fetchedAt: nowSec, hasNotes: isCompletePayload };

  // Persist complete payloads to D1; skip overwriting D1 with degraded payloads so other isolates retry quickly.
  if (env.DB && isCompletePayload) {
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

  return { payload, etag, hasNotes: isCompletePayload };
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

function parsePlatformTag(rawTag) {
  if (typeof rawTag !== "string") {
    return { tagPlatform: null, normalizedTag: "", version: "" };
  }
  const trimmed = rawTag.trim();
  if (!trimmed) {
    return { tagPlatform: null, normalizedTag: "", version: "" };
  }
  const match = trimmed.match(/^(ios|mobile|macos|mac)-(v?\d.*)$/i);
  let tagPlatform = null;
  let rest = trimmed;
  if (match) {
    const prefix = match[1].toLowerCase();
    tagPlatform = prefix === "ios" || prefix === "mobile" ? "ios" : "macos";
    rest = match[2];
  }
  const version = rest.replace(/^v/i, "");
  const normalizedTag = /^\d/.test(version) ? `v${version}` : rest;
  return { tagPlatform, normalizedTag, version };
}

function isPrereleaseTag(tag) {
  if (!tag || typeof tag !== "string") return false;
  const { version } = parsePlatformTag(tag);
  const withoutBuild = version.split("+")[0];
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
      const parsedTag = parsePlatformTag(tag);
      const iosAsset = findIOSPackageAsset(data.assets);
      const macAsset = findMacPackageAsset(data.assets);
      stable.push({
        tag_name: tag,
        tag_platform: parsedTag.tagPlatform,
        version: parsedTag.version,
        html_url: data.html_url || GITHUB_WEB_LATEST,
        body: typeof data.body === "string" ? data.body : "",
        published_at: data.published_at || data.created_at || null,
        has_assets_list: Array.isArray(data.assets),
        localized_notes_url: findLocalizedNotesAssetURL(data.assets),
        ios_notes_url: findPlatformNotesAssetURL(data.assets, "ios"),
        mac_notes_url: findPlatformNotesAssetURL(data.assets, "macos"),
        ios_download_url: iosAsset ? iosAsset.url : null,
        ios_asset_name: iosAsset ? iosAsset.name : null,
        mac_download_url: macAsset ? macAsset.url : null,
        mac_asset_name: macAsset ? macAsset.name : null,
      });
      if (stable.length >= MAX_FETCHED_STABLE_RELEASES) break;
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
    const parsedTag = parsePlatformTag(tag);
    const localizedNotesUrl = findLocalizedNotesAssetURL(data.assets);
    const iosAsset = findIOSPackageAsset(data.assets);
    const macAsset = findMacPackageAsset(data.assets);
    return {
      tag_name: tag,
      tag_platform: parsedTag.tagPlatform,
      version: parsedTag.version,
      html_url: data.html_url || GITHUB_WEB_LATEST,
      body: typeof data.body === "string" ? data.body : "",
      published_at: data.published_at || data.created_at || null,
      has_assets_list: Array.isArray(data.assets),
      localized_notes_url: localizedNotesUrl,
      ios_notes_url: findPlatformNotesAssetURL(data.assets, "ios"),
      mac_notes_url: findPlatformNotesAssetURL(data.assets, "macos"),
      ios_download_url: iosAsset ? iosAsset.url : null,
      ios_asset_name: iosAsset ? iosAsset.name : null,
      mac_download_url: macAsset ? macAsset.url : null,
      mac_asset_name: macAsset ? macAsset.name : null,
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

function findPlatformNotesAssetURL(assets, platform) {
  if (!Array.isArray(assets)) return null;
  const candidates =
    platform === "ios"
      ? ["release-notes-ios.json", "release-notes-mobile.json"]
      : platform === "macos"
        ? ["release-notes-macos.json", "release-notes-mac.json"]
        : [];
  if (!candidates.length) return null;
  let best = null;
  for (const asset of assets) {
    if (!asset || typeof asset.name !== "string") continue;
    const lower = asset.name.trim().toLowerCase();
    const priority = candidates.indexOf(lower);
    if (priority === -1) continue;
    if (!isAllowedReleaseAssetURL(asset.browser_download_url)) continue;
    if (!best || priority < best.priority) {
      best = { priority, url: asset.browser_download_url.trim() };
    }
  }
  return best ? best.url : null;
}

function findIOSPackageAsset(assets) {
  if (!Array.isArray(assets)) return null;
  let best = null;
  for (const asset of assets) {
    if (!asset || typeof asset.name !== "string") continue;
    const name = asset.name.trim();
    const lower = name.toLowerCase();
    if (!lower.endsWith(".ipa")) continue;
    if (!isAllowedReleaseAssetURL(asset.browser_download_url)) continue;
    const priority = lower === "pixap-ios.ipa" ? 0 : 1;
    if (!best || priority < best.priority) {
      best = { priority, url: asset.browser_download_url.trim(), name };
    }
  }
  return best ? { url: best.url, name: best.name } : null;
}

function findMacPackageAsset(assets) {
  if (!Array.isArray(assets)) return null;
  let best = null;
  for (const asset of assets) {
    if (!asset || typeof asset.name !== "string") continue;
    const name = asset.name.trim();
    const lower = name.toLowerCase();
    if (
      !lower ||
      lower.endsWith(".ipa") ||
      lower.endsWith(".sha256") ||
      lower.endsWith(".sha256sum") ||
      lower.endsWith(".json") ||
      lower.endsWith(".txt")
    ) {
      continue;
    }
    const mentionsMac = lower.includes("mac") || lower.includes("macos") || lower.includes("osx");
    let priority = null;
    if (lower.endsWith(".dmg")) {
      priority = mentionsMac ? 0 : 1;
    } else if (mentionsMac && lower.endsWith(".pkg")) {
      priority = 2;
    } else if (mentionsMac && lower.endsWith(".zip")) {
      priority = 3;
    }
    if (priority === null || !isAllowedReleaseAssetURL(asset.browser_download_url)) continue;
    if (!best || priority < best.priority) {
      best = { priority, url: asset.browser_download_url.trim(), name };
    }
  }
  return best ? { url: best.url, name: best.name } : null;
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

function normalizeLanguageMap(rawObj) {
  if (!rawObj || typeof rawObj !== "object" || Array.isArray(rawObj)) return null;
  const source =
    rawObj.localized_bodies &&
    typeof rawObj.localized_bodies === "object" &&
    !Array.isArray(rawObj.localized_bodies)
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

function mergeLanguageMaps(...maps) {
  const merged = {};
  for (const m of maps) {
    if (!m || typeof m !== "object") continue;
    for (const [k, v] of Object.entries(m)) {
      if (typeof v === "string" && v.trim()) {
        merged[k] = v.trim();
      }
    }
  }
  return Object.keys(merged).length > 0 ? merged : null;
}

function parseReleaseNotesDocument(rawObj) {
  if (!rawObj || typeof rawObj !== "object" || Array.isArray(rawObj)) return null;
  const shared = normalizeLanguageMap(rawObj);
  const platforms = {};
  if (rawObj.platforms && typeof rawObj.platforms === "object" && !Array.isArray(rawObj.platforms)) {
    const rawPlatforms = rawObj.platforms;
    const iosMap = mergeLanguageMaps(
      normalizeLanguageMap(rawPlatforms.mobile),
      normalizeLanguageMap(rawPlatforms.ios)
    );
    if (iosMap) {
      platforms.ios = iosMap;
    }
    const macMap = mergeLanguageMaps(
      normalizeLanguageMap(rawPlatforms.mac),
      normalizeLanguageMap(rawPlatforms.macos)
    );
    if (macMap) {
      platforms.macos = macMap;
    }
  }
  if (!shared && !platforms.ios && !platforms.macos) return null;
  return { shared, platforms };
}

async function fetchReleaseNotesJSONAsset(candidateURL) {
  if (!candidateURL || !isAllowedReleaseAssetURL(candidateURL)) {
    return { status: "missing", data: null };
  }
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const resp = await fetch(candidateURL, {
        headers: {
          Accept: "application/json",
          "User-Agent": "PixAP-Update-Mirror",
        },
        redirect: "follow",
        signal: AbortSignal.timeout(LOCALIZED_NOTES_TIMEOUT_MS),
      });
      if (resp.status === 404 || resp.status === 410) {
        return { status: "missing", data: null };
      }
      if (!resp.ok) continue;
      const contentLength = Number(resp.headers.get("content-length") || "0");
      if (contentLength > MAX_LOCALIZED_NOTES_BYTES) {
        return { status: "missing", data: null };
      }
      const text = await resp.text();
      if (!text || text.length > MAX_LOCALIZED_NOTES_BYTES) {
        return { status: "missing", data: null };
      }
      return { status: "ok", data: JSON.parse(text) };
    } catch {
      if (attempt === 1) return { status: "unknown", data: null };
    }
  }
  return { status: "unknown", data: null };
}

async function fetchReleaseNotesBundle(releaseObj) {
  // If GitHub API returned an explicit assets list without release-notes.json, skip extra 404 probe.
  const sharedCandidateURL =
    releaseObj.has_assets_list && !releaseObj.localized_notes_url
      ? null
      : releaseObj.localized_notes_url ||
        `https://github.com/${GITHUB_REPO}/releases/download/${encodeURIComponent(releaseObj.tag_name)}/${RELEASE_NOTES_ASSET_NAME}`;

  // Only fetch per-platform notes files when explicitly listed in GitHub assets (zero extra 404 probes).
  const iosNotesURL = releaseObj.ios_notes_url || null;
  const macNotesURL = releaseObj.mac_notes_url || null;

  const [sharedRes, iosRes, macRes] = await Promise.all([
    fetchReleaseNotesJSONAsset(sharedCandidateURL),
    fetchReleaseNotesJSONAsset(iosNotesURL),
    fetchReleaseNotesJSONAsset(macNotesURL),
  ]);

  const sharedDoc = sharedRes.data ? parseReleaseNotesDocument(sharedRes.data) : null;
  const shared = sharedDoc?.shared || null;
  const iosFromShared = sharedDoc?.platforms?.ios || null;
  const macFromShared = sharedDoc?.platforms?.macos || null;

  const iosAssetDoc = iosRes.data ? parseReleaseNotesDocument(iosRes.data) : null;
  const iosAssetMap = mergeLanguageMaps(iosAssetDoc?.shared, iosAssetDoc?.platforms?.ios);

  const macAssetDoc = macRes.data ? parseReleaseNotesDocument(macRes.data) : null;
  const macAssetMap = mergeLanguageMaps(macAssetDoc?.shared, macAssetDoc?.platforms?.macos);

  return {
    shared,
    sharedStatus: sharedRes.status,
    ios: {
      localizedBodies: mergeLanguageMaps(shared, iosFromShared, iosAssetMap),
      hasPlatformNotes: Boolean(iosFromShared || iosAssetMap),
    },
    macos: {
      localizedBodies: mergeLanguageMaps(shared, macFromShared, macAssetMap),
      hasPlatformNotes: Boolean(macFromShared || macAssetMap),
    },
  };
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

      const parsedTag = parsePlatformTag(tag);
      stable.push({
        tag_name: tag,
        tag_platform: parsedTag.tagPlatform,
        version: parsedTag.version,
        html_url: href.startsWith("http") ? href : `https://github.com${href}`,
        body: plainBody,
        published_at: updatedMatch ? updatedMatch[1].trim() : null,
        has_assets_list: false,
      });
      if (stable.length >= MAX_FETCHED_STABLE_RELEASES) break;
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
    const parsedTag = parsePlatformTag(tag);
    return {
      tag_name: tag,
      tag_platform: parsedTag.tagPlatform,
      version: parsedTag.version,
      html_url: htmlUrl,
      body: "",
      published_at: null,
      has_assets_list: false,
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
