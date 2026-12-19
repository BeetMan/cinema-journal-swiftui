# 同步协议规范

**版本：** schema 4（无影院校正时沿用 schema 3）
**参考实现：** `movie-tracker`（TypeScript）→ `src/lib/records.ts`

---

## 远端文件

WebDAV 服务器上只有一个文件：

```
<用户填的 WebDAV 根地址>/movie-tracker/snapshot.json.enc
```

## 加密信封格式

文件内容是 JSON 文本，格式：

```json
{ "v": 1, "iter": 210000, "salt": "<base64>", "iv": "<base64>", "data": "<base64>" }
```

- 派生算法：PBKDF2-SHA256，`iter` 轮（当前 210,000）
- 密钥：AES-256-GCM
- `data`：`ciphertext ‖ tag`（16-byte GCM 认证标签附在密文末尾）
- `salt`：16 字节随机，每次加密重新生成
- `iv`（nonce）：12 字节随机，每次加密重新生成

## 明文结构（SyncPayload）

解密后的 JSON：

```json
{
  "schema": 4,
  "records": [ <MovieRecord>, ... ],
  "tombstones": [ <Tombstone>, ... ],
  "posters": { "<title|year>": <PosterEntry>, ... },
  "cinemaCorrections": { "<城市>\n<影院名>": <CinemaCorrection>, ... }
}
```

### MovieRecord

```json
{
  "id": "<UUID>",
  "title": "片名",
  "date": "YYYY.MM.DD",
  "format": "IMAX 2D",
  "cinema": "影院名",
  "hall": "影厅",
  "seat": "座位",
  "price": 65.0,
  "currency": "CNY",
  "note": null,
  "special": null,
  "region": "北京",
  "year": 2024,
  "updatedAt": 1700000000000
}
```

- `date`：`YYYY.MM.DD`，日未知时末位为 `?`（如 `2024.07.?`）
- `price`：浮点数或 null
- `currency`：`CNY`/`HKD`/`MOP`/`TWD`/`USD`/`EUR`/`JPY`/`KRW`，缺省视为 CNY
- `updatedAt`：毫秒时间戳，0 表示旧数据迁移来的

### Tombstone

```json
{ "id": "<UUID>", "deletedAt": 1700000000000 }
```

### PosterEntry

```json
{
  "match": { "id": 12345, "poster": "/abc.jpg", "title": "...", "year": 2024 },
  "updatedAt": 0
}
```

- `match`：`null` 表示搜过但没找到 / 用户清除了匹配
- `updatedAt`：0 = 自动匹配，> 0 = 用户手动选过（优先级最高）

### CinemaCorrection

```json
{
  "location": { "name": "万达影城", "address": "东莞市万江街道", "latitude": 23.0, "longitude": 113.0 },
  "updatedAt": 1700000000000
}
```

键由记录的城市和影院名以换行符分隔。坐标来自 MapKit，地址可留空。仅保存用户确认的地图候选或手动标点。恢复自动匹配时省略 `location`，保留毫秒时间戳，防止旧设备恢复已经清除的位置。按键合并，较新的校正生效，时间相同保留远端值。

旧快照缺少 `cinemaCorrections` 时视为空。存在校正或清除记录时写入 schema 4，旧版客户端读取后中止同步。普通 JSON 和 CSV 仅包含观影记录。

## 合并规则

```
mergeSnapshots(a, b):
  同一 id 的记录取 updatedAt 最大的一方
  updatedAt 相同时：JSON 序列化字典序大的一方胜出（确定性平局裁决）
  deletedAt >= updatedAt 时该记录视为已删除

mergePosterEntries(a, b):
  同一 key 取 updatedAt 最大的一方
  updatedAt 相同时：match 非 null 的一方胜出
```

远端快照作为第一个参数，海报和影院校正在时间相同时沿用远端结果。

## 同步流程

1. `MKCOL movie-tracker/`（已存在返回 405，正常）
2. `GET movie-tracker/snapshot.json.enc`
   - 404 → 视为空快照
   - 200 → 解密 → 解析为 SyncPayload
3. `mergeSyncPayloads(remote, local)` → merged
4. 若 merged ≠ remote（内容指纹变化）→ 加密 → `PUT`
5. 更新本地存储为 merged
