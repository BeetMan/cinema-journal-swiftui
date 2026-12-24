# 影见的票根、海报墙与转场性能

**Android 先测有图时的文字封面排版，鸿蒙先测静止票根的两次异形裁切。** 两端都已有长列表复用。这两处是从源码中选出的实验点，收益要在各自设备上确认。一次改一项，比较慢帧耗时，再检查画面和手势。

## 从 iPhone Air 上看到了什么

同一台 iPhone Air、单列票根、开启「优先高刷新率」。两版各取一段连续滑动 10 秒的真机记录，Build 17 用第二轮，第一轮连续滑动只有 5.33 秒。

| 真机指标 | Build 16 | Build 17 |
| --- | ---: | ---: |
| 平均帧率 | 102.0 fps | 113.9 fps |
| 约 8.33 ms 的帧间隔占比 | 84.10% | 96.49% |
| 每帧离屏渲染次数 P50 | 205 | 31 |
| 渲染阶段耗时 P95 | 9.74 ms | 6.70 ms |
| 应用更新耗时 P95 | 10.29 ms | 6.95 ms |
| 卡顿次数 / 累计卡顿时间 | 7 / 66.69 ms | 2 / 16.67 ms |
| 最长帧间隔 | 58.35 ms | 75.03 ms |

最明确的变化是**票面合成开销下降**。[票根卡片][i-ticket] 把文字、Logo 和海报合在一起裁切一次，阴影只跟随纸张轮廓。换图、暂时隐藏封面时，投影轮廓不变。第一轮短测也观察到离屏次数 P50 为 31，但取前 5 秒的平均帧率为 105.8 fps，低于 Build 16 对应的 108.4 fps。手滑速度有差异，最长帧仍须单独追踪。

同一 Build 16 关闭和开启高刷的两段 10 秒记录分别为 96.3 和 102.0 fps，渲染耗时 P95 仍有 9.90 和 9.74 ms。把高刷偏好固定住再改卡片，可以分清调度变化和每帧工作量变化。滚动、惯性减速、跟手返回、松手回弹都要覆盖，最后一个动作结束后释放高刷请求。

### 列表更新与转场

下面是 Build 18 中两组改动的 **Release 模拟器** 数据。票根以 Build 17 为基线，海报墙以已含票根优化的版本为基线。每种布局各跑四轮相同轨迹，分别取每轮指标的中位数。每步采样间隔约 16.67 ms，表内是主线程消耗的 CPU 时间，不能据此推算真机帧率。

| 场景 | 优化前 | 优化后 |
| --- | ---: | ---: |
| 单列票根滚动 P95 | 10.92 ms | 9.50 ms |
| 单列票根滚动 P99 | 14.67 ms | 11.58 ms |
| 海报墙滚动均值 | 4.08 ms | 4.02 ms |
| 海报墙滚动 P95 | 10.69 ms | 9.65 ms |
| 海报墙快滑 P95 | 9.35 ms | 8.37 ms |
| 海报墙停稳后每步均值 | 0.70 ms | 0.24 ms |

- **新行出现。** 海报墙用 720 条合成记录，每 8 条里有 7 条使用已缓存图片，1 条为文字封面。四轮每轮取最慢的 5%，共 84 个采样，全部伴随海报格 `body` 计算。有格子更新时平均 7.78 ms，无更新时 2.32 ms。排查时从慢帧对应的那一行入手，分开看文字测量、图片首次显示、布局和合成。
- **缓存命中。** [海报视图][i-art] 优先读内存缓存。命中后不再订阅加载状态，离屏释放图片也不会为同一张图重算视图。跟踪相同 47 条记录，海报视图计算从 130 次降到 47 次。单列票根直接排一张，[制式和价格][i-label] 解析一次，供不同宽度的候选排版共用。
- **停稳后的活动。** [制式标签][i-marquee] 用显示文字本身判断溢出。只有长标签才挂滚动层，保留停顿、速度和边缘渐隐，用系统插值移动，离屏后停止。混合制式停稳约 2 秒，旧版逐帧闭包执行 240 次，新版滚动层 `body` 只执行 1 次。这是两种更新路径的计数，动画仍在显示。
- **进入和返回。** [转场定位组件][i-anchor] 单独读取海报显隐状态。点开同一部影片、下拉返回，整格 `body` 额外计算分别从 24、96 次降至 0 次。海报仍要跟手移动并更新落点。只看坐标回调数会误判优化效果，应同时对照主线程耗时和落点准确性。

