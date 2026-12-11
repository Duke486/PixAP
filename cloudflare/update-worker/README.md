# PixAP Anonymous Update Worker

`https://update.duke486.com` 的开源服务端源码（零运行时依赖、单文件可完整审计）。

## 隐私保证

- **不读取、不哈希、不记录、不存储**任何客户端 IP、设备 ID、账号、Cookie 或 `User-Agent`。
- 数据库表 `active_counts` 仅包含三列：`(period_type, period_key, count)`，物理上无法存储任何可识别用户身份的字段。
- 客户端仅在开启「允许将我计入APP用户量」时，于每个 UTC 日 / ISO 周 / 月首次检查更新附带 `?f=d` / `dw` / `dwm`；同一周期内的后续检查不携带参数；关闭开关后客户端完全不请求本服务。

## 端点

- `GET /latest.json`：返回与 GitHub Releases 兼容的最新版元数据 JSON（边缘 + D1 5 分钟缓存，自动降级至 Atom 与网页通道；自动汇总最近最多 6 个稳定版写入 `recent_releases`，并抓取各版本附带的 `release-notes.json` 内联为 `localized_bodies`，供客户端按本地语言一次展示当前与近期 5 个版本更新日志，无需上传语言偏好）；可选 `?f=d|w|m` 异步累加对应 UTC 周期计数，或 `?debug=1` 仅累加独立的调试测试计数（不影响真实 DAU/WAU/MAU）。
- `GET /stats`：需携带 `Authorization: Bearer <STATS_TOKEN>` 或 `?token=<STATS_TOKEN>`（附 `&format=html` 可在浏览器中直接查看图表，含 DAU / WAU / MAU 及独立「调试测试次数」）。

## 部署命令

```bash
cd cloudflare/update-worker
npm install
npx wrangler login
npx wrangler d1 create pixap-update-db
# 将返回的 database_id 填入 wrangler.toml
npm run db:migrate
npx wrangler secret put STATS_TOKEN
npm run deploy
```
