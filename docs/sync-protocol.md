# 同步协议规范

**版本：** schema 5（无 `apiKeys` 时回退为 schema 4；同时无影院校正时沿用 schema 3）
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
  "schema": 5,
  "records": [ <MovieRecord>, ... ],
  "tombstones": [ <Tombstone>, ... ],
  "posters": { "<title|year>": <PosterEntry>, ... },
  "cinemaCorrections": { "<城市>\n<影院名>": <CinemaCorrection>, ... },
  "apiKeys": {
    "tmdb": { "value": "<TMDB API Key>", "updatedAt": 1700000000000 },
    "omdb": { "value": "<OMDb API Key>", "updatedAt": 1700000000000 }
  }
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

旧快照缺少 `cinemaCorrections` 时视为空。有校正或清除记录时至少使用 schema 4，旧版客户端读取后中止同步。普通 JSON 和 CSV 仅包含观影记录。

### SyncedAPIKeys（可选，schema 5）

```json
{
  "tmdb": { "value": "<Key 或空串>", "updatedAt": 1700000000000 },
  "omdb": { "value": "<Key 或空串>", "updatedAt": 1700000000000 }
}
```

- 「同步 TMDB / OMDb Key」默认关闭。同步时保留远端现有的 `apiKeys`，本机不保存收到的 Key，也不上传本机 Key。云端 AI 识别 Key、WebDAV 密码和加密口令始终不参与同步。
- 开启时以本机非空 Key 和 `updatedAt: 0` 参与合并，空值跳过。更换 WebDAV 地址或用户名后，旧账号的同步时间戳和清空标记不再沿用。
- 启用同步后，编辑和导入只为实际改变的 Key 更新时间戳。主动清空时保留 `value: ""` 和清空时间，以便其他设备同步删除。
- 有任一 Key 或清空标记时使用 schema 5，旧版客户端读取后中止同步。没有这些字段时按影院校正情况回退到 schema 4 或 3。

### 完整离线备份

两端共用 `yingjian-backup` 版本 1。备份使用 schema 3 或 4，省略顶层 `apiKeys`。本机非空的 TMDB 和 OMDb Key 以明文分别写入 `settings.tmdbKey`、`settings.omdbKey`，与同步开关无关。合并和替换均只恢复文件中非空的 Key。备份不含云端 AI 识别 Key、WebDAV 密码和加密口令。

## 合并规则

```
mergeSnapshots(a, b):
  同一 id 的记录取 updatedAt 最大的一方
  updatedAt 相同时：JSON 序列化字典序大的一方胜出（确定性平局裁决）
  deletedAt >= updatedAt 时该记录视为已删除

mergePosterEntries(a, b):
  同一 key 取 updatedAt 最大的一方
  updatedAt 相同时：match 非 null 的一方胜出

mergeSyncedAPIKeys(a, b):
  tmdb / omdb 各自取 updatedAt 最大的一方
  updatedAt 相同时：value 非空的一方胜出；均非空或均为空时取 a（远端）
```

远端快照作为第一个参数，海报、影院校正和 API Key 在时间相同时沿用远端结果。

## 同步流程

1. `MKCOL movie-tracker/`（已存在返回 405，正常）
2. `GET movie-tracker/snapshot.json.enc`
   - 404 → 视为空快照
   - 200 → 解密 → 解析为 SyncPayload
3. `mergeSyncPayloads(remote, local)` → merged
4. 若合并结果与远端相同，跳过写入。否则加密后 `PUT`，首次创建使用 `If-None-Match: *`，更新时使用 `If-Match` 和下载时取得的强 ETag。仅对坚果云（`dav.jianguoyun.com`）接受单个无引号的版本号，原样作为 `If-Match` 的值，不补引号。已有文件的版本号缺失、为弱标签、通配符或多个标签时停止覆盖。
5. 若收到 412，从下载开始重新合并，最多尝试三次。
6. 合并同步期间的本地修改。仅在本机启用 Key 同步时应用对应的 Key。
