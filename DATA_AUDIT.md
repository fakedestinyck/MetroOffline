# 上海数据审计

2026-12-15 开始。分开统计物理换乘站、线路站点、运行交路与实际班次。记录请求地址、抓取版本、可用性和分歧。无来源的分钟数不得作为精确班次发布。

## 第一次抓取 · 2026-12-15 17:19–17:24 CST

### 拓扑与底图

- [OpenMetro](https://github.com/Naptie/openmetro/tree/027535bc4977ed11637767039fbcea0de8acfd67/data/cn-shanghai) 浅克隆成功，版本 027535b，许可 MPL-2.0。仓库中上海数据 9 月 21–24 日生成。[站间换乘 API](https://openmetro.dev/api/networks/cn-shanghai/transfers) HTTP 200，省略 source_id，但 276 对键和秒数与仓库一致。web/MetroMap.svelte 用 MapLibre 分层绘制，按缩放显隐，沿原绘制路径截取行程，fitBounds、flyTo 负责镜头。客户端不引入其在线底图或 JS。
- records 封装中 stations 有 417 个地点，stops 为 530 个线路站点，含 1–18、41 浦江、51 市域机场。用站点 ID 和 line_id 关联 23 条形状，516 个双向区间，276 条有向换乘及 1,238 条时刻。segments 全部标为 planner，分钟舍入丢精度。换乘秒数 60–900，42 条是 180 秒，东方体育中心六条均为 180，上海火车站 3↔4 的 720 秒不适合同向共线换车。不能对全城无差别使用三分钟。
- [上海地铁电子图](https://m.shmetro.com/interface/metromap/metromap.aspx) 200，levels[0].locations 含 534 项。剔除四个环线文字、去尾空格后覆盖全体站名。x/y 仅作示意图坐标。OpenMetro location 为 GCJ-02，不能直接用于 CoreLocation。[OSM Overpass](https://overpass-api.de/api/interpreter) 首次复杂查询 406，分离条件、标识客户端后成功。查询 nwr railway=station，南西北东边界 30.60/120.90/31.65/122，数据时间 09:22:21 UTC，744 个要素。归一中点字符后按站名覆盖全部 417 站，需继续按位置去重。署名 © OpenStreetMap contributors，[ODbL](https://www.openstreetmap.org/copyright)。
- [RailMapGen](https://github.com/railmapgen/rmg-palette/blob/075cab1a21be6d96522c55348ca863a32b3f96ac/public/resources/palettes/shanghai.json) 和运营方 lines 色值有分歧。例如 2 号线为 #82BF25 和 #8CC220。显示按 DESIGN_SYSTEM.md 的 #97D700 配 #162100，保留原始上游颜色作比对。磁浮取 RMG #1C5F5B。

### 时刻与秒数

1. [上海地铁首末班](https://service.shmetro.com/hcskb/index.htm)、[换乘表](https://service.shmetro.com/hcczskb/index.htm)、[最晚上车](https://service.shmetro.com/zuiwantime/index.htm)、[公告](https://service.shmetro.com/yygg/index.htm) 均 200。首末班页面包含间隔表和动态取数 JS，另有旧区间隐藏表。实际调用 [fltime](https://m.shmetro.com/interface/metromap/metromap.aspx?func=fltime&line=4) 抓齐 20 线 1,436 行，线路与站名集合跟 OpenMetro 双向差集均空。康文路、呼兰路 1/18、蟠祥路·国家会计学院、西岑在营。[江杨南路暂缓](https://www.shanghai.gov.cn/nw4411/20251223/70f2e34ec5d64466869adc626c160961.html)，18 号线 1848 后直连 1850。应以运营站点为准。
2. stat_id 左补零与 stops.source_id 交叉，description 划分交路。first_time、last_time 中的 -- 为无该项，arrival 标记区分到达。last_time_desc 的 weekday 索引按周日开始，页面 getAddTime 用第 5 项（周五），第 6 项为周六。非零线路集合严格为 1/7/8/9/10/13。过往 dateday 仅月日、无年份，不能覆盖新年日历。夜间使用其他时段显式区间上端，平均值不能冒充上界。
3. 4 号线每方向 27 行含重复宜山路，另有 54 行终到宜山路。上海火车站 21:50/22:55 内圈往宝山路、海伦路、大连路，22:13/23:18 外圈经中潭路。终到宜山路分别 23:38、23:39。REF 02 对大连路的方向标反。13 号线仅金运路～华鹏路延时，中科路往金运路仍 22:35。18 号线呼兰路往航头 22:19，长江南路往航头 22:30，不能照抄 REF 01 的 22:53、晚出发 14 分。按真实路径展示各值和增益。
4. [cnmetro/shmetro-api](https://github.com/cnmetro/shmetro-api/tree/db59b89d38695c44b4938ff5fa302ac2fe1bd840) 2018 年 Postman 集合共 12 个请求，逐一按原方法比对 HTTP 与 HTTPS。service 的明文端点全部空响应，m 的明文跳转丢参数。HTTPS 均返回 200。/i/sm 有 disLine、status、lateTime 或日期范围和事件列表，getAllStations 有 key/value，slsddl 有 option，lines 有 line_no/color，exfltime、fltime 有方向首末和调整，stationInfo 有英文、缩写、经纬度、示意坐标。/i/p 返回票价，/i/c 有线路 plid、站序 psid、累计秒 pstm、首末上车 obegintime/olasttime，查询新段 1851→1844 列表为空。实测 0323→0331 为 1,186 秒，0410→0414 为 633 秒，1349→1347 为 333 秒。plantrip 返回 pathList、lastBoardingTime、time、price 等分钟值。只在构建端交叉使用，不将查询结果当逐班表。
5. [磁浮运营图](https://service.shmetro.com/skin/timetable/cf-flt.png) 人工逐项读取并与[上海机场](https://www.shairport.com/cxf/index.html)核实。龙阳路 06:45–21:40，07:00 前间隔 15 分，其后 20 分。浦东航站楼 07:02–21:42，间隔 20 分。提前 1 分关门，末班提前 5 分停检。smtdc 旧网址证书名不匹配，未绕过 TLS 校验。

### 换乘与日历

- [12 月 1 日新规](https://service.shmetro.com/yygg/5747.htm) 明列上海火车站、南京西路、长清路、虹桥 2 号航站楼、曹杨路五处，纸质二维码单程票也可联程。[30 分钟及虹桥方向](https://jtw.sh.gov.cn/zsk/20210707/e9b74f0f9aff4e70819586a5f0cefe11.html) 与[曹杨路 14 号线实测](https://sh.people.com.cn/n2/2021/1230/c176737-35075627.html)补充细节。[娄山关路](https://www.shanghai.gov.cn/nw4411/20241231/a237afc6bddc40cb88ba201a8bbb84cf.html) 2024-12-31 起走站内。[市域机场线](https://sghexport.shobserver.com/html/baijiahao/2024/12/25/1485231.html) 另计费，虹桥双向免安检，不能混同地铁虚拟联程。
- [东方体育中心](https://www.shanghai.gov.cn/nw5827/20200905/0001-5827_785606.html) 6 到 11 往嘉定、11 往迪士尼到 6 为同台，反向须过厅。区分已核验设施与建议步行秒数，实际受方向、客流、个人速度影响。
- [2026 放假通知](https://www.beijing.gov.cn/cs/gncs/zcwj/202603/t20260327_4568275.html)、[2027 放假通知](https://www.gov.cn/zhengce/content/202611/content_7085101.htm)、[国庆专项](https://www.shanghai.gov.cn/nw17239/20260929/2754211366cb4a1095a84ec35386e9b0.html)、[冬至公告](https://service.shmetro.com/yygg/5786.htm)。常规日历与临时调整分层；增能信息未量化时不添加虚拟列车。

## 签名基线 2026121501

[原始取数器](DataPipeline/sources.py) 以 HTTPS 采集，快照位于 DataPipeline/Snapshots。线上 20 张 fltime 和 20 张 exfltime 的可比行（方向、首末、日历、到达标记）差集为空。OpenMetro 可比首末无数值分歧。未包含可比键的区间末班、定点车使用官网。磁浮图 SHA-256 锁定，内容变化时需人工复读才能发布。公告清单保存文章摘要，遇新公告或内容变化阻断发布，复核后在当前城市覆写文件登记摘要与结构化影响。当前 15 篇的变更基于抓取日审阅。

- 上游 417 条 stations 只有 416 个中文名，浦东南路 2/14 已按不同 ID 区分。国家会展中心 2/17 曾被错误合并；两组[同名站](https://www.shhk.gov.cn/xwzx/002008/002008040/20240922/5bca6d54-4f4d-4a6f-b307-e93a5f31bd6f.html) 按各自位置和旧名区分，不生成站内换乘。市域线[仅中春路为费区内换乘](https://sghexport.shobserver.com/html/baijiahao/2024/12/25/1485266.html)。最终 418 个可选地点、532 个线路节点、90 个换乘地点。OSM 同名优先取上海地铁或上海市域铁路要素，按地点聚合，保留来源 ID，排除同名国铁和苏州站点并检查范围；示意图与 GPS 坐标分离。水系为示意图定位参考线，不参与距离或路径计算。
- 上游 516 条 segments 中 5 号线主干有 6 条反向重复，4 号线缺上海体育馆与上海体育场闭环。去重补边后 511 个相邻站对，增加磁浮后 512 对。共 1,024 个方向，1,010 个来自官方 i/c 的逐站累计秒差，2 号线西延伸和 18 号线二期 12 个方向取官方同交路相邻末班时差，2 个磁浮方向按约 8 分钟。区间耗时为按图运营的估值，不是抗事故或限速保证。日间按所属时段公布间隔估计候车。末班反推只读取有范围上端的区间；例如浦江、机场及 7 号线延时的“平均”留空上界。分段有不同上限时取较大值。
- 286 对基础有向换乘，另有 42 条方向特例，共 328 行。设施校准的证据还包括[呼兰路](https://jtw.sh.gov.cn/xwfb2/20251222/18dc74805200495eb362499c6c1f98d7.html)、[实走报道](https://paper.xinmin.cn/html/xmwb/2025-12-27/3/228024.html)、[宜山路](https://www.shanghai.gov.cn/nw4411/20240623/bd6f1c2aecea445db0b48d83c558a41e.html)、[虹桥火车站](https://m.thepaper.cn/newsDetail_forward_1923525)。覆写分钟是以通道类型、上游步行秒、公开实走资料和 REF 04 为依据的规划值。curated_verified 指对换乘方式的人工核验，不代表每个方向秒表实测。安检取额外两分钟，需再进站时另计目标线停检。深站预留五分钟属保守策略。合计 188 条校准、128 条上游差异值、12 条剩余统一默认。
- 130 条有向运行交路含两条 2 倍展开环线、两条清客、12 条延时、2 条区间、4 条虹桥定点、1 条早班短程与 61 条 16 号线快车。16 号线官方表头分工作日和节假日，工作日双向各有 [12:30 直达](https://www.shanghai.gov.cn/nw17239/20260922/dbe1fb96861243e4af33317c0d4b03c4.html)。10 号线新江湾城延时只从虹桥支线始发，源表中航中路方向共享主干的重复行不扩展到航中路。4 号线按首尾到达标记分别建模。首班可能中途多点始发，不能要求不同始发列车首班时间单调。
- 年历含 2026/27 放假与补班。日历预览使用契约规定的节前和调休规则；未量化增运不添加班次，实际临调以运营方最新公告为准。11 月 5 日 2 号线国家会展中心[封站预计至 13 时](https://service.shmetro.com/yygg/5721.htm)，不影响 17 号线。

原始数据与规范化快照仅供本项目个人离线使用。OpenMetro [MPL 2.0 文本](DataPipeline/Licenses/OpenMetro-MPL-2.0.txt) 随附。来源清单与转换代码同库可查。

## Phase 8 · 独立更新复核

2026-12-15 20:35–20:49（上海）以 Python 3.12.13、SQLite 3.53.4 在独立候选目录重跑 `sources.py`，未使用 `--cache`。重新访问 OpenMetro、站点位置示意、官方时刻与换乘表、间隔、磁浮、公告和区间规划。两表仍为 1,436 个可核对行，差异 0，OpenMetro 可比时刻冲突 0。区间批量查询有一次空回复，小段及相邻站补查后 1,010 个规划秒差与基线一致。

[OpenStreetMap 列出的两个 Overpass 实例](https://wiki.openstreetmap.org/wiki/Overpass_API#Public_Overpass_API_instances) 中，主站连接超时，Private.coffee 返回运行错误页面。采集器检查 HTTP、JSON、非空要素及服务端 remark。两者均不可用时仅在官方 `(line, name, stat_id)` 集合与库内快照完全一致时复用已核验坐标。本次沿用取数时间 2026-12-15T09:22:21Z 的 WGS-84 数据。站码变化会阻止复用，仍需通过地图坐标、范围、离群值和覆盖测试。不从 OpenMetro 示意图推算 GPS。

候选 2026121502 与基线 2026121501 解压后的源快照逐字段相同，SQLite 双向 EXCEPT 仅 metadata.version 不同。相同工具版本下服务内容指纹为 `e315a30f9449dc9a1aa565f338bd992454bbf864620915cd8b97ccab77fe155d`。通过 32 个新库发布前测试和 1 个签名归档安装测试。把上一次 network.json 作为比较基准再跑，返回 `changed=false`，跳过重复发布。内置库维持原已签版本。

### 对内置签名库的独立复核

以只读方式打开 `App/Resources/city_cn-shanghai.sqlite`，校验原始字节 SHA-256 与清单一致。合并有向区间和换乘边，从同一线路站点分别正向、反向遍历，两个集合均覆盖 532 个线路站点。最短乘车区间 98 秒，最短含安检的换乘 60 秒。90 个换乘地点按各自线路节点两两有向展开，与库内 286 个不同起讫对的差集为空。计入乘车方向后有 42 条同台、246 条站内、40 条出站记录。

按线路站点统计，532 个节点分别有首班和末班依据。按交路展开后，可上车记录缺少末班时刻的为 0，首班栏为空的有 110 项。保留以下来源差异，避免把空值当零点或借用另一支线首班。

- 4 号线两个宜山路清客方向合计 52 项，2 号线广兰路及 11 号线安亭区间合计 55 项。这些记录只有区间末班，可靠频率窗口从同方向更早结束的贯通交路末班算起。
- 11 号线往花桥的迪士尼、康新公路、秀沿路 3 项。官方 `times` 对应首班字段原值均为 `--`，末班为 22:00、22:04、22:07。罗山路往花桥首班为 05:25。同线往嘉定北在前三站有独立首班 05:58、06:02、06:05。没有据此杜撰前三站往花桥的首班。直达支线可以命中所列末班，缺少频率下界时不作相位承诺。
