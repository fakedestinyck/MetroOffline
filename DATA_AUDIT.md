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
