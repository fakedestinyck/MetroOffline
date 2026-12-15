# MetroOffline 进度与恢复

验收依据为根目录 CODEX_PROMPT.md 第九节。每阶段先验证，再记录并提交。时间以 Asia/Shanghai 为准。

- [x] Phase 1 · 仓库初始化、SDK 盘点、上游实探、数据与算法设计
  - [x] 2026-12-15 初始化 main，通读需求和视觉规范，逐张读取 REF 01–05。
  - [x] 核对模拟器、SDK 接口和上游字段、覆盖与许可。
- [x] Phase 2 · 抓取、归一、换乘校准、日历与公告、拓扑及时间校验、签名内置库
- [x] Phase 3 · Swift 包、双库、快照与检索、更新验签回滚、多城热切换
- [~] Phase 4 · 多准则路径、三态反推、交路边界、黄金路径与耗时
- [ ] Phase 5 · 四向剖面、时间联立、七目标、黄金约见与耗时
- [ ] Phase 6 · Canvas、LOD、空间索引、手势和路径渲染
- [ ] Phase 7 · 自适应应用、会话、路线与约见、站线详情、离线更新入口
- [ ] Phase 8 · 自动回归、双配置编译、模拟器交互、离线与静态审计、截图比对、维护手册

## 恢复

先检查 git status、git log -5、KNOWN_ISSUES.md，再从首个未完成项继续。保护原始需求与五张图。单独记录真实数据缺口，不以设计图中的演示数字替代运营事实。

## Phase 1 · 2026-12-15

- xcodebuild -version、swift --version、xcrun --sdk iphonesimulator --show-sdk-version、xcrun simctl list devices available 与 SDK 接口核对通过。Xcode 27.2、Swift 6.4.2、iOS 27.2，Duo、iPhone 18 Pro 和 iPad Pro 均可用。
- 分别浅克隆 OpenMetro、shmetro-api、RMG，curl 请求官网、API、OSM、放假通知及补充资料。工作目录 .audit 下的探测快照只作审计缓存，不纳入源码。python3 .audit/verify_probe.py 通过，站线差集双向为空，417 站、530 线路站点、1,436 行时刻，6 条延时线，276 个线上线下换乘秒数一致，OSM 744 个要素覆盖全部站名。详见 DATA_AUDIT.md。下一步把核验写入可重建管线。

## Phase 2 · 2026-12-15

- .venv/bin/python DataPipeline/sources.py --cache（复用 Phase 1 请求并增量采集）；.venv/bin/python DataPipeline/build.py；.venv/bin/python -m unittest discover -s DataPipeline/Tests -v，8/8 通过。缺边、倒序、异常坐标、源冲突与新增公告均阻断。新站补全与全图双向可达通过。独立重建 cmp 完全一致。
- 21 线、418 个独立地点、532 线路站点、1,024 有向区间、328 有向换乘（含 42 方向特例）、130 运行交路、2,071 个交路停靠记录、165 时段、86 日历例外、9 条运营影响。详见 DATA_AUDIT.md。
- swift DataPipeline/Sign.swift keygen .keys/data.key App/Resources/trust.txt 首次生成本机密钥；DataPipeline/sign.sh App/Resources/city_cn-shanghai.sqlite dist 签名、验签和 LZFSE 往返成功。内置 454,656 字节，压缩 121,602 字节，版本 2026121501。私钥 0600 被 Git 忽略，不能随项目发布。后续发布工作流将在黄金测试可用后接入。

## Phase 3 · 2026-12-15

- swift package resolve 锁定官方 GRDB 7.11.1；swift test 和 swift test -c release 各 8/8 测试通过（含 8 条检索参数）。启动基线实签验证、双库隔离、本地导入、第二城市热切换、错误协议、假签、篡改、损坏图、降级和三级回滚均通过。
- 完整读库至 CSR（含搜索键，12 次）Release 首次中位 2.37 ms，复测 3.04 ms，Debug 首次中位 10.57 ms。这里不包含发布前 PRAGMA、验签或 UI 渲染。恢复时使用 swift test 读取工程内 App/Resources，测试不需要私钥。