## Android · Jetpack Compose

[首页][a-home] 已用 `LazyColumn`、稳定行键和 `contentType` 区分年份与影片行。[票根][a-paper] 已按纸张轮廓裁切，条码与虚线用 `drawWithCache`。两端共享的 [Rust 片库][core-film] 已提供短日期、制式简称、票号和文字海报内容。保留这些已有实现。

**先测缓存命中的海报。** [Poster][a-poster] 总是挂上 `posterLettering`，`drawWithCache` 会为文字底图构造 `StaticLayout`，上面再盖 [CoverImage][a-cover]。在图片已驻留内存的快速回滑中，记录新格创建时的排版次数、绘制 P95 和 GPU P95。实验版让同一个 `rememberCover` 结果决定显示图片或文字。确认图片已可画且能覆盖底图时才跳过文字排版，保留渐变、待看角标和读屏摘要。复测无图、失败、小图换大图、转场中换图。若节省的排版时间被额外重组抵消，保留原结构。[Compose 绘制缓存说明][android-draw]

**手势只更新需要移动的图层。** [DetailExit][a-exit] 已用页面、场次 ID 和轮播标记区分来源，在 `graphicsLayer` 中控制显隐。[撕票][a-tear] 在绘制阶段读取进度。检查预览、取消、松手三段里相邻行的重组次数，连续位移留在绘制层，提交返回后才调整列表。首页用 [basicMarquee][a-tile]，搜索和影院页调用时沿用静止的默认值。测长标签要在首页触发。[Compose 状态读取阶段][android-phase]

## HarmonyOS NEXT · ArkUI

[首页][h-home] 和 [搜索结果][h-search] 已用 `List`、`Repeat.virtualScroll()` 和业务键，`cachedCount(3)` 设在 `List` 上。[轮播][h-hero] 已根据可见性、前后台和详情状态暂停。保留这些条件。只有跟踪显示快速滑动时来不及创建新行，才单独调整预加载行数，并记录内存峰值。[ArkUI Repeat 说明][h-repeat]

**先测静态票根。** [TicketCard][h-ticket] 的票身和副券各调用一次 `paperCut` 和 `clipShape`，外层投影。用 DevEco Profiler 选中刚有新行出现的慢帧，对照 App Frame 和 RS Frame。

- App 侧主要耗在路径构造时，先按票身或副券的宽高、缺口和屏幕密度复用几何数据。横竖屏切换、大字号、价格换行后，路径必须跟着实际尺寸更新。
- RS 或 GPU 合成耗时高时，试验整张票纸只投影和裁切一次，撕票时再分两片。观察按下首帧、取消回弹和收尾帧，避免临时建层导致起手停顿。两种改动分开测。

**图片复用。** [CoverImage][h-cover] 在路径或尺寸变化时清空 `source`，用任务序号拦住旧结果。[图片加载][h-loader] 会查本地多种尺寸，再按需下载。统计回滑时的文件查询次数、文字封面停留时间和图片显示后的重复排版。切换场次必须隔离旧图，同一路径升级分辨率时可先留已显示的小图。

**详情显隐。** [LibraryTile][h-tile] 读取 `lifting`、`tearing` 和详情状态。选中一部电影，分别统计来源格和相邻格的更新。只在确认片名和标签跟着刷新时缩小读取范围。保留 [TicketFlight][h-flight] 对可见落点的检查，缓存区里的格子不能充当屏幕上的落点。

