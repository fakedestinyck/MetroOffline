# MetroOffline

上海地铁离线规划工具。首次安装即含验签过的路网，打开后可以查站、看图、规划普通行程、查回家末班车，或者替两个人选约见地点。无需账号。所有行程在设备上计算。上海包已预填 [fakedestinyck/MetroOffline](https://github.com/fakedestinyck/MetroOffline) 的 Release 地址。启动检查默认关闭。在「出行与离线设置」的上海离线包中点「检查更新」，可直接安装通过验签的新版数据，无需重装 App。

[Duo 竖屏与公告验收](Verification/Unfolded/README.md) · [选站与班距验收](Verification/Rework/README.md) · [运行截图与逐图验收](Verification/README.md) · [阶段记录及真实案例](PROGRESS.md) · [数据来源和取舍](DATA_AUDIT.md) · [架构](ARCHITECTURE.md) · [算法](ALGORITHM_SPEC.md) · [已修复问题和边界](KNOWN_ISSUES.md)

## 使用

- **选站**　点开起点、终点或任一约见栏位，顶部会显示正在填写的目标。可以直接点地图、选择附近或常用站、按线路选站，也可以点输入框搜索。没有常用站时，左右滑动浏览换乘枢纽。线路列表右侧的 ⓘ 打开详情，顶部按钮仍可填回原栏位。在双人约见主界面点地图，详情会优先提供第一个空位，也可点「填入约见」任选一个栏位。
- **查回家末班车**　点地图上的车站或搜索站名。在车站详情用房屋图标设工位、住家。回到首页点「回家末班车」。若已选起点，优先从该处出发。可以按「工作日」「周五延时」「周六延时」「节假日」预览，切回「今日」才应用当天的调休和临时公告。
- **读懂时限**　第一列是扣除进站步行及停检缓冲后的建议进站时刻。第二列是站台候车截止。「精确时刻」有官方发车锚点。「保守推算」给出候车截止、最大发车间隔与允许的发车上界。日间加密时段若只公布平均间隔，会沿用同线同日型低谷的显式上界作为规划假设。延时段独立取值。上界不代表某班列车恰在那一分钟发车。「数据不足」会列出原因并隐藏承诺。次日 04:00 换运营日。
- **比较路线**　外屏与 Duo 展开竖屏均为上图下表，拖动或轻点把手可切换三档。展开竖屏默认面板占可用高度的 52%，常规字号下可同时比较三张路线卡。展开横屏左图右表，双人约见把出行条件放到顶部。半折时书本态和桌面态分别避开竖向、横向折痕。开启辅助字号后，选齐两站会展开紧凑面板，点「比较」可逐条浏览其余方案。点换乘步骤可定位到地图，点车站可查首末班、设起终点或点某个方向的步行耗时做个人校准。普通路线支持现在、指定出发或指定到达，候车按时段估计。
- **双人约见**　填两人的工位、住家、下班窗口、可等时长和聚会时长。横向切换七种目标，点「全部」检索候选或合并近似站。两行甘特图共用时间刻度。绿色为聚会，红线是双方中更早的最晚进站限制。下方各自的「返程」是聚会结束即走的路线。点开任一成员卡，查看详细方向和留至收车前的兜底路线。
- **查站、查线**　支持中文、英文、拼音、首字母、常用标签。点「附近车站」才请求定位，坐标在设备上与 WGS-84 库计算直线距离。不授权仍可手动搜索。地图支持捏合、双击、拖动、点线和点站。
- **运营公告**　「今日」查询遇到相关线路的运营提醒，结果顶部会出现橙色标题。点开可看离线摘要，点「官网原文」才交给浏览器打开。普通资讯在「设置 → 运营公告」中可查。
- **设置**　点滑杆按钮或地图离线状态。可启停出站换乘、市域机场线和磁浮线，调整步速、安全余量和更新方式。出站再进站另计安检及适用的停检余量。收藏、工位、住家及个人校准存入独立的 `user_state.sqlite`。

内置上海包 `cn-shanghai`，版本 `2026121601`。包含 1–18 号线、浦江线、机场线、磁浮线，合计 21 线、418 个可选地点、532 个线路站点。机场线与磁浮默认不参与规划。发车时刻、可用班距和行车方向依据运营资料，优先于视觉稿中的示例数字。站内步行及区间时间含估算值，临时调度、排队和现场延误可能改变实际结果。

## 打开工程与安装

使用完整的 Xcode 27.2、对应的 iOS SDK 和 Swift 6。部署目标为 iOS 18，活动折痕和遮挡 API 从 iOS 27.1 起可用。单纯安装 App 无需 Python、Node、数据私钥或本地服务。首次构建需要取得锁定的 GRDB.swift 7.11.1，依赖缓存与运行时路网相互独立。

```bash
xcodebuild -version
xcrun --sdk iphonesimulator --show-sdk-version
xcodebuild -resolvePackageDependencies -project MetroOffline.xcodeproj -scheme MetroOffline
open MetroOffline.xcodeproj
```

### 在模拟器使用本地构建包

按下方构建命令生成的 `dist/MetroOffline-Simulator.zip` 使用本地 ad hoc 签名，可直接在 iOS 模拟器运行。在仓库根目录填写已启动的模拟器 UDID，执行以下命令。压缩包是本地交付物。新克隆仓库时可在 Xcode 直接运行，或按下面的 Release 构建命令重建。

```bash
xcrun simctl list devices booted
unpacked=$(mktemp -d)
ditto -x -k dist/MetroOffline-Simulator.zip "$unpacked"
xcrun simctl install "$DUO" "$unpacked/MetroOffline.app"
xcrun simctl launch --terminate-running-process "$DUO" org.metrooffline.MetroOffline
```

```bash
xcodebuild -project MetroOffline.xcodeproj -scheme MetroOffline -configuration Release \
  -destination "platform=iOS Simulator,id=$DUO" -derivedDataPath .audit/Ship \
  CODE_SIGNING_ALLOWED=NO clean build
app=.audit/Ship/Build/Products/Release-iphonesimulator/MetroOffline.app
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
mkdir -p dist
ditto -c -k --norsrc --keepParent "$app" dist/MetroOffline-Simulator.zip
```

上述两步签名方式只用于模拟器分发，避免在归档里的应用标识中附带开发机的团队前缀。直接用 Xcode 运行模拟器时无须单独执行。路网数据仍由 Ed25519 单独验签。

### 安装到自己的 iPhone Duo

> [!IMPORTANT]
> **日常真机使用务必切到 Release。** 在 Xcode 选择 `Product → Scheme → Edit Scheme → Run → Info`，将 `Build Configuration` 设为 `Release`，再按 ⌘R 安装。部分版本直接在 `Edit Scheme → Run → Build Configuration` 显示这项设置。未优化的 Debug 更适合断点调试。以同一约见场景为例，Release 比 Debug 快约 20 倍。本轮 iPad 模拟器的计算耗时从 [Debug 的 58.3 ms](Verification/Rework/iPad/meetup-debug.png) 降至 [Release 的 3.0 ms](Verification/Rework/iPad/meetup-release.png)，约快 19.4 倍。设备、负载和路线都会影响实际倍数。
>
> **免费 Apple ID 的 Personal Team 描述文件自签发起有效 7 天。** 到期后连接手机，在 Xcode 用原团队和原 Bundle Identifier 重新构建、签名并安装。保留手机上的 App 可以避免主动清空个人数据。参阅 [Apple 个人团队说明](https://developer.apple.com/help/account/basics/about-your-developer-account/) 与 [Xcode Scheme 设置](https://developer.apple.com/documentation/xcode/customizing-the-build-schemes-for-a-project)。

1. 在 Xcode 的 Settings → Accounts 添加 Apple 账号。打开工程里的应用目标 `MetroOffline`，在 Signing & Capabilities 选择自己的 Team，保留 Automatically manage signing。若默认标识 `org.metrooffline.MetroOffline` 无法注册，给 Debug 和 Release 设同一唯一 Bundle Identifier。只有在真机跑 UI 测试时才需另配测试目标。
2. 连接解锁的设备，配对并信任开发电脑。在手机的「设置 → 隐私与安全性 → 开发者模式」启用并按提示重启、确认。参阅 [Apple 开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) 和 [设备运行指南](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)。
3. 选择 `MetroOffline` scheme 和这台 iPhone Duo，按 ⌘R。保留 App 内的 `trust.txt`、`manifest.json` 和城市库三者成套，Xcode 代码签名与数据签名用途不同。
4. 首次打开看离线状态和验签结果。关闭网络后查「静安寺 → 江苏路」，再旋转并折叠，确认时限仍在。真机不设 `METRO_TEST_POSTURE`。Duo 的物理折痕由系统提供，支持资料见 [Apple iPhone Duo](https://developer.apple.com/iphone-duo/prepare/)。

**在本机保存签名设置**　[App.xcconfig](Configuration/App.xcconfig) 可选读取 Git 已忽略的 `Configuration/Signing.local.xcconfig`。把下面两行中的示例值替换为自己团队的真实值即可同时作用于 Debug、Release 真机构建。已配置过的本机请沿用原值。模拟器继续使用 `org.metrooffline.MetroOffline`，方便执行验收脚本。删除 App 会移除容器中的个人数据。

```xcconfig
DEVELOPMENT_TEAM[sdk=iphoneos*] = YOUR_TEAM_ID
PRODUCT_BUNDLE_IDENTIFIER[sdk=iphoneos*] = com.example.MetroOffline
```

## 自动验证

从仓库根目录执行。Python 只用于数据和验收工具。`Scripts/verify_integrity.sh` 检查源码、未入库的私钥、SQLite 和 20 组设计配色，跑 Python、Swift Debug、Release，并在 macOS 明确禁止网络的进程中复跑已编译的 Swift 套件。SwiftPM 的内层沙箱在最后一步关闭，由外层 `deny network*` 接管。使用已准备好依赖的机器。

```bash
python3.12 -m venv .venv
.venv/bin/python -m pip install -r DataPipeline/requirements.txt
Scripts/verify_integrity.sh
xcrun simctl list devices available
```

在 Xcode 安装对应 Simulator 运行时，选择独立测试设备。下例中的变量填写模拟器 UDID。`simulator_checks.py` 会运行 XCUITest、保留 xcresult，在检查点调用 `simctl io screenshot` 抓取活动显示器原图。每次使用新的输出目录。普通 iPhone 全套脚本会在该模拟器上临时授权定位并在测试后清除坐标、重置该应用的定位权限。请用未配置个人偏好的专用模拟器。

```bash
xcrun simctl bootstatus "$PHONE" -b
xcrun simctl bootstatus "$PAD" -b
xcrun simctl bootstatus "$DUO" -b
Scripts/verify_integrity.sh "$PHONE"
python3 Scripts/simulator_checks.py "$PAD" .audit/pad testRailway testMeetup testRotateStation testResizeWindow
for size in large accessibility-large accessibility-extra-extra-extra-large; do
  xcrun simctl ui "$PHONE" content_size "$size"
  python3 Scripts/simulator_checks.py "$PHONE" ".audit/phone-$size" testReadableText testStation
done
xcrun simctl ui "$PHONE" content_size large
```

Duo 的角度驱动只在 Mac 上运行。用 Node 24、npm 和完整 Xcode 编译固定版本的 `@appium/coresim`，脚本将其本地 HID 等待延长至 1.1 秒，产物留在 `.audit/simqa`。控制器不链接 App，也不向被测 SwiftUI 注入姿态。若以后运行时改变了屏幕编号，可以在 Simulator 手动设置角度、旋转后指定 `--display` 采集静态检查点。

```bash
Scripts/setup_duo.sh
python3 Scripts/simulator_checks.py "$DUO" .audit/outer testOuter testFoldContinuity testScrollRestoration testSheetAndZoom --pose outer
python3 Scripts/simulator_checks.py "$DUO" .audit/portrait testRailway testMeetup testSheetAndZoom testAdvisory testNoticeArchive --pose portrait
python3 Scripts/simulator_checks.py "$DUO" .audit/pickers testMeetupLinePicker testMeetupMapPicker testMeetupStationAssignment testNestedPickerDetails --pose expanded
python3 Scripts/simulator_checks.py "$DUO" .audit/open testRailway testConfidence --pose expanded --configuration Release
python3 Scripts/simulator_checks.py "$DUO" .audit/table testPortraitStation testStation --pose tabletop
python3 Scripts/simulator_checks.py "$DUO" .audit/book testRotateStation --pose book
xcrun simctl ui "$DUO" appearance dark
python3 Scripts/simulator_checks.py "$DUO" .audit/dark testMeetup testConfidence testRailway --pose expanded --configuration Release
xcrun simctl ui "$DUO" appearance light
```

独立的 Debug 断网记录在 `offline.log`。对照测试向两个保留的 `.invalid` 目录主动检查更新，必须观察到两次拦截，随后重新查线。核心测试必须没有 HTTP(S) 尝试。Release 不编译拦截器。模拟器不能证明实体屏持续刷新率或蜂窝射频已关闭。

## 重建数据和发布

### 不联网的重建

仓库含 [归一化快照](DataPipeline/Snapshots/cn-shanghai.json.gz)、[基础配置](DataPipeline/Overrides/cn-shanghai.json)、[换乘覆写](DataPipeline/Overrides/cn-shanghai-transfers.json)、[日历](DataPipeline/Overrides/cn-shanghai-calendar.json) 和已签名的 App 基线。`build.py` 的默认输出会写入 App 资源。检查重建时要显式指定临时输出，避免只改数据库导致旧签名失效。

```bash
mkdir -p .audit/rebuild
.venv/bin/python DataPipeline/build.py --output .audit/rebuild/city_cn-shanghai.sqlite
.venv/bin/python -m unittest discover -s DataPipeline/Tests -v
Scripts/release_checks.sh .audit/rebuild
```

重建测试比较 SQLite 逻辑内容，并独立验证随包文件的 SHA-256。不同 SQLite 版本可能生成不同的数据库文件头，不能用重建后的文件搭配原始签名。

### 抓取、自动分级和生成候选

```bash
mkdir -p dist
.venv/bin/python DataPipeline/sources.py --output dist/cn-shanghai.json.gz
.venv/bin/python DataPipeline/candidate.py --source dist/cn-shanghai.json.gz --destination dist
Scripts/release_checks.sh dist
```

- `sources.py` 通过 HTTPS 采集上游，原始缓存放在 `DataPipeline/cache`。开发时可加 `--cache` 重用已有响应，缺失的文件仍会补抓。完全离线复验直接用已提交快照。两台 Overpass 实例均不可用时，仅当官方线路、站名、站码集合与已审快照完全一致才可复用原 WGS-84 坐标，保留其采集日期。任何新站都需要完整的新坐标。时刻表不可用、表结构变化或缺少可信依据时须先修复采集，保留原健康包。
- `candidate.py` 计算内容指纹，排除仅版本和抓取日期变化。已有发布时，下载上一版 `network.json` 为 `prior/network.json`，在上述候选命令后加 `--previous prior/network.json`。新版本取上海本地日期序号、内置版本加一、上一发布版本加一的最大值。只有首发、实质变化、基线超前或显式 `--force` 才请求发布。强制发版仍须通过所有校验。
- 公告的新增和修改会进入业务指纹，无需逐篇放行。磁浮图片摘要发生变化时记录警告，沿用已核验的参数。官方两张可比表冲突会阻止发布，OpenMetro 与官方时刻的差异在 `operator_overrides` 输出。
- 确认所有黄金案例与运营方一致后再签名。`Scripts/release_checks.sh` 设置 `METRO_CANDIDATE`，让路径、约见、站线、图约束和性能测试实际读取新库。测试若反映真实运营变化，应附证据更新预期，并同步 [数据审计](DATA_AUDIT.md)。旧客户端继续使用原包，直到获得更高版本的有效签名包。

### Ed25519 密钥和轮换

本机初始密钥在 Git 忽略的 `.keys/data.key`，仅本人可读写。仓库内 `App/Resources/trust.txt` 仅含公钥，每行一个 Base64 编码的 Ed25519 原始公钥。克隆获得的公钥足以读取内置版本。私钥须单独做加密备份，不要提交、记录到日志、放进 App 或 Release。

**签名与验收**　`DataPipeline/sign.sh` 优先从进程环境读 `METRO_SIGNING_KEY`，本地未设置时从 `.keys/data.key` 读取。内容为 32 字节原始私钥的 Base64，文件路径、PEM 和 Apple 签名证书均不能代替。公钥不在信任列表内会拒签。

```bash
DataPipeline/sign.sh dist/city_cn-shanghai.sqlite dist
METRO_RELEASE_DIRECTORY="$PWD/dist" swift test -c release --no-parallel --filter StorageTests.signedDelivery
```

**首次自建或日常轮换**

1. 用新的、不存在的文件名生成独立密钥。工具拒绝覆盖已有密钥。

```bash
umask 077
mkdir -p .keys
swift DataPipeline/Sign.swift keygen .keys/next.key .keys/next.pub
printf '\n' >> App/Resources/trust.txt
cat .keys/next.pub >> App/Resources/trust.txt
printf '\n' >> App/Resources/trust.txt
swift test --filter StorageTests.signedDelivery
```

2. 先给设备安装同时信任旧、新公钥的过渡版。确认已安装城市库和旧基线仍能读取。已发布旧版只认识旧公钥，不能通过让旧版下载陌生签名来引入新信任根。
3. 以新私钥签下一份更高版本候选。下列命令仅从受限文件读取密钥，运行时关闭 shell 调试回显。

```bash
METRO_SIGNING_KEY="$(cat .keys/next.key)" DataPipeline/sign.sh dist/city_cn-shanghai.sqlite dist
METRO_RELEASE_DIRECTORY="$PWD/dist" swift test -c release --no-parallel --filter StorageTests.signedDelivery
```

4. 更新 GitHub Actions 的签名 secret 和本地签名环境，发布新包，验证设备安装与冷启动。若要随 App 提升内置版本，将通过验证的数据库、配套清单、源快照一起提交，并同步 `build.py` 的基线版本与重建测试。
5. 确保内置库和需要继续使用的离线包均已由新密钥签名，验证新版本可独立恢复，再从下一版应用中移除旧公钥。私钥泄露时应立即停用发布密钥，重新审查数据并尽快通过可信应用分发渠道移除旧根。离线旧版在更新 App 之前仍会信任旧根。

### GitHub Actions 自动更新

[运营公告目录](https://service.shmetro.com/yygg/index.htm) 每次采集都会进入[自动分级](DataPipeline/notices.py)。[日历覆写](DataPipeline/Overrides/cn-shanghai-calendar.json) 中已有的编号优先，同一编号可有多条精确规则。新公告无需人工修改 JSON。

| 级别 | 判定 | App 行为 |
| --- | --- | --- |
| 1 · 明确限制 | 日期、时段、实际站线和动作均可确定 | `closed`、`skip`、`early_end` 约束相关站点的上下车与候车。 |
| 2 · 运营提醒 | 命中风险词，范围或时间仍有歧义，或细节在图片里 | `advisory` 只在所选路线或双人行程匹配时显示。排序、候车上界和返程时限保持不变。 |
| 3 · 普通资讯 | 没有运营风险词 | `info` 按原文归档，用户可在设置中浏览。 |

主表采集失败、换乘时刻冲突、图不连通、时刻倒挂或黄金用例失败仍会阻止发布。签名和生产安装器校验通过后才创建 Release。

#### 初次配置与日常发布

1. [数据工作流](https://github.com/fakedestinyck/MetroOffline/actions/workflows/data-pipeline.yml) 使用默认分支 `main` 上的 [data-pipeline.yml](.github/workflows/data-pipeline.yml)。仓库或组织策略需允许工作流持有 `contents: write` 以创建 Release。不要给来自不受信任分支的构建暴露签名密钥。
2. `METRO_SIGNING_KEY` 来自仓库 Settings → Secrets and variables → Actions，值须与当前信任根匹配。参阅 [GitHub Actions 密钥](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets)。
3. 定时任务和默认的 **Run workflow** 使用实时数据。`collect` 在 `ubuntu-latest` 运行 `python3 DataPipeline/cos_relay.py collect --output cn-shanghai.json.gz`，获取 OpenMetro 和 Overpass 数据，将查询所需的站码和线路顺序写入腾讯云对象存储（COS）。内地节点据此采集上海地铁和机场官网数据并回传 COS。云端合并快照后，通过[同次运行的临时附件](https://docs.github.com/en/actions/tutorials/store-and-share-data)交给发布作业。定时为每周二、五 19:17 UTC，即上海时间每周三、六 03:17。定时任务可能排队，详见 [GitHub 工作流事件](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule)。
4. `verify-and-publish` 在 [xcode-27](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) 上使用 Xcode 27.2 和 Python 3.12 验证基线、比较指纹、回归测试新库、签名、检查安装并[发布 Release](https://cli.github.com/manual/gh_release_create)。仅在签名步骤注入私钥。标签为 `data-cn-shanghai-<版本>`，附件含 `manifest.json`、`cn-shanghai.metro`、`network.json` 和 `cn-shanghai.json.gz`。后两项供运维审计与比较。该工作流将数据 Release 设为 latest，若仓库还发布其他产品，推荐给数据单独维护发布源。
5. `sync-cos` 下载最新正式数据 Release，验签后[同步镜像](DataPipeline/cos_publish.py)。先写入并回读核对离线包，再更新清单。若仅镜像同步失败，修复后单独重跑 `sync-cos`，已发布的版本仍可通过 GitHub 获取。

#### COS 与内地采集节点

存储桶保持私有。云端和内地节点各用一个独立的腾讯云访问管理（CAM）子账号，按下表限定到具体对象。仅最后两项设为 `public-read`，允许 App 匿名读取。

| COS 对象 | 云端权限 | 内地节点权限 |
| --- | --- | --- |
| `metrooffline/relay/request.json` | `PutObject`、`DeleteObject` | `GetObject` |
| `metrooffline/relay/response.json.gz` | `GetObject`、`DeleteObject` | `PutObject` |
| `metrooffline/shanghai/cn-shanghai.metro` | `GetObject`、`PutObject`、`PutObjectACL` | 无需授权 |
| `metrooffline/shanghai/manifest.json` | `GetObject`、`PutObject`、`PutObjectACL` | 无需授权 |

- 两端的 `METRO_COS` 均为 JSON 对象。`bucket` 填含 APPID 的完整桶名，`region` 填地域标识，`id` 和 `key` 分别填本端的 SecretId 和 SecretKey。云端存入同名 GitHub Actions Secret，内地节点用受限环境文件注入容器。真实配置不入库、不输出到日志。轮换时先替换对应端的密钥，验证一次完整采集和同步后再撤销旧密钥。
- 内地节点以普通用户运行 Python 容器，部署同一版本的 `DataPipeline/cos_relay.py`、`sources.py`、`notices.py`，安装 curl，并按[依赖清单](DataPipeline/requirements.txt)安装 `lxml`、`cos-python-sdk-v5`，确保 `DataPipeline/cache` 可写。启用 systemd 定时器，每分钟从项目根目录执行一次 `python3 DataPipeline/cos_relay.py worker`。节点只需连接 COS、上海地铁和上海机场官网，无需连接 GitHub 或持有签名密钥。
- [采集器](DataPipeline/cos_relay.py)只处理有效期内的请求。云端只接受本次请求的结果，结束时清理两份中转文件。超时先检查定时器、节点时钟、对象权限及官网直连。维护时可在默认分支手动勾选 `use_bundled_snapshot` 跳过实时采集，直接使用[内置快照](DataPipeline/Snapshots/cn-shanghai.json.gz)。快照可能早于线上数据，发布前应核对时效。`force` 只控制指纹未变时是否发版。采集失败不会自动回退。

#### App 更新地址

在「出行与离线设置」→「上海离线包」的「HTTPS 镜像目录」中，每行填写一个公开可读的 HTTPS 目录。第一行填 COS 中 `metrooffline/shanghai/` 的完整公开目录地址，第二行保留 `https://github.com/fakedestinyck/MetroOffline/releases/latest/download` 备用。省略文件名、账号、查询参数和片段。从未设置镜像时，上海默认使用 GitHub，其他城市为空。手动清空地址后重启不会自动填回。

「启动时自动检查更新」默认关闭。手动或启动检查会按顺序尝试镜像，遇到超时、旧清单、签名或文件校验失败会继续检查下一项，安装第一个通过完整校验的更高版本后即停止。若无法连接镜像，把 `.metro` 放进「文件」，在离线包设置选择「本地导入」。首次导入其他城市后，在设置中切换。不接受直接导入 SQLite。遇坏包须发布已核实、版本更高的包。活动目录损坏时自动回退到最近健康版本或内置库。

#### 首次运行

首次推送后可在 Actions 的 **Shanghai data pack** 选择 **Run workflow**，或在已认证的 GitHub CLI 中执行以下命令。首发没有上一版指纹，无需 `force`。

```bash
git push -u origin main
gh workflow run data-pipeline.yml --repo fakedestinyck/MetroOffline --ref main
gh run list --repo fakedestinyck/MetroOffline --workflow data-pipeline.yml --limit 1
```

发布后可核对[最新清单](https://github.com/fakedestinyck/MetroOffline/releases/latest/download/manifest.json)和[上海签名包](https://github.com/fakedestinyck/MetroOffline/releases/latest/download/cn-shanghai.metro)。自托管前按 [数据来源与许可说明](DATA_AUDIT.md) 核实计划分发范围，保留数据来源、署名和适用的许可证。

## 加入北京、广州、深圳或香港

一个归档只含一个城市。客户端按 `city_id` 与包内时区加载，城市采集和规则独立维护。当前只附上海正式包。下面是扩展步骤，其他城市必须接入并核验各自运营方资料后才能发布。

| 城市 | 建议标识 | 服务时区 | 应单独核验的规则 |
| --- | --- | --- | --- |
| 北京 | `cn-beijing` | `Asia/Shanghai` | 环线清客站、支线、机场线路计费和首末交路 |
| 广州 | `cn-guangzhou` | `Asia/Shanghai` | 分支、跨市共线、同名站及运营日例外 |
| 深圳 | `cn-shenzhen` | `Asia/Shanghai` | 快慢车、跨线运行、口岸末班与节前安排 |
| 香港 | `hk-mtr` | `Asia/Hong_Kong` | 双语别名、口岸收车、同台换乘及独立假日历 |

1. 新建城市专用采集器与覆写文件，保留快照、上游版本和证据。上海的 `sources.py`、`services.py`、`build.py` 包括本地字段、服务范围和校验门槛，应只对上海使用。可参考 [第二城市回归夹具](Tests/MetroTests/TestSupport.swift) 的表关系与 [换城测试](Tests/MetroTests/StorageTests.swift)。
2. 使用 [schema.sql](DataPipeline/schema.sql) 建 `city_<city_id>.sqlite`。保留 application_id、user_version 和列顺序。每张表只写所属城市，整数索引从 0 连续。`stations.stable_id`、`stops.code` 必须跨版本稳定，不能把重排后的索引当用户收藏键。南北广场、站外换乘及同名异地按物理可达性建模。地图用归一化 x/y，定位用 WGS-84。配齐检索名、别名、线路制式、六位十六进制底色和文字色。
3. 写入两方向正耗时区间，换乘站每对不同线路必须有基准有向边，可另加指定行车轴的特例。给出步行、安检、停检、来源和说明。按实际服务拆分交路和 `pattern_stops`，`axis` 取 ±1，时间为当地运营日秒，跨午夜加 86,400。环线用二倍展开并标明一圈长度，清客交路在终点截断。日型掩码工作日、延时工作日、周末、延时周末分别为 1、2、4、8。缺可靠上界时 `max_gap` 留空。把当地放假、补班、停站影响单独写入日期表和公告表。
4. 为新城市添加连通、站序、时刻、三态、普通和约见的黄金路径。保持上海基线回归不变。为该城市单独生成版本和指纹、运行自己的发布门禁，复用 `DataPipeline/sign.sh`、信任根、清单和 `PackManager`。用独立目录托管包，切换两次以验证工位、住家、收藏、个人换乘和路网均未串城。
