# MetroOffline 架构

构建端负责网络采集与发布。客户端按城市载入只读签名 SQLite，用户偏好使用独立库。核心查询只消费内存不可变快照。联网入口限可选数据包管理。窗口会话持有地图相机、输入与选择，姿态只决定布局。

## 边界

- DataPipeline 使用 Python 解析上游结构和可追溯覆写，生成可复验 SQLite。系统 Swift 工具使用 CryptoKit Ed25519、SHA-256、Compression 输出静态发布目录。失败阻断签名与发布。CI 与本地消费同一份输入规范。
- Swift 6 本地包中 MetroCore 定义图、日历、检索和用户偏好值，MetroRouting 只依赖 Core，MetroStore 通过 GRDB 读取只读包并维护用户状态，MetroUpdate 负责包生命周期，MetroMapUI 实现原生绘制与命中。App 用 WindowGroup，每窗一棵可观察会话树，CoreLocation 仅用于主动请求的最近站。
- 城市库每表以 city_id 标识城市。metadata 存版本、时区和城市名称。stations 为物理站和搜索键，stops 为线路站点，lines 带显示配色和线路制式，service_patterns 与 pattern_stops 定义方向、站序、界限、首末、区间运行秒，directed_transfers 表达有向换乘、来源与方向约束。calendar_exceptions 和 notices 表达跨日和临时运营。用户库 user_state.sqlite 单独按城市存工作/家庭、收藏、偏好、步行调整。外键使用稳定上游 ID 或线路站点码，密集下标只在内存中有效。
- 加载时一次读取，构造连续的方向站序数组、站点至交路及换乘边的 CSR（第 i 行由 offset[i] 到 offset[i+1]），和站名/地理索引。不可变 Sendable 快照与偏好一起传入查询。换城时完整替换，不跨版本复用路径下标。热更新不改写用户库。
- OTA 以随包信任根验签。manifest 将城市、版本、摘要和尺寸绑定。先写同卷暂存，验证后通过只读隔离连接做 SQLite 与图自检，再用 FileManager.replaceItemAt 替换，保留上一版。启动时验证活动包，损坏时按上一健康包、内置包回退。静态镜像与本地导入执行同一流程。私钥绝不入库。

## 窗口与姿态

实测 macOS 27.3 arm64、Xcode 27.2 (27B52)、Apple Swift 6.4.2、iOS 27.2 SDK。SwiftUICore.swiftinterface 显示 ReservedRegion 从 27.1 起可用，包含 frame、margins、isActive。按 [Apple Duo 布局指南](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) 在 GeometryProxy 坐标下查询 division 和 occlusion，折痕激活时沿实际矩形切割。外屏使用可拖拽面板，宽屏左图右表，部分折叠保留空白区域。窗口伸缩只重排，不重建查询、地图相机或输入。测试可注入几何，原生路径与注入路径分别记录。地图使用 Canvas、网格索引和分级站标，不依赖在线瓦片。

## 包和更新协议（实现）

根目录 Swift Package 以独立 target 导出各模块。MetroStore.CityStore 在只读 GRDB DatabaseQueue 内一次性装载，返回值中不带 SQLite 连接；stationStops、occurrences、outgoing、incoming、frequencies 都是连续 CSR。UserStore 在独立目录数据库 profiles 表按 city_id 编解码 UserProfile。收藏和常用地持久化 stable_id。步行覆盖键是来源站码、目标站码和两个行车轴，因排序变化不会失效。站名、英文、全拼、首字母和别名在装载时标准化，最近站用 WGS-84 大圆距离。两个同名不同地点带线路限定。

包的静态目录有 manifest.json、城市 ID 加 .metro。后者为单行 UTF-8 JSON、一个 LF、LZFSE 数据。Ed25519 签名输入为 UTF-8 编码的 metro-v1|cityID|version|size|packedSize|sha256|packedSHA256，整数为十进制，摘要为小写十六进制。公钥按行用 Base64 编码。签名绑定城市、格式、单调版本和压缩前后两组尺寸与摘要；不能使用包内自报的密钥。先验签与验证压缩包，再限长解压、核验库摘要、PRAGMA quick_check、外键、交路与可达性。内置库直接核验同一签名中的 SQLite 摘要。

PackManager actor 串行安装。Packs/<城市>/current 和 previous 各持有一份清单和城市库。首次安装在同卷移动完整目录，后续 replaceItemAt 保留备份，临时目录中的失败不影响活动库。启动先验活动库，损坏时恢复上一健康版本，再退到应用内签名基线。停用旧快照只释放内存，用户数据库不参与替换。镜像同步只接受 HTTPS 且单独比对公告清单与归档头。导入本地归档复用完整验签、反降级和自检流程。

