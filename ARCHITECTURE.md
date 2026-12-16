# MetroOffline 架构与数据包协议

MetroOffline 在设备上回答站点、路线、末班车和双人约见查询。首次安装时，应用从资源目录读取一份签过名的上海路网。上海包预填更新地址，初始关闭自动检查。打开设置和展开公告摘要均只读取本机数据。只有离线包管理器会向配置的 HTTPS 目录请求更新。

这份文档从一次启动追踪到一次换包，说明哪里持有数据、哪些标识能跨版本保存，以及更新失败时还能使用哪份库。路径计算见[算法规范](ALGORITHM_SPEC.md)，数据证据见[上海数据审计](DATA_AUDIT.md)，构建、签名与轮换步骤见[维护手册](README.md#重建数据和发布)。

## 1. 模块与数据流

下图实线从调用方指向它依赖的模块。虚线表示构建产物的交付路径。Swift Package 的实际依赖以 [Package.swift](Package.swift) 为准。

```mermaid
flowchart TD
    App["MetroOffline · SwiftUI / WindowGroup"]
    Core["MetroCore · 不可变图、日历、检索、偏好"]
    Routing["MetroRouting · 路径、末班车、约见"]
    Map["MetroMapUI · 几何、Canvas、命中"]
    Store["MetroStore · CityStore / UserStore"]
    Update["MetroUpdate · PackManager / Manifest"]
    DB["GRDB.swift 7.11.1 / SQLite"]
    Build["DataPipeline · 采集、编译、校验"]
    Sign["Sign.swift · Ed25519 / SHA-256 / LZFSE"]
    App --> Core
    App --> Routing
    App --> Map
    App --> Store
    App --> Update
    Map --> Routing
    Map --> Core
    Routing --> Core
    Update --> Store
    Update --> Core
    Store --> Core
    Store --> DB
    Build -.-> Sign
    Sign -.->|内置库、静态镜像或本地归档| Update
```

[构建管线](DataPipeline/build.py) 在开发机或 CI 上处理上游差异、人工覆写、时刻单调性、换乘完整性和全网连通性。本地和 [GitHub Actions](.github/workflows/data-pipeline.yml) 使用同一套输入和校验规则。Linux 采集作业只有仓库读取权限。成功后，macOS 发布作业从同一次运行下载快照，让优化构建读取候选库，重跑黄金用例。采集失败、关键时刻冲突、图不连通或回归失败会在签名前终止发布。新公告和正文变化会更新内容指纹，无需修改人工白名单。磁浮图像哈希变化只写警告，继续使用已核验的磁浮参数。

[采集器](DataPipeline/sources.py) 读取目录和详情页，从正文中去掉导航、脚本和分享控件。[分级器](DataPipeline/notices.py) 先分析完整纯文本，再把标题、发布日期、摘要、原文地址、正文与附件链接的 SHA-256 及规范化规则放进快照。编译器按公告编号优先应用[日历覆写](DataPipeline/Overrides/cn-shanghai-calendar.json)，同一编号可保留多个日期和站线组合。该编号离开官网首页后，覆写仍有效。

[CityStore](Sources/MetroStore/CityStore.swift) 兼容没有标题和发布日期的早期 v1 数据包。`MetroRouter` 只把生效中的硬规则交给路径搜索，单独保存 `advisory`。`MetroSession` 对已选路线或约见双方赴约、饭后返程、末班返程的乘车段匹配提醒，按原文 URL 去重。`AdvisoryBar` 展开本地摘要，点「官网原文」由系统浏览器打开 HTTPS 链接。`info` 只在设置中归档。

### 1.1 应用启动

1. [MetroOfflineApp](App/MetroOfflineApp.swift) 在应用级创建 `Services`。所有窗口共享一个 `PackManager` actor 和一个使用独立数据库队列的 `UserStore`。信任根来自 App 内的 `trust.txt`。
2. 每个 `WindowRoot` 创建自己的 `CityLibrary`。它列出内置城市和已安装城市，优先打开上次选择的城市。若扩展城市无法载入，则尝试内置城市。连可信基线都不能打开时，窗口显示加载错误。
3. `PackManager` 验签并核对数据库摘要，再调用只读的 [CityStore](Sources/MetroStore/CityStore.swift)。它在一次 GRDB 读取中构造 `TransitGraphSnapshot`。返回值中没有连接、游标或懒加载 SQL。
4. 后台任务预编译 `MapLayout`。主线程把地图、同城偏好和数据来源交给该窗口的 [MetroSession](App/MetroSession.swift)。此时用户已经可以规划行程。只有该城市启用了自动检查且有镜像地址，才继续检查更新。

### 1.2 一次查询与一次换城

`PlanInput` 捕获运营日、出行偏好和本次查询需要的参数。SwiftUI 以它为任务标识，在并发任务中构造 `MetroRouter` 并计算结果。取消的任务不会向界面发布旧结果。屏幕尺寸、折叠角度和列表位置不参与这个标识。

“现在出发”会在窗口回到前台或跨分钟时更新。路网、日型、偏好、起终点和目标都未改变时，会话按交路和上下车站匹配原选择，保留显式镜头。原路线已经收车时才回到现有首选。其余模式仅在查询条件或实际运营日变化时重算。

切换城市时，窗口用新图和新城市的用户记录重建会话。同城升级时，先从旧图提取起终点和双方四个地点的 `stable_id`，再到新图查整数下标。新图中不存在的地点会留空。旧图的路径、交路下标和换乘下标不进入新会话。

## 2. 两个 SQLite 文件分别负责什么

城市库是可替换的只读快照。用户库独立保存在应用支持目录，更新路网时不会移动或覆盖它。这样即使新版重排了所有站点下标，收藏、住家和个人步行耗时依旧能通过稳定键恢复。

### 2.1 城市库 `city_<city_id>.sqlite`

[建表脚本](DataPipeline/schema.sql) 规定 `application_id = 1296389202`、`user_version = 1`。每张表都有 `city_id`。单包只装一个城市，`id` 型主键按表从 0 连续编号，在该版本内同时用作数组下标。加载器按列序读取，调整字段顺序时必须同步评估格式兼容性。

| 表 | 核心字段 | 数据含义与约束 |
| --- | --- | --- |
| `metadata` | `city_id`、`name`、`timezone`、`version`、`source_date`、`attribution` | 城市标识、显示名、可解析时区、单调版本、源日期和署名。源日期独立于签名时间。 |
| `lines` | `id`、`code`、`name`、`mode`、`background`、`foreground`、`upstream_color` | 线路代号按城市唯一。制式决定是否参与规划。徽章前景和背景使用审定色，另存上游色。 |
| `stations` | `id`、`stable_id`、`name`、`english`、`pinyin`、`initials`、`aliases` | 一条记录代表一个可选地点。稳定键用于个人数据与跨版本迁移。同名但不互通的地点分开。 |
| `stations` 的空间字段 | `latitude`、`longitude`、`osm_ids`、`x`、`y`、`entry_seconds` | WGS-84 坐标用于附近站，归一化坐标用于线路图。`entry_seconds` 为基准进站步行秒数。 |
| `stops` | `id`、`code`、`station`、`line`、`gate_seconds`、`door_seconds` | 一站一线一个节点，站码在城市内唯一。闸机与站台关门缓冲分开记录。 |
| `segments` | `origin`、`destination`、`seconds`、`source` | 按有序线路站点对存正运行秒数并注明来源。反向运行另有记录。 |
| `directed_transfers` | `origin`、`destination`、`from_axis`、`to_axis`、`walk_seconds`、`security_seconds`、`transfer_kind`、`precision_source`、`note` | 连接同一地点的不同线路。轴为 0 的基准边覆盖一般情况，特定轴对匹配时优先用特例。 |
| `service_patterns` | `id`、`line`、`direction`、`axis`、`kind`、`days`、`loop_span`、`allow_through_riding` | 定义可连续乘坐的交路。`days` 是日型位掩码，环行跨度与清客权限由交路限定。 |
| `pattern_stops` | `pattern`、`seq`、`stop`、`elapsed`、`first_time`、`last_time`、`can_board` | 联合主键为交路与站序。`elapsed` 是累计运行秒数。只有允许上车的位置才能作为乘车起点。 |
| `frequencies` | `line`、`category`、`start_time`、`end_time`、`typical`、`max_gap` | 同线、同类、同起点唯一。半开时段按运营日秒表示。`typical` 用于预计等待，`max_gap` 为空表示缺少可用上界。 |
| `calendar_exceptions` | `date`、`day`、`reason` | 指定运营日的日型覆盖星期规则，保留调整原因。 |
| `notices` | `from_date`、`to_date`、`line`、`station`、`start_time`、`end_time`、`action`、`title`、`published`、`summary`、`source`、`content_sha256` | 存放限制、提醒和资讯。硬规则必须关联线路。未识别线路的提醒仅进入设置，不能匹配任意行程。 |
| `waterways` | `path`、`seq`、`x`、`y`、`width` | 按路径和点序存离线水系折线及线宽。 |

### 2.2 用户库 `user_state.sqlite`

[UserStore](Sources/MetroStore/UserStore.swift) 通过 `profiles(city_id TEXT PRIMARY KEY, state BLOB NOT NULL)` 按城市读写。`state` 是 `JSONEncoder` 编码的 `UserProfile`。写入使用 `ON CONFLICT(city_id) DO UPDATE`，首次读取没有记录的城市会得到默认值。

| 位置 | 保存的值 | 使用规则 |
| --- | --- | --- |
| `profiles.city_id` | 城市标识 | 一座城市一行，避免跨城复用同名地点。 |
| `state.work`、`state.home` | 可选稳定站键 | 用于回家末班车，并在新会话里预填成员 A。 |
| `state.favorites` | 有序稳定站键数组 | 空搜索按住家、工位、收藏的顺序显示，同一地点只出现一次。 |
| `state.travel` | `allowOutside`、`includeAirport`、`includeMaglev`、`pace`、`margin` | 默认允许出站换乘，关闭机场线和磁浮，步速标准，安全余量 120 秒。 |
| `state.travel.personalWalks` | 方向键到个人步行秒数的映射 | 键为 `来源站码>目标站码:来向轴:去向轴`。仅替换对应方向的步行耗时，保留同台约束、出站属性和安检成本。 |

上次使用的城市存在 `UserDefaults.city`。`mirror.<city_id>` 保存按行排列的镜像目录，`auto.<city_id>` 保存自动检查开关。旧版单地址是只有一行的有效配置。临时选站目标、约见方案、地图镜头和滚动位置由窗口持有。

## 3. 从数据库到内存快照

[TransitGraphSnapshot](Sources/MetroCore/Network.swift) 是不可变的 `Sendable` 值。线路、物理地点、线路站点、区间、换乘边、交路和水系都保存在连续数组中。交路拥有按站序排列的 `Call` 数组，同一站在一次环行展开中可以出现多次。路由扫描期间不再查询 SQLite。

### 3.1 压缩稀疏行索引（CSR）

CSR 用两个一维数组表示长度不同的邻接表。`offsets` 从 0 开始，长度等于行数加一。`values` 顺序拼接每一行。第 `i` 行是 `values[offsets[i]..<offsets[i+1]]`，相邻偏移相等即为空行。读取返回 `ArraySlice`，无需为每次展开复制邻接表。

例如三行分别为 `[2, 5]`、`[]` 和 `[9]`，则 `offsets = [0, 2, 2, 3]`，`values = [2, 5, 9]`。访问最后一行只需要两个偏移值。

| 索引 | 行键 | 行内元素 | 主要用途 |
| --- | --- | --- | --- |
| `stationStops` | 地点下标 | 该地点的线路站点下标 | 生成起终点种子，列出可换线路。 |
| `occurrences` | 线路站点下标 | `(pattern, index)` | 直接定位交路及本次出现的站序，区分环线的不同圈次。 |
| `outgoing`、`incoming` | 线路站点下标 | 换乘边下标 | 查找出入边，匹配方向特例。 |
| `frequencies` | 线路下标 | 按类别、起始秒排序的 `Frequency` | 构造当日常规表与独立延时表。 |
| `MetroRouter.from`、`to` | 线路站点和行车轴组成的槽位 | 计入当前用户偏好的 `Footpath` | 沿两个方向传播换乘成本。此层属于本次路由器。 |

快照还按 `stable_id` 建立 `stationIDs` 字典，预先规范化中文、英文、全拼、首字母和别名。检索按完全匹配、前缀、包含排序，并考虑个人标签与收藏。同名异地结果带线路限定。用户主动点「附近车站」才请求 CoreLocation 授权，随后在本机按 WGS-84 经纬度计算大圆距离。绘图的示意坐标不参与测距。

### 3.2 读入时的校验

加载器先核对应用标识、格式版号和时区，再检查连续下标、站序、站线所属关系、累计时间、上车许可和环线长度。受信包的打开路径启用 `checkIntegrity`，额外执行 `PRAGMA quick_check` 与 `PRAGMA foreign_key_check`，逐个核对换乘基准边，检查相邻末班时刻的先后关系，并分别遍历正反图确认全网强连通。发布脚本还独立运行 `PRAGMA integrity_check`。

## 4. 签名与更新协议

### 4.1 字节格式

内置资源包含已解压的 `city_cn-shanghai.sqlite`、`manifest.json` 和 `trust.txt`。静态镜像为每个城市提供两份文件。发布时应先准备完整目录，再整体切换到新版本，避免短暂暴露混搭的清单和归档。

| 文件 | 字节约定 |
| --- | --- |
| `manifest.json` | 单行 UTF-8 JSON，末尾一个 LF（`0x0A`）。 |
| `<city_id>.metro` | 同一行 JSON、一个 LF，紧接 LZFSE 压缩后的 SQLite 字节。读取器在前 8192 字节内寻找首个 LF。 |
| `trust.txt` | 应用随包提供的信任根。每行是一个 32 字节 Ed25519 原始公钥的 Base64。更新目录不能增加受信公钥。 |

[签名器](DataPipeline/Sign.swift) 与 [清单验证器](Sources/MetroUpdate/Manifest.swift) 按下表解释 JSON 字段。

| 字段 | 约定 |
| --- | --- |
| `schema` | 格式版本，当前必须为整数 1。签名消息的固定前缀是 `metro-v1`。 |
| `cityID` | 非空字符串，只允许小写 ASCII 字母、数字和连字符。还要等于所请求的城市与数据库元数据。 |
| `version` | 十进制整数，安装时必须高于当前可读版本。重新签名不会自动提升版本。 |
| `size`、`packedSize` | 原库长度和压缩正文长度，单位为字节，各自范围为 1 到 128 MiB。正文长度不含清单和 LF。 |
| `sha256`、`packedSHA256` | 原库与压缩正文的 SHA-256，各以 64 位小写十六进制字符表示。 |
| `signature` | 对下列消息签出的 Ed25519 原始签名，64 字节经 Base64 编码。私钥只在签名端使用。 |

把以下字段名替换为实际值，保留竖线分隔符。消息使用 UTF-8，无引号、空格、BOM 或结尾换行，字段顺序固定。验证不依赖 JSON 对象的序列化顺序。

```text
metro-v1|cityID|version|size|packedSize|sha256|packedSHA256
```

### 4.2 多镜像按序回退

用户在设置里按优先级每行输入一个 HTTPS 目录，按城市保存。仅当 `UserDefaults.object(forKey: "mirror.cn-shanghai")` 为 `nil` 时，[PackManager.mirror](Sources/MetroUpdate/PackManager.swift) 返回 `https://github.com/fakedestinyck/MetroOffline/releases/latest/download`，读取默认值不会落盘。明确保存的空字符串和自定义地址均原样保留。其他城市默认无地址，`auto.<city_id>` 未设置时为 `false`。手动和自动检查都经过 [CityLibrary.check](App/MetroOfflineApp.swift) 和 [PackManager.update](Sources/MetroUpdate/PackManager.swift)。

1. 客户端去掉空白行和行首尾空白，要求每个地址有 HTTPS 协议和主机，且不带用户名、密码、查询参数或片段。配置无效时先提示修改，避免向不合规的目标发请求。相同的清单 URL 只尝试一次。
2. 客户端按输入顺序检查目录，使用临时会话。每次请求的无数据等待超时为 8 秒，单个资源的总超时为 25 秒。重定向只允许继续使用 HTTPS。清单和归档响应都须为 HTTP 200。
3. 客户端先取 `manifest.json`，核验信任根和城市。若版本与本地相同或更旧，继续检查下一项，防止未同步的镜像挡住新版。只有可信且更新的清单才会触发同目录 `<city_id>.metro` 下载。
4. 归档头必须与同一镜像刚返回的清单逐字段一致。下载、验签、摘要检查或安装失败后，下一镜像从自己的清单重新开始。首个完整安装成功的版本结束本次检查。任务被取消时立即退出，不会因取消再访问其他镜像。
5. 如果拿到可信清单但未发现更高版本，界面会提示检查结果。如果所有清单均失败，或发现新版却始终无法安装，则报告错误。断网时提示继续使用本地包，已打开的图仍可查询。

### 4.3 安装、异常恢复与换钥

本地文件入口只在系统文件选择器授予的范围内读取 `.metro`，离开作用域即释放权限。网络和文件导入复用同一安装路径。安装前要验签、防降级、核对压缩长度与摘要，再按签名指定的长度分配解压缓冲区，核对原库长度和摘要。内置库已解压，直接核对签名中的原库信息。

```text
Application Support/
├── user_state.sqlite
└── Packs/<city_id>/
    ├── current/     manifest.json + city_<city_id>.sqlite
    ├── previous/    manifest.json + city_<city_id>.sqlite
    └── <UUID>/      仅安装期间存在的同卷暂存目录
```

`PackManager` 在 actor 内串行执行安装。暂存目录通过只读自检后，首次安装移动整个目录，后续安装使用 `FileManager.replaceItemAt` 原子替换并保留上一版。替换后再次打开验证。暂存失败不会覆盖活动库，退出安装时清理暂存目录。

冷启动优先核验 `current`。同城内置基线更高时优先使用基线。若活动包损坏，尝试恢复健康的 `previous`，交换失败时仍可直接读取健康备份。没有可用备份时回到内置包。用户库独立于这条恢复链。

私钥不进入 Git、安装包或公开镜像。换钥需要先分发同时信任新旧公钥的应用，再发布经新密钥签名的更高版本。详细操作见[密钥轮换](README.md#ed25519-密钥和轮换)。

## 5. 窗口、选站与折叠布局

### 5.1 导航如何记住待填栏位

`MetroSession.stack` 属于窗口，`page` 只是最后一页。`activeField` 从栈尾往前找最近一次为具体栏位启动的搜索，跳过纯浏览的 `.explore`。搜索结果、线路站序和地图命中共享这一选择语义。这样即使中间打开了多条线路，目的栏位依然明确。

| 入口 | 点击站名或地图 | 详情页的主操作 | 完成后的页面 |
| --- | --- | --- | --- |
| 起点、终点 | 填入路线 | 填入对应栏位 | 原路线面板 |
| A、B 的工位或住家 | 填入对应成员 | 填入指定的约见栏位 | 原约见表单或「约见安排」 |
| 我的工位、我的住家 | 保存稳定键 | 填入个人设置 | 设置页 |
| 回家车站 | 保存住家，继续回家查询 | 填入住家 | 缺起点则继续选择起点，否则回路线 |
| 双人约见下自由浏览 | 打开站点详情 | 优先填第一个空位，也可从菜单任选四个栏位 | 保持双人约见 |
| 普通路线或末班车下自由浏览 | 打开站点详情 | 设为起点或终点 | 保持原来的规划模式 |

以 `[.dinner, .search(.homeA), .line(id), .station(id)]` 为例，线路行的独立信息按钮只查看详情。主按钮调用 `choose` 后，从对应搜索页开始一次移除整个后缀，留下 `[.dinner]`。点返回只撤销一层。无待填栏位时，双人约见中的站点指派回到约见表单，不修改规划模式。

选站时默认保留地图和列表。搜索页与线路页在列表上方持续显示目标。空输入优先列出已保存地点，尚无常用站时按换乘线路数提供最多 20 个枢纽，再复用线路徽章网格。排序来自当前城市图，不依赖客流统计或写死的站名。

### 5.2 折痕与安全区

本次环境为 macOS 27.3 arm64、Xcode 27.2（27B52）、Apple Swift 6.4.2 和 iOS 27.2 SDK。应用部署目标为 iOS 18，Swift 6 使用默认 MainActor 隔离与 Approachable Concurrency。安装版 `SwiftUICore.swiftinterface` 中，`ReservedRegion` 从 iOS 27.1 开始可用，可读取 `frame`、`margins` 和 `isActive`。

[FoldPostureContext](Sources/MetroMapUI/FoldPostureContext.swift) 在当前 `GeometryReader` 的坐标系中工作。按 [Apple Duo 布局指南](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)，支持的系统上会读取活动的 `division` 和 `occlusion`，将边距计入传感器或折痕的实际矩形。每次裁去硬件遮挡后选择剩余的最大矩形。分隔带的窄边至少保留 28 pt。地图与面板分别限定绘制范围和触摸区域。

| 姿态 | 布局约束 |
| --- | --- |
| 单手紧凑屏 | 地图在上，底部面板有三档高度。拖拽使用窗口坐标，移动把手不会反过来改变手势参照点。 |
| 展开竖屏 `expandedPortrait` | 无活动折痕，宽 ≥ 640 pt 且高大于宽。上图下表，面板低、中、高档占可用高度的 17%、52%、84%。中档默认，开启搜索或详情时按内容选择高度。常规字号下三列卡片、同刻度时间轴和并排的双人指引共用面板全宽。 |
| 展开横屏 `expanded` | 无活动折痕，宽 ≥ 640 pt 且宽 ≥ 高，或宽 ≥ 555 pt 且高 < 450 pt。左图右表，普通路线目标图宽约 55%。约见图宽约 38%，高度和字号允许时顶部保留 `MeetupHeader`。 |
| 书本态 | 竖向禁区左右分栏，保留真实铰链位置。 |
| 桌面态 | 横向禁区上下分区。键盘弹起后，若下方不足 160 pt 且上方空间更大，改在上方并列显示地图与面板。键盘收起后恢复上下分区。 |

键盘只压缩实际可用高度。窗口背景独立测量未被键盘压缩的尺寸，避免竖屏打字时被误判为横屏。活动折痕始终优先。地图、规划列表和选站表单在同一视图树内调整位置，姿态不参与查询任务标识。相机倍率为零时适配视口，手动平移或缩放后保留显式中心和倍率。滚动位置按规划模式、搜索目标或详情页保存，只在用户滚动停稳时写入。宽屏能完整显示列表时，系统短暂钳制的零偏移不会覆盖窄屏位置。主动变更起终点后回到首行。辅助字号下，紧凑屏选齐两站时打开高档面板，优先展示进站、站台和到达时刻。完整方案按需展开纵向列表，保留全部中转点。常规字号使用横向卡片。

双人时间轴的两行共享同一个从秒到像素的线性映射。返程明细分别呈现聚会结束即走的路线和最晚散场的安全路线。站点详情、个人步行校准与路线面板读取同一张有向换乘图和同一份偏好。

### 5.3 地图绘制与命中

[MapLayout](Sources/MetroMapUI/MapLayout.swift) 使用无向站点对组织底图轨道，行车仍沿有向交路进行。共线边的法向按主交路顺序确定，避免因站点 ID 交错而在相邻区间交换线色。预编译时把站点和线段包围盒写入 64 × 64 空间网格。

点击屏幕时，镜头先把触点反投影回世界坐标，仅检查触点半径覆盖的网格桶。半径内最近的车站优先，其次将触点投影到已计入平行偏移的线段。平均开销取决于局部密度。`MapCamera` 的平移和缩放可逆，捏合时保持手指下的世界坐标。零倍率表示按焦点包围盒自动适配。手势设置显式镜头后，折叠、旋转和拉伸保留世界中心与倍率。辅助缩放和全程复位也操作同一镜头。

[TransitMap](Sources/MetroMapUI/TransitMap.swift) 以单层 Canvas 绘制格网、水系、线网、乘车区间、方向、换乘和停靠点，按线路合并描边并裁去视口外片段。低倍率优先绘制枢纽，放大后补站名。先放置时限、起终点和换乘气泡，再筛选普通标签，避让实测的状态栏、图例和控制按钮。底图可延伸至系统安全区，前景仍受折痕一侧的视口约束。约见赴约为实线，返程为虚线。

## 6. 如何验证边界

- **姿态**　几何单元测试可传入任意矩形。Debug 中的 `METRO_TEST_POSTURE` 支持 `compact`、`expanded`、`book`、`tabletop`。原生模拟器验收由宿主机驱动铰链与旋转，单独记录。正式应用只读取系统几何，未链接宿主控制工具。
- **断网**　只有 Debug 收到 `METRO_OFFLINE_AUDIT` 时才注册拒绝 HTTP(S) 的 `URLProtocol`。缓存中的唯一标记记录启用状态与尝试次数。手动检查两个镜像的对照组应在 DNS 前被拒绝两次，核心场景要求零次。正式构建不含拦截器。
- **更新**　[镜像回归](Tests/MetroTests/MirrorTests.swift) 在隔离会话中驱动真实下载逻辑和签名安装器，验证顺序、去重、超时、HTTP 错误、版本、损坏、取消和回退。[存储回归](Tests/MetroTests/StorageTests.swift) 同时覆盖城市切换、篡改拒绝、反降级和损坏恢复。查看[本次验收记录](Verification/Unfolded/README.md)了解运行条件与边界。