## 两端复测

从各自仓库根目录运行。两套脚本都安装、测量并卸载独立的 `.benchmark` 包，已有 1,000 和 5,000 场合成片库。改动版把输出文件换成 `build/candidate.json`，保留基线。

| 环境 | 采样命令 | 优先看什么 |
| --- | --- | --- |
| [Android 12 及以上真机][a-guide]，已设置 `ANDROID_SERIAL` | `python3 scripts/measure.py "$ANDROID_SERIAL" --output build/baseline.json` | [Performance.kt][a-metrics] 的 `withinDeadline / frames`、`p95Ms`、`gpuP95Ms`、`layoutP95Ms`、`drawP95Ms` |
| [鸿蒙真机][h-guide]，`OHOS_DEVICE` 为设备 ID，`SIGNED_BENCHMARK_HAP` 为对应版本的已签名测量包路径 | `python3 scripts/measure.py --hap "$SIGNED_BENCHMARK_HAP" --output build/baseline.json` | [Benchmark.ets][h-metrics] 的 `vsyncP95Ms`、`layoutP95Ms`、`peakPssKiB`。模拟器可去掉 `--hap` 及其参数 |

[P1.7 的 5,000 场基准][core-report] 使用文字封面。Android 真机 PKJ110 上，海报墙和票根在 16.67 ms 内完成的帧分别占 99.03% 和 99.42%，总耗时 P95 分别为 12.58 和 12.43 ms。鸿蒙模拟器两种布局的重绘间隔 P95 均为 15.96 ms，取六段中最高值。前者合并六段计算帧耗时，后者按段计算重绘间隔，两组数字不能直接比较。

**补一组有图的对照。** 保留纯文字基准，另备相同顺序的片库，每 8 条里 7 条配本地海报、1 条保留文字。首次滑到新行看解码，立刻沿原路回滑看内存命中，停稳两秒看持续更新。若只在首次滑动变慢，先查图片尺寸与解码线程。若回滑仍慢，查命中缓存后是否还在排版文字、查文件或刷新整行。以上场景需单独采样。交替跑基线和改动版，保持设备、实际刷新率、温度和滑动轨迹相近，分开记录慢滑和快滑的样本数、P95、最长帧和峰值内存。

**高刷判读。** 60、90、120 Hz 的单周期分别约为 16.67、11.11、8.33 ms。[iOS 提帧请求][i-rate] 和显示回调只能说明应用何时请求更新。Android 报告中的 `withinFrameBudget` 与鸿蒙的 `within16667us` 都使用固定 16.67 ms 门槛。Android 结合每帧的 [FrameMetrics.DEADLINE][android-frame] 和实际呈现间隔判断。鸿蒙的相邻重绘间隔可用于定位异常，再用 [DevEco Profiler Frame][h-frame] 和 [Present Fence][h-present] 确认上屏。各端在同机、同指标下比较。

**视觉和交互验收。** 静态画面对照深浅色、长短制式、文字海报、票根缺口、阴影和详情渐变。动效在正常速度下分别从轮播、列表、搜索和影院页进入。进场未结束时点顶栏或下拉，手势取消后再返回，松手立刻点相邻影片。检查首页无误触、落点跟随当前场次、原位置可点、无双海报和闪白。再测宽屏换列、大字号、减弱动态效果和读屏。Android 可复用 [PredictiveBackTest][a-gestures]，鸿蒙从 [布局和返回用例][h-tests] 补充中断手势。

