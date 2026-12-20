/**
 * PixAP Protected Stats Dashboard (/stats)
 *
 * Strictly aggregate-only: reads integer counters from `active_counts` and public
 * GitHub release metadata/download counts from `release_cache`. Zero PII, zero IPs.
 */

const DOWNLOADS_CACHE_KEY = "release_downloads_v1";
const DOWNLOADS_CACHE_TTL_SECONDS = 600;
const DOWNLOADS_FORCE_REFRESH_COOLDOWN_SECONDS = 60;
const DOWNLOADS_FETCH_TIMEOUT_MS = 6000;

export function extractDownloadSummaryFromGitHubReleases(list, isPrereleaseTag) {
  if (!Array.isArray(list)) return null;
  const releases = [];
  for (const data of list) {
    if (!data || typeof data.tag_name !== "string") continue;
    const tag = data.tag_name.trim();
    if (!tag || data.prerelease || data.draft || isPrereleaseTag(tag)) continue;
    const assets = Array.isArray(data.assets) ? data.assets : [];
    let ipa = 0;
    let dmg = 0;
    let total = 0;
    for (const a of assets) {
      if (!a || typeof a.name !== "string") continue;
      const count = Number(a.download_count) || 0;
      const lower = a.name.trim().toLowerCase();
      total += count;
      if (lower.endsWith(".ipa")) {
        ipa += count;
      } else if (lower.endsWith(".dmg")) {
        dmg += count;
      }
    }
    releases.push({
      tag_name: tag,
      published_at: data.published_at || data.created_at || null,
      ipa,
      dmg,
      total,
    });
  }
  if (!releases.length) return null;
  return finalizeDownloadSummary(releases, "github_api");
}

function finalizeDownloadSummary(releases, source) {
  let totalIpa = 0;
  let totalDmg = 0;
  let totalAll = 0;
  for (const r of releases) {
    totalIpa += Number(r.ipa) || 0;
    totalDmg += Number(r.dmg) || 0;
    totalAll += Number(r.total) || 0;
  }
  return {
    source,
    fetched_at: new Date().toISOString(),
    release_count: releases.length,
    totals: {
      ipa: totalIpa,
      dmg: totalDmg,
      all: totalAll,
    },
    releases,
  };
}

