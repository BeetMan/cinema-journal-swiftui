# 影见 · Cinema Journal

原生 iOS / iPadOS SwiftUI 观影记录应用，记录每一场电影的片名、影院、影厅、制式、座位、票价与备注，并与网页版 [movie-tracker](https://github.com/BeetMan/movie-tracker) 保持数据互通。

## 主要功能

- **双视图浏览与转场**：首页支持「海报墙 / 票根卡片」切换、年份分组、右侧时间轴、撕票与海报一镜到底转场，以及宽屏轮播 / 放映模式。
- **观影地图**：点首页「座城市」查看城市分布，点地图标记或城市列表查看当地影院与场次。进入城市后按城市名和影院名通过系统地图服务匹配分店，可从候选中选择、手动标点或恢复自动匹配。自动匹配结果只缓存在本机，无需定位权限。手动校正和清除操作随 WebDAV 和完整备份保存，首次校正后各同步端需支持 schema 4。
- **搜索与多维筛选**：原生 `.searchable` 空格分词搜索，支持叠加年份、地区、制式、影院、有票根原图筛选与多种排序；结果页直接复用首页的海报墙 / 票根卡片布局并可快捷切换视图。
- **电影票识别与分享扩展**：支持相册选图、相机扫描、剪贴板粘贴与系统分享扩展（`YingJianShare`，「影见识票」），内置本地 OCR / 规则解析与可选大模型识别，自动隐藏条码并支持票根原图本地留档。
- **制式与院线 Logo 体系**：内置 18 枚制式/特效厅 Logo 与 31 枚院线 Logo；`2D`/`3D` 独立徽章展示，杜比影院系列优先展示影厅标，杜比（`2019.11.15`）与万达（`2026.04.20`）均按观影日期自动切换新老品牌标；兼容 IMAX 激光/氙灯/GT 胶片及球幕、环幕、飞行影院、35mm/70mm 胶片等特殊格式。
- **统计与分享导出**：年度观影统计页（左右滑动切年份、各月趋势、消费统计、观影日历热力图、重看排行）、单场票根分享卡与年度报告长图导出。
- **同步、清理与离线备份**：支持 WebDAV 加密同步（含删除撤销与墓碑同步，以及默认关闭、需手动开启的 TMDB / OMDb Key 同步，`schema 5`）、影院合并与片名纠错、JSON / CSV 导入导出及离线备份（与网页版共用 `yingjian-backup` 格式，含删除标记、影院校正、海报匹配缓存与本机设置及明文 TMDB / OMDb Key，不含云端 AI 视觉识别 Key、同步密钥和本机票根原图）。
  - 关闭 Key 同步会保留网盘上已有的 Key。要从同步设备中删除 Key，请在开启同步时清空对应输入框并完成同步。导入完整备份时，合并和替换都会恢复文件中的非空 TMDB / OMDb Key。
  - WebDAV 首次创建快照使用 `If-None-Match: *`，更新时通过 `If-Match` 回传下载时的强 ETag。坚果云（`dav.jianguoyun.com`）返回的单个无引号版本号会原样回传。遇到并发写入会重新下载合并，最多尝试三次。已有快照缺少可用版本号时停止覆盖。多端使用时请一并更新客户端和网页同步代理。

## 目录结构

```text
cinema-journal-swiftui/
├── Package.swift                 # MovieTrackerCore Swift Package（iOS 17+ / macOS 14+）
├── project.yml                   # XcodeGen 工程配置（YingJian + YingJianShare）
├── Sources/MovieTrackerCore/     # 纯逻辑核心层（模型、规则、统计、OCR、同步、筛选、导入导出）
├── Tests/MovieTrackerCoreTests/  # 单元测试
├── YingJian/                     # 主应用（SwiftUI 界面、状态、本地存储、内置 Logo 资源）
└── YingJianShare/                # 系统分享扩展（App Group: group.app.yingjian）
```

## 环境与运行

- **依赖**：Xcode 26+（含 iOS 26 SDK）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、iOS 17.0+。
- **生成工程**：

```bash
xcodegen generate
open YingJian.xcodeproj
```

- **运行核心层测试**：

```bash
swift test
```

- **真机构建注意点**：`YingJian` 与 `YingJianShare` 使用 App Group `group.app.yingjian`，在命令行构建时需按你的开发者团队调整 `project.yml` 中的 `DEVELOPMENT_TEAM` / Bundle ID，并携带 `-allowProvisioningUpdates`。

## 说明

- `YingJian.xcodeproj` 已加入 `.gitignore`，改动工程结构后请编辑 `project.yml` 并重新执行 `xcodegen generate`。
- 内置的制式与院线 Logo 均仅用于个人观影记录界面识别，对应商标归各自权利人所有。