## MetroMapUI

MapLayout 预编译线路形状并按站点对分组共线边。沿主交路先后顺序确定法向，交错排序的站点 ID 不会造成颜色交换。有向乘车和无向底图分离。归一化坐标建 64×64 网格，索引线段包围盒和站点。点击只检查触点半径覆盖的桶，先最近站点，再投影至带屏幕偏移的线段。固定网格的平均命中开销与局部密度有关。MapCamera 采用可逆平移缩放，手指下世界坐标固定，零倍率表示自动适配焦点包围盒。有显式镜头后窗口变化保留世界中心和倍率。

Canvas 单层绘制格网、水系、线网、乘车区间、方向、换乘及停站点。按线合并描边并裁去视口外片段。低倍率优先枢纽，放大显示站名。先放时限、起终点和换乘气泡，再做普通标签碰撞筛选。部分折叠时由父布局限定整个画布的安全矩形。双人实线赴约、虚线返程。系统辅助缩放和全程复位与手势使用同一镜头。

## 原生窗口与折痕

MetroOffline.xcodeproj 的应用目标直接依赖本地 Swift Package 的五个产品。iOS 18 起可用，Swift 6 默认 MainActor 与 Approachable Concurrency。WindowGroup 内每个 WindowRoot 有自己的 CityLibrary、MetroSession 及滚动位置，应用级共享 PackManager 与 UserStore。用户偏好通过稳定站键写入 SQLite。切换城市后新建对应的会话，更新同城包时重映射查询站点，避免沿用快照的数组下标。包地址和自动检查开关按城市保存，首次启动默认不联网。外部文件仅在系统文件选择器授权的访问范围内读取。

FoldPostureContext 从当前 GeometryReader 读取本地尺寸。iOS 27.1 起，按活动 division 的真实方向、frame 和 margins 计算禁区，宽度至少 28pt，occlusion 进一步裁掉硬件遮挡。没有活动分隔时按可用宽度切分面板或单手三档。地图和面板各有独立固定视口，裁切图层和触摸范围。独立几何测试可传入任意矩形。Debug 版 METRO_TEST_POSTURE 接受 compact、expanded、book、tabletop 四种输入以便在非折叠设备回归分区，正式版只读系统几何。

查询参数、当前方案、候选排序、输入草稿、个人步行覆写与显式镜头属于会话。窗口尺寸不参与计算任务标识。时间、偏好或站点确实改变时，PlanInput 在并发任务内创建路由器和计算结果，取消的任务不发布结果。时钟刷新仅影响“现在出发”和实际跨运营日。自动适配镜头只根据地图安全视口重算，手势操作后的显式世界坐标与倍率不因旋转改变。双人看板头部仅出现在未分隔的展开屏，横向时间轴两行共用一个秒到像素的线性映射，饭后常规路线、红线兜底在明细中分列。

### 窗口连续性与验证

地图由画布和前景控件组成。底图可向系统安全区延伸，画布标签布局根据当前视口和实际测得的状态栏、图例、按钮矩形避让，优先保留所选行程的站点。前景控件和投影裁切在折痕一侧。面板用窗口坐标算手势位移，避免移动把手改变自己的参考系。滚动按规划模式或详情页保存，只在用户滚动停稳时写入。宽屏内容能整页显示时，系统短暂钳制的零偏移不覆盖原值。主动改变起终点会回到首行。

“现在出发”重新激活或跨分钟刷新，若路网、日型、偏好、起终点与目标相同，沿用镜头并按交路与上下车站匹配选择。已过收车点的路线不再可用时才回到现有首选。其余模式的秒钟变化不触发重算。

调试构建在验收进程显式传入 `METRO_OFFLINE_AUDIT` 时注册拒绝 HTTP(S) 的 URLProtocol。一次运行的唯一标识对应缓存目录内的启用和尝试标记。功能场景要求启用且未尝试，单独的手动检查对照要求确实出现尝试，返回未连接到互联网的系统错误。正式版去掉这段诊断。原生折叠测试由宿主机发出模拟器铰链、旋转事件，App 内不编入任何宿主控制组件。

系统辅助字号下，紧凑窗口在选齐两站时打开高档面板，先读出进站、站台和到达时刻。完整方案采用可展开的纵向列表，按需求创建各行，保留所有中转点。常规字号保留横向方案卡。车站、步行校准与普通路线共用同一份有向边和步速偏好。个人耗时不会覆盖原有的同台方向约束或出站提示。