export async function persistDownloadSummary(db, summary, dayKey, options = {}) {
  if (!db || !summary) return summary;
  const updateFetchedAt = options.updateFetchedAt !== false;
  const maxAttempts = 4;
  let mergedSummary = summary;

  for (let attempt = 0; attempt < maxAttempts; attempt++) {
    let existingRow = null;
    try {
      existingRow = await db
        .prepare(`SELECT payload, etag, fetched_at FROM release_cache WHERE cache_key = ?1 LIMIT 1`)
        .bind(DOWNLOADS_CACHE_KEY)
        .first();
    } catch (err) {
      // Do not overwrite full cached history with a partial snapshot if reading prior cache fails.
      console.error("Failed to read existing release download summary:", err);
      return summary;
    }

    mergedSummary = summary;
    let existingFetchedAt = 0;
    let existingEtag = "";
    let prevRev = 0;

    if (existingRow) {
      existingFetchedAt = Number(existingRow.fetched_at) || 0;
      existingEtag = typeof existingRow.etag === "string" ? existingRow.etag : "";
      if (typeof existingRow.payload === "string" && existingRow.payload.length > 0) {
        try {
          const prev = JSON.parse(existingRow.payload);
          prevRev = Number(prev?.rev) || 0;
          if (Array.isArray(prev?.releases) && Array.isArray(summary.releases)) {
            const prevByTag = new Map();
            for (const r of prev.releases) {
              if (r && typeof r.tag_name === "string") prevByTag.set(r.tag_name, r);
            }
            // Preserve incoming newest-first release ordering so newly published versions always
            // sit at index 0 ("最新"), while carrying over monotonic historical download counts.
            const mergedByTag = new Map();
            for (const r of summary.releases) {
              if (!r || typeof r.tag_name !== "string") continue;
              const old = prevByTag.get(r.tag_name);
              mergedByTag.set(r.tag_name, {
                tag_name: r.tag_name,
                published_at: r.published_at || old?.published_at || null,
                ipa: Math.max(Number(r.ipa) || 0, Number(old?.ipa) || 0),
                dmg: Math.max(Number(r.dmg) || 0, Number(old?.dmg) || 0),
                total: Math.max(Number(r.total) || 0, Number(old?.total) || 0),
              });
            }
            for (const r of prev.releases) {
              if (r && typeof r.tag_name === "string" && !mergedByTag.has(r.tag_name)) {
                mergedByTag.set(r.tag_name, {
                  ...r,
                  dmg: Number(r.dmg) || 0,
                });
              }
            }
            const indexed = Array.from(mergedByTag.values()).map((r, idx) => ({
              r,
              idx,
              ts: r.published_at ? Date.parse(r.published_at) : NaN,
            }));
            indexed.sort((a, b) => {
              const aValid = Number.isFinite(a.ts);
              const bValid = Number.isFinite(b.ts);
              if (aValid && bValid && b.ts !== a.ts) return b.ts - a.ts;
              if (aValid !== bValid) return aValid ? -1 : 1;
              return a.idx - b.idx;
            });
            mergedSummary = finalizeDownloadSummary(indexed.map((item) => item.r), summary.source);
          }
        } catch (parseErr) {
          if (!updateFetchedAt) {
            console.error("Refusing partial overwrite of unreadable download summary:", parseErr);
            return summary;
          }
        }
      }
    }

    const nextRev = prevRev + 1;
    mergedSummary = { ...mergedSummary, rev: nextRev };
    const nowSec = Math.floor(Date.now() / 1000);
    const persistedFetchedAt = updateFetchedAt ? Math.max(nowSec, existingFetchedAt) : existingFetchedAt;
    const payload = JSON.stringify(mergedSummary);
    const etag = `"dl-v${nextRev}-${mergedSummary.release_count}-${mergedSummary.totals.ipa}-${mergedSummary.totals.dmg}"`;

    try {
      let writeResult;
      if (existingRow) {
        writeResult = await db
          .prepare(
            `UPDATE release_cache
                SET payload = ?2,
                    etag = ?3,
                    fetched_at = ?4
              WHERE cache_key = ?1
                AND etag = ?5
                AND fetched_at = ?6`
          )
          .bind(DOWNLOADS_CACHE_KEY, payload, etag, persistedFetchedAt, existingEtag, existingFetchedAt)
          .run();
      } else {
        writeResult = await db
          .prepare(
            `INSERT OR IGNORE INTO release_cache (cache_key, payload, etag, fetched_at)
             VALUES (?1, ?2, ?3, ?4)`
          )
          .bind(DOWNLOADS_CACHE_KEY, payload, etag, persistedFetchedAt)
          .run();
      }

      const changes = Number(writeResult?.meta?.changes ?? 0);
      if (changes === 0) {
        // Another concurrent request updated release_cache first; re-read and re-merge.
        continue;
      }

      if (dayKey && mergedSummary.totals && Number(mergedSummary.totals.ipa) >= 0) {
        await db
          .prepare(
            `INSERT INTO active_counts (period_type, period_key, count)
             VALUES ('dl_ipa', ?1, ?2)
             ON CONFLICT(period_type, period_key) DO UPDATE SET
               count = MAX(active_counts.count, excluded.count)`
          )
          .bind(dayKey, Number(mergedSummary.totals.ipa))
          .run();
      }
      return mergedSummary;
    } catch (err) {
      console.error("Failed to persist release download summary:", err);
      return mergedSummary;
    }
  }

  return mergedSummary;
}

