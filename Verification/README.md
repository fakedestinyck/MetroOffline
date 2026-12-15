# MetroOffline · 运行截图与逐图验收

2026-12-15，上海时间。使用 Xcode 27.2 和 iOS 27.2，在 iPhone Duo、iPhone 18 Pro、11 英寸 iPad Pro M5 模拟器上安装并运行 App。XCUITest 输入车站、点击方案、执行手势。每个检查点用 `xcrun simctl io screenshot` 保存当前亮屏的 PNG，Duo 外屏为 display 1，内屏为 display 3。原图保留系统时钟、状态区、键盘及窗口边缘，没有拼接、调色或描绘设备外框。

[测试输出摘录](results.txt) · [原图校验和](SHA256SUMS) · [复测命令](../README.md#自动验证) · [数据取舍](../DATA_AUDIT.md) · [四种运营日的详细计算](../PROGRESS.md)

归档共 49 张原图。测试摘要收录 36 次通过的 UI 场景执行，含不同设备和字号的重复运行。Duo 12 次及外屏最后调整后的 2 次，iPad 4 次 Debug 和 1 次 Release，普通 iPhone 5 次字号及校准、1 次更新对照、11 次离线核心流程。

## 实测范围与性能

- 内置签名包 2026121501，21 条线路，418 个地点，532 个线路站点，1,024 个有向乘车区间，328 个有向换乘记录，130 个交路。双向图遍历均访问全部 532 个节点。按日型和目的地检查 2,461,095 个反向标签。逐交路的空值范围见[数据审计](../DATA_AUDIT.md)。
- Python 回归 10 项，Swift Debug 41 项，Release 42 项，禁网 Release 42 项。使用同一生产加载器和更新器，针对独立采集的 2026121502 候选另跑 32 项回归和 1 项签名归档安装测试。
- 下表均为本机串行 Release 实测，单位毫秒。单点查询使用已经加载的图，含 6 组起终点各 25 次。双人计算含全网求解、排序与合并。用采样最大值复核单次耗时，完整输出保留在[测试摘要](results.txt)。

| 项目 | 次数 | 中位数 | P95 | 最大值 | 进程禁网后最大值 | 验收要求 |
| --- | --- | --- | --- | --- | --- | --- |
| 普通路线 | 150 | 0.095 | 0.237 | 0.293 | 0.238 | <5 |
| 末班反推 | 150 | 0.143 | 0.367 | 0.395 | 0.391 | <5 |
| 全网双人约见 | 30 | 2.061 | 2.362 | 2.641 | 2.723 | <50 |

读取 SQLite 至 CSR，12 次中位数 2.077 毫秒。2 倍离屏 Canvas 每场景 40 帧，路网、末班和双人约见的 P95 分别为 2.263、0.547 和 0.692 毫秒。优化版运行截图中，[Duo 为 3.0 毫秒](Duo/03-meetup.png)，[iPad 为 3.5 毫秒](iPad/meetup.png)。[iPad 未优化 Debug](iPad/meetup-debug.png) 同一场景为 57.8 毫秒。性能指标针对发行构建，Debug 用于功能调试。

### 从安装包独立启动

通用模拟器 Release 压缩包为 `dist/MetroOffline-Simulator.zip`，含 arm64、x86_64 两个架构。ZIP 完整性、解压后的代码签名校验通过。再次以 `simctl install` 安装、`simctl launch` 启动并读回[独立启动原图](Duo/release-home.png)。安装容器里的 SQLite、清单与信任公钥逐字节等于内置文件。安装包为本地构建产物，Git 跟踪源码、数据和证据。真机须按[安装说明](../README.md#安装到自己的-iphone-duo)选择个人开发团队重新签名。

## 五张设计稿逐项对照

[设计系统](../DesignReferences/DESIGN_SYSTEM.md)给出 @2x 视觉标尺。Duo 模拟器实际以 @3x 运行。按屏幕可用点数、系统保留区、层级、字重和颜色比对。运营数字、方向和排名由签名库和计算结果决定。界面不显示设计稿旁边的说明卡、手机外框或折痕注解。

| 视觉基准 | 模拟器检查点 | 重点复核 |
| --- | --- | --- |
| [01 外屏](../DesignReferences/01_duo_outer_last_train.png) | [少换乘](Duo/01-outer.png) · [最晚进站](Duo/01-latest.png) | 三档拖动、三列时刻、长江南路换乘、蓝色增益 |
| [02 展开](../DesignReferences/02_duo_inner_unfolded_route_detail.png) | [区间车](Duo/02-cutoff.png) · [聚焦大连路](Duo/02-transfer.png) | 55% 地图、45% 时间轴、宜山路清客边界 |
| [03 深色双人看板](../DesignReferences/03_duo_inner_meetup_optimizer.png) | [首选](Duo/03-balanced.png) · [昌邑路](Duo/03-meetup.png) · [展开 B 的返程](Duo/03-return.png) | 七目标、真实排名、共用时间刻度、最晚散场、兜底 |
| [04 半折](../DesignReferences/04_duo_partial_fold_tabletop.png) | [桌面](Duo/04-tabletop.png) · [书本](Duo/04-book.png) | 物理折痕、旋转、按方向校准、首末班 |
| [05 组件](../DesignReferences/05_design_system_components.png) | [浅色](Duo/05-light.png) · [深色](Duo/05-dark.png) | 线路色、前景墨水、三态、等宽数字、表面层次 |

### 01　闭合外屏

| 设计稿 | 实际运行 |
| --- | --- |
| ![参考 01](../DesignReferences/01_duo_outer_last_train.png) | <img src="Duo/01-outer.png" width="345" alt="外屏实测，长江南路换乘，另可晚出发 33 分钟"> |

- 1398 × 2034 像素。窗口可用 382 × 644 点，右边 84 点属于系统状态区。上方保留验签状态和运营日历。中档面板在一屏内显示模式、起终点、当前方案和备选，底部有留白。拖动把手后[低档](Duo/01-map.png)、中档、[高档](Duo/01-expanded.png)对应地图高度 532、245、77.33 点。最低档收小 8 点，起终点下方不再露出下一排按钮边框。
- 选 3 → 长江南路 → 18，21:47 建议进站，21:52 站台截止，需搭不晚于 22:02 发出的车。最大间隔 10 分。22:30 为下游锚点，预计 22:34 到。选中边框、橙色保守标签和蓝色备选增益区分证据强度与排序。
- 经汉中路、江浦公园的 1 → 12 → 18 可晚 33 分钟进站。点选切到 22:20 / 22:25 / 23:23。地图保留同站不同站厅的出站虚线及步行提示，备选气泡避开起点和工具按钮。修复了原有数字折行、下张卡片露出半行及气泡遮挡。使用工作日预览，周五结果见阶段记录。1 号线延时无法推迟 18 号线收车，稿中呼兰路 +14 分不会强制出现。

### 02　展开后的清客边界

| 设计稿 | 实际运行 |
| --- | --- |
| ![参考 02](../DesignReferences/02_duo_inner_unfolded_route_detail.png) | ![展开实测](Duo/02-cutoff.png) |

- 内屏 2853 × 2007 像素。可用宽度中约 477 点绘图，390 点供操作。乘车用实线，4 号线列车过大连路后到宜山路的走向用紫色虚线。红圈与橙色清客标签同时在地图和时间轴提示终点。按官方方向，上海火车站经大连路为内圈，清客时刻 23:38。
- 22:18 进站、提前 3 分钟停检、站厅至站台 2 分钟、22:23 站台截止。若从 1 号线一侧出站，另走 10 分钟并预留 2 分钟安检。22:38 为允许发车上界。大连路 22:49 → 22:55，江浦公园 23:07 → 23:12，最终 23:23。两个衔接均已扣除个人安全余量，最坏情形下没有额外余量。清客车不跨宜山路。
- 右栏显示可晚 2 分的备选、区间警示、错过换乘后的兜底状态及完整终点。点大连路后，地图放大至该站，右栏时刻和所选方案保持不变。

### 03　深色约见与返程

| 设计稿 | 实际运行 |
| --- | --- |
| ![参考 03](../DesignReferences/03_duo_inner_meetup_optimizer.png) | ![双人看板实测](Duo/03-meetup.png) |

- 实际输入中科路 → 上海财经大学、静安寺 → 江苏路，A 可于 17:30–19:00 下班，B 固定 18:30，聚会 120 分钟，等候上限 15 分钟。七个目标可切换。工作日筛得 362 个可行地点，首选南京西路。点「全部」搜索 `cyl` 后选中昌邑路，卡片保留其真实名次 #10，旁列 #1 与 #2。
- 地图中两人赴约用实线、返程用虚线，工位节点与缩放控件分开。两行时间轴共享会面、聚会结束与红色散场刻度。A 18:20、B 18:30 出发，18:54 同时到，20:54 结束。最晚 22:46 进站，受 B 的 18 号线 22:51 站台截止限制。
- 聚会结束即回家时 A 乘 18 号线，B 乘 14 → 陆家嘴 → 2。若留至红线，B 改走 18 → 龙阳路 → 2。最晚方案预计 A 23:23、B 23:38 到家。两张成员卡并列，展开后显示各段方向和末班证据。核对改换公平性目标后的首选与时间轴更新。

### 04　半折的车站详情

| 设计稿 | 桌面态 | 书本态 |
| --- | --- | --- |
| ![参考 04](../DesignReferences/04_duo_partial_fold_tabletop.png) | ![桌面态](Duo/04-tabletop.png) | ![书本态](Duo/04-book.png) |

- 将模拟器转轴设为 108°，保持同一车站切换横竖方向。系统返回的有效 `division` 为 80 点。书本态地图 435.67 × 635 点，桌面态 669 × 353.67 点。折痕按所在方向从 435.67 点到 515.67 点，控件和图层裁剪在各自一侧。没有在折痕上画注解或模拟一条固定宽度色带。
- 线路图与车站面板均定位东方体育中心。宽栏中有向换乘按两列展现，窄栏改用单列，线路徽章移到时刻左侧。校准与方向约束同时保留。示意稿的六个方向在数据里细分为八条，包括反向跨站厅。实测 11 → 6 同台 1 分，6 → 11 同台 1.5 分，8 → 6 跨层 3.5 分，6 → 8 跨层 4 分。
- 点 11 → 6 后增加 30 秒，[读回 1.5 分](Duo/04-calibrated.png)，再恢复至 1 分。修复了站内矩阵下方仅露出部分徽章和安亭区间车被裁的问题。两个方向的模拟器首屏均能看到 11 号线到安亭的 22:52 区间末班。
- 对屏幕折痕内部逐像素取样，剔除两侧抗锯齿边缘。水平、垂直两组各检查 234 × 2007 像素，只有 `#F3F2EE`。另有偏心折痕、零宽折痕、硬件遮挡和减小视口的布局测试。

### 05　组件和置信度

| 设计稿 | 浅色 | 深色 |
| --- | --- | --- |
| ![参考 05](../DesignReferences/05_design_system_components.png) | ![浅色线路表](Duo/05-light.png) | ![深色线路表](Duo/05-dark.png) |

| 状态 | 浅色实测 | 深色实测 | 验证点 |
| --- | --- | --- | --- |
| 精确时刻 | [中科路](Duo/05-exact.png) | [中科路](Duo/05-dark-exact.png) | 22:30 进站、22:35 末班，莲溪路步行 3.5 分，23:23 到上海财经大学 |
| 保守推算 | [上海火车站](Duo/02-cutoff.png) | [上海火车站](Duo/05-dark-bound.png) | 明确候车死线、允许发车上界与最大间隔，显示宜山路清客 |
| 数据不足 | [汇臻路](Duo/05-insufficient.png) | [汇臻路](Duo/05-dark-insufficient.png) | 浦江线缺可靠最大间隔，说明原因，隐藏最晚进站承诺 |

- 核对浅色地图、面板、卡片和主要墨水 `#F3F2EE / #F9F9F8 / #FFFFFF / #121417`，深色为 `#0B0D11 / #13161B / #1B1F26 / #F3F5F8`。面板与内容卡两层，内部分隔采用留白与细线。时刻使用等宽数字，主时刻 32 点粗体，辅助时刻 20 点半粗体，经系统字号缩放。线路徽章基准高 20 点，连续圆角 6 点。
- 从 [规范表](../DesignReferences/DESIGN_SYSTEM.md) 提取 20 组背景和墨水色，与 SQLite 逐对核对。2、3、9、10、13、15、16、17、18 号线全部为深墨水。模拟器面板显示这 20 条及可选磁浮。只在右侧面板内取样，查找同一笔画的墨水色及左右两侧的相应底色。浅深模式各命中 20/20 组。交换两张图的顺序作负对照，脚本能检测出面板底色与墨水不符并返回失败。7、8、浦江等沿用给定白色前景。此检查核对指定色值，不构成全部色对的 WCAG 等级认证。

## 连续性和离线操作

| 操作 | 核对证据 |
| --- | --- |
| 同一进程选择经长江南路的方案并缩放，打开内屏、半折、合上 | [外屏](Fold/continuity-start.png) → [展开](Fold/continuity-open.png) → [书本](Fold/continuity-book.png) → [保留 shang 草稿](Fold/continuity-draft.png) → [取消后原方案](Fold/continuity-restored.png) |
| 将外屏方案列表向上拖动，再展开合上 | [滚动后](Fold/scroll-start.png) → [折返后](Fold/scroll-return.png) |
| iPad 通过系统右下角窗口把手缩小再放大 | [宽窗](iPad/pad-wide.png) → [窄窗](iPad/pad-narrow.png) → [恢复](iPad/pad-restored.png) |
| 普通 iPhone 的地点、收藏和路径 | [本地附近站](iPhone/nearby.png) · [线路详情](iPhone/line-detail.png) · [回家末班车](iPhone/homeward.png) · [约见](iPhone/meetup.png) · [指定出发](iPhone/depart.png) · [指定到达](iPhone/arrive.png) |
| 触控与设置 | [放大平移](iPhone/zoom.png) · [展开面板](iPhone/expanded.png) · [手动更新断网](iPhone/offline-update.png) |

Duo 的控制器只向 CoreSimulator 设定转轴角度和 HID 方向。`testFoldContinuity` 及 `testScrollRestoration` 测试中没有重新启动应用。地图相机参数来自同一进程的系统日志，列表偏移使用控件坐标和像素复核。同一进程在合屏的方向切换中短暂经过桌面布局，相机中心 (0.54275, 0.251465335958945) 和倍率 1511.5453998797352 保持不变。进站组件纵坐标 398.33 → 324.33 → 324.33 点。折返前后比较地图 842,310 个像素、滚动面板 1,259,454 个像素，差异均为 0。比较区域不含状态时钟、手势条或键盘。iPad 用系统窗口实际改变可用宽度，检查选择、22:20 进站时刻及放大倍率，另测[双人约见](iPad/meetup.png)。运行时原生几何、算法耗时和像素差记录在[测试摘要](results.txt)。

### 大字与可访问性

[标准字号](iPhone/standard.png) · [辅助大字换乘](iPhone/large-transfer.png) · [最大字号首页](iPhone/max-start.png) · [首屏进站时刻](iPhone/max-entry.png) · [最大字号备选](iPhone/max-comparison.png) · [纵排比较](iPhone/max-choices.png) · [最大字号换乘](iPhone/max-transfer.png) · [最大字号校准](iPhone/max-walk.png)

- 系统字号分别使用 `large`、`accessibility-large`、`accessibility-extra-extra-extra-large`。在首页、选定两站后、备选卡和换乘节点运行 XCTest 的 `textClipped`、`sufficientElementDescription` 和 `trait` 检查。另验证起终点、出行设置与方案控件的水平边界，滚动至可操作的换乘控件。
- 大字号下，模式和快捷操作改为纵排，徽章、方向和剩余余量分行。完成选站后自动打开高档面板，先显示进站时刻和站台截止。展开比较列表后保留全程换乘站名，字号切换期间仍保留展开状态。长标签允许换行，校准按钮优先于补充说明，避免滑入系统手势区。对同一方向依次检查 60、90 和恢复后的 60 秒。自动审计仅覆盖这些页面和项目，未做真人 VoiceOver 全流程测试。

### 断网对照

1. 检查应用及 Swift 包所有生产文件的网络入口。联网逻辑集中在更新器。关闭自动检查且不手动更新时，核心路径不要求网络。
2. 在 macOS 进程级 `deny network*` 下，使用已解析的依赖重跑 Release 套件，含图加载、坐标查站、反向传播、约见、地图、更新验签和损坏恢复。
3. 在专用 iPhone 上，用 Debug 的 `URLProtocol` 在 DNS 之前拦截更新通道。手动请求保留域名下的镜像，须触发拦截并提示继续用本地包，随后重新查线。另起审计凭证执行 11 个核心场景，拦截器启用且没有 HTTP(S) 尝试。定位使用系统模拟 WGS-84 坐标，结束后清除并重置定位授权。Release 不含拦截器。

模拟器保留真实系统状态栏。以上可以验证核心计算和操作的离线能力，未切换真机无线电，也没有把模拟器上的绘制耗时当作真机 120 Hz 屏幕的帧率。

## 复核原图

根目录执行下列命令。第一条检查原图是否变化。第二条用 ImageIO 与 CoreGraphics 解码到 sRGB，验证纯色折痕、折返前后地图和滚动内容，以及两套面板色值。完整的设备启动与界面回归步骤见[项目手册](../README.md#自动验证)。

```bash
(cd Verification && shasum -a 256 -c SHA256SUMS)
swift Scripts/verify_screens.swift \
  Verification/Duo/04-book.png Verification/Duo/04-tabletop.png \
  Verification/Fold/continuity-start.png Verification/Fold/continuity-restored.png \
  Verification/Fold/scroll-start.png Verification/Fold/scroll-return.png \
  Verification/Duo/05-light.png Verification/Duo/05-dark.png
```