[i-ticket]: https://github.com/Cinema-Journal-App/cinema-journal-swiftui/blob/4db4adbd310de60324649d568bdf35ff9c034555/YingJian/Design/TicketCard.swift#L42-L69
[i-art]: https://github.com/Cinema-Journal-App/cinema-journal-swiftui/blob/4db4adbd310de60324649d568bdf35ff9c034555/YingJian/Design/PosterArt.swift#L67-L106
[i-label]: https://github.com/Cinema-Journal-App/cinema-journal-swiftui/blob/4db4adbd310de60324649d568bdf35ff9c034555/YingJian/Design/TicketCard.swift#L158-L189
[i-marquee]: https://github.com/Cinema-Journal-App/cinema-journal-swiftui/blob/4db4adbd310de60324649d568bdf35ff9c034555/YingJian/Views/HomeView.swift#L454-L536
[i-anchor]: https://github.com/Cinema-Journal-App/cinema-journal-swiftui/blob/4db4adbd310de60324649d568bdf35ff9c034555/YingJian/Design/TicketTransition.swift#L60-L85
[i-rate]: https://github.com/Cinema-Journal-App/cinema-journal-swiftui/blob/4db4adbd310de60324649d568bdf35ff9c034555/YingJian/Design/RefreshRate.swift#L68-L112
[a-home]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/main/kotlin/app/yingjian/android/Home.kt#L334-L396
[a-paper]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/main/kotlin/app/yingjian/android/Tickets.kt#L110-L174
[a-poster]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/main/kotlin/app/yingjian/android/Tickets.kt#L39-L76
[a-cover]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/main/kotlin/app/yingjian/android/FilmSection.kt#L33-L51
[a-exit]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/main/kotlin/app/yingjian/android/DetailExit.kt#L183-L220
[a-tear]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/main/kotlin/app/yingjian/android/TicketMotion.kt#L40-L76
[a-tile]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/main/kotlin/app/yingjian/android/Tickets.kt#L84-L106
[a-metrics]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/benchmark/kotlin/app/yingjian/android/Performance.kt#L86-L101
[a-guide]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/docs/development.md#性能采样
[a-gestures]: https://github.com/Cinema-Journal-App/cinema-journal-android/blob/94718f6b5750b1aaa891e5594e96f63b77e32af9/app/src/androidTest/kotlin/app/yingjian/android/PredictiveBackTest.kt
[h-home]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/components/Home.ets#L150-L194
[h-search]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/components/SearchPage.ets#L260-L284
[h-hero]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/components/Hero.ets#L78-L112
[h-ticket]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/components/Ticket.ets#L77-L146
[h-cover]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/components/Poster.ets#L8-L76
[h-loader]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/model/FilmCatalog.ets#L260-L285
[h-tile]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/components/Home.ets#L270-L301
[h-flight]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/entry/src/main/ets/components/TicketMotion.ets#L1-L59
[h-metrics]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/probe/Benchmark.ets#L56-L103
[h-guide]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/docs/development.md#性能采样
[h-tests]: https://github.com/Cinema-Journal-App/cinema-journal-arkui/blob/c7c79afe5728c692d149b3fed5a9ac6f7846e63b/scripts/test_ui.py#L129-L210
[core-film]: https://github.com/Cinema-Journal-App/cinema-journal-core/blob/cf6cc963a86cf6a78470d9e0fd541e38218c2e08/crates/yingjian-core/src/models/library.rs#L288-L366
[core-report]: https://github.com/Cinema-Journal-App/cinema-journal-core/blob/cf6cc963a86cf6a78470d9e0fd541e38218c2e08/docs/p1.7/README.md#两种布局各滚动六次
[android-phase]: https://developer.android.com/develop/ui/compose/performance/phases
[android-draw]: https://developer.android.com/develop/ui/compose/graphics/draw/modifiers#drawwithcache
[android-frame]: https://developer.android.com/reference/android/view/FrameMetrics#DEADLINE
[h-frame]: https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-insight-session-frame/
[h-present]: https://developer.huawei.com/consumer/cn/doc/doccenter-dev-faq/faqs-performance-53
[h-repeat]: https://developer.huawei.com/consumer/cn/doc/HarmonyOS-references/ts-rendering-control-repeat/