async function fetchDownloadSummaryWithFallback(env, repo, isPrereleaseTag, fallbackReleases = []) {
  // 1) GitHub Releases REST API
  try {
    const headers = {
      Accept: "application/vnd.github+json",
      "User-Agent": "PixAP-Update-Mirror",
    };
    if (env.GITHUB_TOKEN) {
      headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    }
    const resp = await fetch(`https://api.github.com/repos/${repo}/releases?per_page=100`, {
      headers,
      signal: AbortSignal.timeout(DOWNLOADS_FETCH_TIMEOUT_MS),
    });
    if (resp.ok) {
      const list = await resp.json();
      const summary = extractDownloadSummaryFromGitHubReleases(list, isPrereleaseTag);
      if (summary) return summary;
    }
  } catch {
    // Fall through
  }

  // 2) Public mirror fallback (ungh.cc)
  try {
    const resp = await fetch(`https://ungh.cc/repos/${repo}/releases`, {
      headers: { Accept: "application/json", "User-Agent": "PixAP-Update-Mirror" },
      signal: AbortSignal.timeout(DOWNLOADS_FETCH_TIMEOUT_MS),
    });
    if (resp.ok) {
      const data = await resp.json();
      const list = Array.isArray(data?.releases) ? data.releases : [];
      const releases = [];
      for (const r of list) {
        const tag = typeof r?.tag === "string" ? r.tag.trim() : "";
        if (!tag || r.prerelease || r.draft || isPrereleaseTag(tag)) continue;
        const assets = Array.isArray(r.assets) ? r.assets : [];
        let ipa = 0;
        let dmg = 0;
        let total = 0;
        for (const a of assets) {
          const urlStr = String(a?.downloadUrl || "");
          const name = urlStr.split("/").pop()?.toLowerCase() || "";
          const count = Number(a?.downloadCount) || 0;
          total += count;
          if (name.endsWith(".ipa")) ipa += count;
          else if (name.endsWith(".dmg")) dmg += count;
        }
        releases.push({
          tag_name: tag,
          published_at: r.publishedAt || r.createdAt || null,
          ipa,
          dmg,
          total,
        });
      }
      if (releases.length > 0) {
        return finalizeDownloadSummary(releases, "ungh_fallback");
      }
    }
  } catch {
    // Fall through
  }

  // 3) Shields.io per-tag fallback
  if (fallbackReleases.length > 0) {
    try {
      const parseCount = (val) => {
        if (typeof val !== "string") return null;
        const m = val.trim().match(/^(\d+(?:\.\d+)?)([kKmM])?/);
        if (!m) return null;
        const n = Number(m[1]);
        const u = (m[2] || "").toLowerCase();
        return u === "k" ? Math.round(n * 1000) : u === "m" ? Math.round(n * 1000000) : Math.round(n);
      };
      const fetchBadge = async (tag, suffix) => {
        const resp = await fetch(
          `https://img.shields.io/github/downloads/${repo}/${encodeURIComponent(tag)}/${suffix}`,
          {
            headers: { Accept: "application/json", "User-Agent": "PixAP-Update-Mirror" },
            signal: AbortSignal.timeout(DOWNLOADS_FETCH_TIMEOUT_MS),
          }
        );
        if (!resp.ok) return null;
        const data = await resp.json();
        return parseCount(data?.value || data?.message);
      };

      const rows = await Promise.all(
        fallbackReleases.slice(0, 8).map(async (item) => {
          const [ipa, total] = await Promise.all([
            fetchBadge(item.tag_name, "PixAP-iOS.ipa.json").catch(() => null),
            fetchBadge(item.tag_name, "total.json").catch(() => null),
          ]);
          if (ipa === null && total === null) return null;
          return {
            tag_name: item.tag_name,
            published_at: item.published_at || null,
            ipa: ipa ?? 0,
            dmg: 0,
            total: total ?? ipa ?? 0,
          };
        })
      );
      const valid = rows.filter(Boolean);
      if (valid.length > 0) {
        return finalizeDownloadSummary(valid, "shields_fallback");
      }
    } catch {
      // Ignore
    }
  }

  return null;
}

