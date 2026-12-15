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
