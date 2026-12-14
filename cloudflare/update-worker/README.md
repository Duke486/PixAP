# PixAP Anonymous Update Worker

`https://update.duke486.com` 的开源服务端源码（零运行时依赖、源码精简可完整审计）。

## 隐私保证

- **不读取、不哈希、不记录、不存储**任何客户端 IP、设备 ID、账号、Cookie 或 `User-Agent`。
- 数据库表 `active_counts` 仅包含三列：`(period_type, period_key, count)`，物理上无法存储任何可识别用户身份的字段。
- 客户端仅在开启「允许将我计入APP用户量」时，于每个 UTC 日 / ISO 周 / 月首次检查更新附带 `?f=d` / `dw` / `dwm`；同一周期内的后续检查不携带参数；关闭开关后客户端完全不请求本服务。

## 端点

- `GET /latest.json`：缓存并返回 GitHub Releases 元数据与近期多语言更新日志；可选 `?f=d|w|m` 仅对日/周/月整型计数器 `+1`，可选 `?debug=1` 仅累加独立调试次数（不计入真实活跃用户）。
- `GET /stats`：需携带 `Authorization: Bearer <STATS_TOKEN>` 或 `?token=<STATS_TOKEN>`，用于只读查看上述日/周/月计数与公开 GitHub Release 下载量（加 `&format=html` 可在浏览器浏览）。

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