export async function handleStatsDashboard(request, url, env, deps) {
  const {
    repo,
    cacheKey,
    isAuthorizedStatsRequest,
    getUTCBucket,
    isPrereleaseTag,
    jsonResponse,
  } = deps;

  if (!env.STATS_TOKEN) {
    return jsonResponse({ error: "stats_token_not_configured" }, 503, {
      "Cache-Control": "no-store",
    });
  }

  if (!(await isAuthorizedStatsRequest(request, url, env))) {
    return jsonResponse({ error: "unauthorized" }, 401, {
      "Cache-Control": "no-store",
      "WWW-Authenticate": 'Bearer realm="pixap-stats"',
    });
  }

  if (!env.DB) {
    return jsonResponse({ error: "database_not_configured" }, 503, {
      "Cache-Control": "no-store",
    });
  }

  let dailyRes, weeklyRes, monthlyRes, newMonthlyRes, dlSnapRes, debugRes, cacheRes, dlCacheRes;
  try {
    [
      dailyRes,
      weeklyRes,
      monthlyRes,
      newMonthlyRes,
      dlSnapRes,
      debugRes,
      cacheRes,
      dlCacheRes,
    ] = await Promise.all([
      env.DB.prepare(
        "SELECT period_key, count FROM active_counts WHERE period_type = 'd' ORDER BY period_key DESC LIMIT 30"
      ).all(),
      env.DB.prepare(
        "SELECT period_key, count FROM active_counts WHERE period_type = 'w' ORDER BY period_key DESC LIMIT 12"
      ).all(),
      env.DB.prepare(
        "SELECT period_key, count FROM active_counts WHERE period_type = 'm' ORDER BY period_key DESC LIMIT 12"
      ).all(),
      env.DB.prepare(
        "SELECT period_key, count FROM active_counts WHERE period_type = 'new_m' ORDER BY period_key DESC LIMIT 30"
      ).all(),
      env.DB.prepare(
        "SELECT period_key, count FROM active_counts WHERE period_type = 'dl_ipa' ORDER BY period_key DESC LIMIT 30"
      ).all(),
      env.DB.prepare(
        "SELECT count FROM active_counts WHERE period_type = 'debug' AND period_key = 'total'"
      ).first(),
      env.DB.prepare(
        "SELECT payload, fetched_at FROM release_cache WHERE cache_key = ?1"
      )
        .bind(cacheKey)
        .first(),
      env.DB.prepare(
        "SELECT payload, fetched_at FROM release_cache WHERE cache_key = ?1"
      )
        .bind(DOWNLOADS_CACHE_KEY)
        .first(),
    ]);
  } catch (err) {
    console.error("Failed to query stats from D1:", err);
    return jsonResponse({ error: "stats_query_failed" }, 500, {
      "Cache-Control": "no-store",
    });
  }

  const now = new Date();
  const nowSec = Math.floor(now.getTime() / 1000);
  const bucket = getUTCBucket(now);
  const daily = (dailyRes.results || []).map((r) => ({ period_key: r.period_key, count: Number(r.count) }));
  const weekly = (weeklyRes.results || []).map((r) => ({ period_key: r.period_key, count: Number(r.count) }));
  const monthly = (monthlyRes.results || []).map((r) => ({ period_key: r.period_key, count: Number(r.count) }));
  const newMonthlyDaily = (newMonthlyRes.results || []).map((r) => ({ period_key: r.period_key, count: Number(r.count) }));
  const dlSnapshots = (dlSnapRes.results || []).map((r) => ({ period_key: r.period_key, count: Number(r.count) }));
  const debugCount = debugRes ? Number(debugRes.count) : 0;

  let cachedTag = null;
  let cachedFetchedAt = null;
  let fallbackReleases = [];
  if (cacheRes && cacheRes.payload) {
    try {
      const parsed = JSON.parse(cacheRes.payload);
      cachedTag = parsed.tag_name || null;
      cachedFetchedAt = cacheRes.fetched_at ? new Date(Number(cacheRes.fetched_at) * 1000).toISOString() : null;
      const recentList = Array.isArray(parsed.recent_releases) ? parsed.recent_releases : [parsed];
      fallbackReleases = recentList
        .filter((r) => r && r.tag_name)
        .map((r) => ({ tag_name: r.tag_name, published_at: r.published_at || null }));
    } catch {
      // Ignore
    }
  }

  let downloads = null;
  let downloadsFetchedAt = 0;
  if (dlCacheRes && dlCacheRes.payload) {
    try {
      downloads = JSON.parse(dlCacheRes.payload);
      downloadsFetchedAt = Number(dlCacheRes.fetched_at) || 0;
    } catch {
      downloads = null;
    }
  }
  const forceRefresh = url.searchParams.get("refresh") === "1";
  const downloadsAge = downloadsFetchedAt > 0 ? Math.max(0, nowSec - downloadsFetchedAt) : Infinity;
  const shouldRefreshDownloads =
    !downloads ||
    downloadsAge > DOWNLOADS_CACHE_TTL_SECONDS ||
    (forceRefresh && downloadsAge > DOWNLOADS_FORCE_REFRESH_COOLDOWN_SECONDS);

  if (shouldRefreshDownloads) {
    const freshDownloads = await fetchDownloadSummaryWithFallback(env, repo, isPrereleaseTag, fallbackReleases);
    if (freshDownloads) {
      const mergedDownloads = env.DB
        ? await persistDownloadSummary(env.DB, freshDownloads, bucket.dayKey, { updateFetchedAt: true })
        : freshDownloads;
      downloads = mergedDownloads || freshDownloads;
      const ipaTotal = Number(downloads?.totals?.ipa) || 0;
      const existingIdx = dlSnapshots.findIndex((s) => s.period_key === bucket.dayKey);
      if (existingIdx >= 0) {
        dlSnapshots[existingIdx].count = ipaTotal;
      } else {
        dlSnapshots.unshift({ period_key: bucket.dayKey, count: ipaTotal });
      }
    }
  }

  const findCount = (rows, key) => {
    const row = rows.find((r) => r.period_key === key);
    return row ? Number(row.count) : 0;
  };

  const yesterdayDate = new Date(now.getTime() - 86400000);
  const yesterdayBucket = getUTCBucket(yesterdayDate);
  const yesterdayKey = yesterdayBucket.dayKey;
  const dayBeforeKey = getUTCBucket(new Date(now.getTime() - 2 * 86400000)).dayKey;
  const lastWeekKey = getUTCBucket(new Date(now.getTime() - 7 * 86400000)).weekKey;

  const todayDau = findCount(daily, bucket.dayKey);
  const yesterdayDau = findCount(daily, yesterdayKey);
  const dayBeforeDau = findCount(daily, dayBeforeKey);
  const currentWau = findCount(weekly, bucket.weekKey);
  const lastWau = findCount(weekly, lastWeekKey);
  const currentMau = findCount(monthly, bucket.monthKey);
  const yesterdayMonthMau = findCount(monthly, yesterdayBucket.monthKey);

  // Rolling 7-UTC-day average across exact calendar days [today-7 .. today-1] (missing days count as 0 once tracking started).
  const completedDays = daily.filter((r) => r.period_key < bucket.dayKey);
  let avg7Dau = null;
  if (completedDays.length > 0) {
    const earliestRecordedKey = completedDays[completedDays.length - 1].period_key;
    let sum7 = 0;
    let coveredDays = 0;
    for (let i = 1; i <= 7; i++) {
      const k = getUTCBucket(new Date(now.getTime() - i * 86400000)).dayKey;
      if (k >= earliestRecordedKey) {
        coveredDays += 1;
        sum7 += findCount(daily, k);
      }
    }
    if (coveredDays > 0) {
      avg7Dau = Number((sum7 / coveredDays).toFixed(1));
    }
  }

  const dauDodPct =
    dayBeforeDau > 0 ? Math.round(((yesterdayDau - dayBeforeDau) / dayBeforeDau) * 100) : null;

  // Match yesterday's DAU against the MAU of yesterday's own UTC month to avoid >100% cross-month spikes on day 1 of a new month.
  const stickinessPct =
    yesterdayMonthMau > 0 && yesterdayDau > 0
      ? Math.min(100, Math.round((yesterdayDau / yesterdayMonthMau) * 100))
      : null;

  const utcSecondsElapsed =
    now.getUTCHours() * 3600 + now.getUTCMinutes() * 60 + now.getUTCSeconds();
  const utcDayProgressPct = Number(((utcSecondsElapsed / 86400) * 100).toFixed(1));
  const utcHoursElapsed = Number((utcSecondsElapsed / 3600).toFixed(1));
  const projectedTodayDau =
    todayDau > 0 && utcHoursElapsed >= 3
      ? Math.round(todayDau / (utcSecondsElapsed / 86400))
      : null;

  let todayIpaDelta = null;
  if (
    dlSnapshots.length >= 2 &&
    dlSnapshots[0].period_key === bucket.dayKey &&
    dlSnapshots[1].period_key === yesterdayKey
  ) {
    const diff = dlSnapshots[0].count - dlSnapshots[1].count;
    if (diff >= 0) todayIpaDelta = diff;
  }

  const summary = {
    utc_now: now.toISOString(),
    current: {
      dau: { key: bucket.dayKey, count: todayDau },
      wau: { key: bucket.weekKey, count: currentWau },
      mau: { key: bucket.monthKey, count: currentMau },
    },
    debug_count: debugCount,
    cached_release: {
      tag_name: cachedTag,
      fetched_at: cachedFetchedAt,
    },
    daily,
    weekly,
    monthly,
    derived: {
      yesterday_dau: { key: yesterdayKey, count: yesterdayDau, dod_pct: dauDodPct },
      last_week_wau: { key: lastWeekKey, count: lastWau },
      avg_7d_dau: avg7Dau,
      utc_hours_elapsed: utcHoursElapsed,
      utc_day_progress_pct: utcDayProgressPct,
      projected_today_dau: projectedTodayDau,
      stickiness_dau_mau_pct: stickinessPct,
      today_ipa_download_delta: todayIpaDelta,
    },
    new_monthly_daily: newMonthlyDaily,
    downloads,
  };

  if (url.searchParams.get("format") === "html") {
    const tokenParam = (url.searchParams.get("token") || "").trim();
    return new Response(renderStatsHTML(summary, tokenParam), {
      status: 200,
      headers: {
        "Content-Type": "text/html; charset=utf-8",
        "Cache-Control": "no-store",
        "Content-Security-Policy":
          "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        "Referrer-Policy": "no-referrer",
        "X-Frame-Options": "DENY",
        "X-Content-Type-Options": "nosniff",
      },
    });
  }

  return jsonResponse(summary, 200, { "Cache-Control": "no-store" });
}

// MARK: - Minimal, High-Signal HTML Dashboard

function formatCNShort(isoStr) {
  if (!isoStr) return "-";
  const d = new Date(isoStr);
  if (Number.isNaN(d.getTime())) return isoStr;
  const cn = new Date(d.getTime() + 8 * 3600 * 1000);
  const pad2 = (n) => String(n).padStart(2, "0");
  return `${pad2(cn.getUTCMonth() + 1)}-${pad2(cn.getUTCDate())} ${pad2(cn.getUTCHours())}:${pad2(cn.getUTCMinutes())}`;
}

function renderDauTrendSVG(dailyDesc, newMonthlyMap, todayKey, avg7) {
  const esc = (s) =>
    String(s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  const rows = dailyDesc.slice(0, 14).reverse();
  if (!rows.length) return `<div class="empty">暂无数据</div>`;

  const W = 720;
  const H = 192;
  const padL = 30;
  const padR = 12;
  const padT = 20;
  const padB = 30;
  const chartW = W - padL - padR;
  const chartH = H - padT - padB;
  const maxVal = Math.max(10, ...rows.map((r) => r.count), avg7 || 0);
  const niceMax = Math.ceil(maxVal / 10) * 10;

  const slotW = chartW / Math.max(1, rows.length);
  const barW = Math.min(28, Math.max(10, slotW * 0.56));
  const yOf = (v) => padT + chartH - (v / niceMax) * chartH;

  const gridLines = [0, 0.5, 1]
    .map((frac) => {
      const val = Math.round(niceMax * frac);
      const y = yOf(val).toFixed(1);
      return `<line x1="${padL}" y1="${y}" x2="${W - padR}" y2="${y}" class="grid-line"/>
        <text x="${padL - 6}" y="${(Number(y) + 3.5).toFixed(1)}" text-anchor="end" class="axis-lbl">${val}</text>`;
    })
    .join("");

  let avgLine = "";
  if (avg7 !== null && avg7 > 0) {
    const ay = yOf(avg7).toFixed(1);
    avgLine = `<line x1="${padL}" y1="${ay}" x2="${W - padR}" y2="${ay}" class="avg-line"/>
      <text x="${W - padR}" y="${(Number(ay) - 5).toFixed(1)}" text-anchor="end" class="avg-lbl">7日均 ${avg7}</text>`;
  }

  let hasAnyNew = false;
  const linePoints = [];
  const bars = rows
    .map((r, idx) => {
      const cx = padL + slotW * idx + slotW / 2;
      const x = (cx - barW / 2).toFixed(1);
      const totalH = Math.max(2, (r.count / niceMax) * chartH);
      const topY = (padT + chartH - totalH).toFixed(1);
      const isToday = r.period_key === todayKey;
      const isMonthStart = r.period_key.endsWith("-01");
      const rawNew = newMonthlyMap.get(r.period_key) || 0;
      const newCount = isMonthStart ? 0 : Math.min(r.count, rawNew);
      if (newCount > 0) hasAnyNew = true;
      const newH = newCount > 0 ? Math.max(2, (newCount / niceMax) * chartH) : 0;
      const newY = (padT + chartH - newH).toFixed(1);

      linePoints.push(`${cx.toFixed(1)},${topY}`);

      return `
        <rect x="${x}" y="${topY}" width="${barW.toFixed(1)}" height="${totalH.toFixed(1)}" rx="5" class="${isToday ? "bar-today" : "bar-ret"}"/>
        ${newH > 0 ? `<rect x="${x}" y="${newY}" width="${barW.toFixed(1)}" height="${newH.toFixed(1)}" rx="4" class="bar-new"/>` : ""}
        <text x="${cx.toFixed(1)}" y="${(Number(topY) - 6).toFixed(1)}" text-anchor="middle" class="pt-lbl">${r.count}</text>
        <text x="${cx.toFixed(1)}" y="${H - 10}" text-anchor="middle" class="axis-lbl">${esc(r.period_key.slice(5))}</text>
      `;
    })
    .join("");

  const polyline =
    linePoints.length >= 2
      ? `<polyline fill="none" points="${linePoints.join(" ")}" class="trend-line"/>`
      : "";

  const legend = hasAnyNew
    ? `<div class="legend"><span><i class="dot ret"></i>活跃</span><span><i class="dot new"></i>本月新设备</span></div>`
    : "";

  return `<svg viewBox="0 0 ${W} ${H}" class="svg-chart" role="img" aria-label="近14天日活">
    ${gridLines}
    ${bars}
    ${avgLine}
    ${polyline}
  </svg>${legend}`;
}

function renderStatsHTML(summary, tokenParam) {
  const esc = (s) =>
    String(s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");

  const d = summary.derived;
  const newMonthlyMap = new Map((summary.new_monthly_daily || []).map((r) => [r.period_key, r.count]));

  const renderBars = (rows) => {
    if (!rows.length) return `<div class="empty">暂无数据</div>`;
    const max = Math.max(1, ...rows.map((r) => Number(r.count)));
    return rows
      .map((r) => {
        const pct = Math.max(5, Math.round((Number(r.count) / max) * 100));
        return `<div class="row">
          <span class="k">${esc(r.period_key)}</span>
          <div class="bar-wrap"><div class="bar" style="width:${pct}%"></div></div>
          <span class="v">${Number(r.count)}</span>
        </div>`;
      })
      .join("");
  };

  const renderDownloadsList = () => {
    const dl = summary.downloads;
    if (!dl || !Array.isArray(dl.releases) || !dl.releases.length) {
      return `<div class="empty">暂无下载数据</div>`;
    }
    const maxIpa = Math.max(1, ...dl.releases.map((r) => r.ipa || 0));
    return dl.releases
      .map((r, idx) => {
        const pct = Math.max(3, Math.round(((r.ipa || 0) / maxIpa) * 100));
        return `<div class="dl-row">
          <div class="dl-ver">
            <strong>${esc(r.tag_name)}</strong>${idx === 0 ? `<span class="tag-new">最新</span>` : ""}
          </div>
          <span class="dl-time">${esc(formatCNShort(r.published_at))}</span>
          <div class="bar-wrap"><div class="bar" style="width:${pct}%"></div></div>
          <span class="dl-num">${r.ipa}</span>
        </div>`;
      })
      .join("");
  };

  const baseQS = tokenParam ? `token=${encodeURIComponent(tokenParam)}` : "";
  const refreshHref = baseQS ? `/stats?${baseQS}&format=html&refresh=1` : `/stats?format=html&refresh=1`;
  const jsonHref = baseQS ? `/stats?${baseQS}` : `/stats`;

  const dodBadge = "";
  const stickBadge = "";

  const dlTotalLabel = summary.downloads
    ? `共 ${summary.downloads.totals.ipa} 次${d.today_ipa_download_delta !== null && d.today_ipa_download_delta > 0 ? ` · 今日 +${d.today_ipa_download_delta}` : ""}`
    : "";

  return `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>PixAP 统计</title>
<style>
  :root {
    color-scheme: light dark;
    --bg:#f2f2f7; --card:#ffffff; --text:#1c1c1e; --sub:#8e8e93;
    --accent:#007aff; --teal:#30b0c7; --orange:#ff9500;
    --purple:#af52de; --track:#e5e5ea; --border:rgba(60,60,67,0.1);
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg:#000000; --card:#1c1c1e; --text:#f5f5f7; --sub:#8e8e93;
      --accent:#0a84ff; --teal:#40c8e0; --orange:#ff9f0a;
      --purple:#bf5af2; --track:#2c2c2e; --border:rgba(255,255,255,0.1);
    }
  }
  * { box-sizing:border-box; }
  body { margin:0; font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC",sans-serif; background:var(--bg); color:var(--text); padding:18px 16px 36px; }
  .wrap { max-width:820px; margin:0 auto; }

  .topbar { display:flex; justify-content:space-between; align-items:center; gap:12px; margin-bottom:14px; }
  .title-group h1 { font-size:21px; font-weight:700; margin:0; letter-spacing:-0.02em; }
  .meta { color:var(--sub); font-size:12px; margin-top:3px; font-variant-numeric:tabular-nums; }
  .actions { display:flex; align-items:center; gap:8px; }
  .debug-pill { font-size:12px; font-weight:600; color:var(--purple); background:rgba(175,82,222,0.13); padding:5px 10px; border-radius:999px; font-variant-numeric:tabular-nums; }
  .btn { text-decoration:none; font-size:12px; font-weight:600; color:#fff; background:var(--accent); padding:5px 12px; border-radius:999px; }

  .summary-strip { display:grid; grid-template-columns:repeat(4,1fr); background:var(--card); border-radius:16px; border:1px solid var(--border); margin-bottom:14px; overflow:hidden; }
  @media (max-width:560px) { .summary-strip { grid-template-columns:repeat(2,1fr); } }
  .stat-cell { padding:12px 16px; border-right:1px solid var(--border); }
  .stat-cell:last-child { border-right:none; }
  @media (max-width:560px) {
    .stat-cell:nth-child(2) { border-right:none; }
    .stat-cell:nth-child(1), .stat-cell:nth-child(2) { border-bottom:1px solid var(--border); }
  }
  .stat-cell .label { font-size:11.5px; color:var(--sub); }
  .stat-cell .num { font-size:24px; font-weight:700; margin-top:2px; font-variant-numeric:tabular-nums; letter-spacing:-0.02em; }
  .stat-cell.accent .num { color:var(--accent); }

  .panel { background:var(--card); border-radius:16px; padding:16px 18px; margin-bottom:14px; border:1px solid var(--border); }
  .panel-head { display:flex; justify-content:space-between; align-items:baseline; gap:8px; margin-bottom:12px; }
  .panel h2 { font-size:15px; font-weight:700; margin:0; }
  .panel-sum { font-size:12.5px; font-weight:600; color:var(--sub); font-variant-numeric:tabular-nums; }

  .svg-chart { width:100%; height:auto; display:block; overflow:visible; }
  .grid-line { stroke:var(--border); stroke-width:1; }
  .avg-line { stroke:var(--orange); stroke-width:1.4; stroke-dasharray:4 4; }
  .avg-lbl { fill:var(--orange); font-size:10.5px; font-weight:600; }
  .axis-lbl { fill:var(--sub); font-size:10.5px; font-variant-numeric:tabular-nums; }
  .pt-lbl { fill:var(--text); font-size:10.5px; font-weight:600; font-variant-numeric:tabular-nums; }
  .bar-ret { fill:var(--accent); opacity:0.86; }
  .bar-new { fill:var(--teal); }
  .bar-today { fill:var(--accent); opacity:0.35; }
  .trend-line { stroke:var(--accent); stroke-width:2; stroke-linecap:round; stroke-linejoin:round; opacity:0.4; }
  .legend { display:flex; gap:14px; font-size:11.5px; color:var(--sub); margin-top:6px; }
  .dot { display:inline-block; width:8px; height:8px; border-radius:2.5px; margin-right:5px; vertical-align:-0.5px; }
  .dot.ret { background:var(--accent); }
  .dot.new { background:var(--teal); }

  .grid-2 { display:grid; grid-template-columns:repeat(2,1fr); gap:14px; }
  @media (max-width:600px) { .grid-2 { grid-template-columns:1fr; } }
  .row { display:grid; grid-template-columns:84px 1fr 44px; align-items:center; gap:10px; margin:7px 0; font-size:13px; }
  .k { color:var(--sub); font-variant-numeric:tabular-nums; }
  .v { text-align:right; font-weight:600; font-variant-numeric:tabular-nums; }
  .bar-wrap { height:9px; background:var(--track); border-radius:999px; overflow:hidden; }
  .bar { height:100%; background:var(--accent); border-radius:999px; }

  .dl-row { display:grid; grid-template-columns:108px 86px 1fr 48px; align-items:center; gap:10px; padding:7px 0; border-bottom:1px solid var(--border); font-size:13px; }
  .dl-row:last-child { border-bottom:none; padding-bottom:2px; }
  .dl-ver { display:flex; align-items:center; gap:5px; font-variant-numeric:tabular-nums; }
  .tag-new { font-size:10px; font-weight:600; color:var(--accent); background:rgba(0,122,255,0.14); padding:1px 5px; border-radius:999px; }
  .dl-time { font-size:12px; color:var(--sub); font-variant-numeric:tabular-nums; }
  .dl-num { text-align:right; font-weight:700; font-variant-numeric:tabular-nums; }
  @media (max-width:520px) {
    .dl-row { grid-template-columns:96px 1fr 44px; }
    .dl-time { display:none; }
  }

  .empty { color:var(--sub); font-size:13px; }
  .foot { text-align:right; margin-top:4px; }
  .foot a { color:var(--sub); font-size:11.5px; text-decoration:none; }
</style>
</head>
<body>
<div class="wrap">
  <div class="topbar">
    <div class="title-group">
      <h1>PixAP 统计</h1>
      <div class="meta">${esc(summary.cached_release.tag_name || "-")} · ${esc(formatCNShort(summary.utc_now))}</div>
    </div>
    <div class="actions">
      <span class="debug-pill">调试 ${summary.debug_count}</span>
      <a class="btn" href="${esc(refreshHref)}">刷新</a>
    </div>
  </div>

  <div class="summary-strip">
    <div class="stat-cell">
      <div class="label">今日日活 · ${esc(summary.current.dau.key.slice(5))}</div>
      <div class="num">${summary.current.dau.count}</div>
    </div>
    <div class="stat-cell">
      <div class="label">昨日日活 · ${esc(d.yesterday_dau.key.slice(5))}</div>
      <div class="num">${d.yesterday_dau.count}</div>
    </div>
    <div class="stat-cell">
      <div class="label">本周周活 · ${esc(summary.current.wau.key.slice(5))}</div>
      <div class="num">${summary.current.wau.count}</div>
    </div>
    <div class="stat-cell accent">
      <div class="label">本月月活 · ${esc(summary.current.mau.key)}</div>
      <div class="num">${summary.current.mau.count}</div>
    </div>
  </div>

  <div class="panel">
    <div class="panel-head"><h2>近 14 天日活</h2></div>
    ${renderDauTrendSVG(summary.daily, newMonthlyMap, summary.current.dau.key, d.avg_7d_dau)}
  </div>

  <div class="grid-2">
    <div class="panel">
      <div class="panel-head"><h2>周活 (WAU)</h2></div>
      ${renderBars(summary.weekly)}
    </div>
    <div class="panel">
      <div class="panel-head"><h2>月活 (MAU)</h2></div>
      ${renderBars(summary.monthly)}
    </div>
  </div>

  <div class="panel">
    <div class="panel-head">
      <h2>版本 IPA 下载量</h2>
      <span class="panel-sum">${esc(dlTotalLabel)}</span>
    </div>
    ${renderDownloadsList()}
  </div>

  <div class="foot"><a href="${esc(jsonHref)}">JSON</a></div>
</div>
</body>
</html>`;
}
