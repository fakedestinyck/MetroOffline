from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from candidate import prepare
from build import notice_rows, settings
from notices import SPECIAL, archive, classify
from sources import BASE, read_snapshot, write_snapshot, announcements, timetables


def article(title, body="", code="9001", published="20261216"):
    return dict(title=title, published=published, body=body, source=f"{BASE}/yygg/{code}.htm")


class AnnouncementTests(unittest.TestCase):
    stops = {1: {"上海火车站", "人民广场"}, 2: {"南京东路", "人民广场"}, 5: {"莘庄"},
             10: {"南京东路", "天潼路"}, 16: {"滴水湖"}, 41: {"汇臻路"}, 51: {"中春路"}}

    def test_precise_restrictions(self):
        for clause, expected in [
            ("12月17日 20:00起至运营结束，2号线南京东路站临时封站。",
             ("20261217", "20261217", 2, "南京东路", "20:00", "28:00", "closed")),
            ("2026年12月21日，１０号线天潼路站自18：05至22：30实施跳停措施",
             ("20261221", "20261221", 10, "天潼路", "18:05", "22:30", "skip")),
            ("1号线上海火车站将于1月1日20时30分起至运营结束提前结束运营",
             ("20270101", "20270101", 1, "上海火车站", "20:30", "28:00", "early_end")),
            ("12月31日22:30至次日01:15，16号线滴水湖站停运",
             ("20261231", "20261231", 16, "滴水湖", "22:30", "25:15", "early_end")),
            ("1月1日00:15至01:25，2号线南京东路站临时封站并跳停",
             ("20261231", "20261231", 2, "南京东路", "24:15", "25:25", "skip")),
            ("12月20日至22日每日运营开始至13时，2号线人民广场站临时封站",
             ("20261220", "20261222", 2, "人民广场", "04:00", "13:00", "closed")),
        ]:
            with self.subTest(clause):
                self.assertEqual(classify(article("运营公告", clause), self.stops), [expected])
                self.assertEqual(classify(article(clause), self.stops), [expected])

    def test_mixed_and_shared_stations(self):
        clause = "12月17日16:00至运营结束，2、10号线南京东路站封站跳停"
        rows = classify(article("临时调整", clause + "；12月18日19:00至21:30，1号线人民广场站封站。"), self.stops)
        self.assertEqual([(row[2], row[3], row[-1]) for row in rows],
                         [(2, "南京东路", "skip"), (10, "南京东路", "skip"), (1, "人民广场", "closed")])

    def test_every_station_on_its_own_line(self):
        stops = {}
        for line, name, *_ in read_snapshot()["times"]:
            stops.setdefault(line, set()).add(name)
        stops[42] = {row[0] for row in settings()["maglev"]}
        for line, names in stops.items():
            label = next((name for name, code in SPECIAL.items() if code == line), f"{line}号线")
            for name in names:
                station = name if name.endswith("站") else name + "站"
                for term, action in [("临时封站", "closed"), ("跳停", "skip"), ("提前结束运营", "early_end")]:
                    sentence = f"12月17日 20:00 起至运营结束，{label}{station}{term}。"
                    self.assertEqual(classify(article("运营公告", sentence), stops),
                                     [("20261217", "20261217", line, name, "20:00", "28:00", action)], sentence)
                    for qualifier in ["预计", "取消", "视情况", "可能"]:
                        rules = classify(article("运营公告", qualifier + sentence), stops)
                        self.assertEqual([r[-1] for r in rules], ["advisory"], qualifier + sentence)

    def test_ambiguous_never_restricts(self):
        statement = "12月18日20:00至运营结束，2号线南京东路站临时封站"
        for text in [statement.replace("20:00", "25:72"), statement.replace("12月18日", "2月30日"),
                     statement.replace("20:00至运营结束", "20:00至18:00"), statement.replace("2号", "5号"),
                     statement.replace("2号", "99号"), statement.replace("南京东路", "不存在的"),
                     statement.replace("临时", "不实施"), "取消" + statement, "预计" + statement,
                     statement + "。具体时间另行通知。", statement + "。其余区段可能停运。",
                     "12月18日，2号线部分区段临时停运，详见图片", "12月18日起2号线南京东路站封站",
                     "12月18日2号线运营调整", "10号线调整行车组织", "5号线实施专项运行图",
                     "浦江线延时运营", "12月18日16号线提前结束运营", "临时停运安排详见附件",
                     "12月18日19:00至运营结束，2号线全线停运", "12月18日2号线部分区段调整"]:
            with self.subTest(text):
                self.assertEqual({r[-1] for r in classify(article(text), self.stops)}, {"advisory"})

    def test_advisory_dates_and_lines(self):
        def windows(text):
            return [r[:3] for r in classify(article(text), self.stops)]
        self.assertEqual(windows("12月31日至次年1月2日5、16号线及浦江线限速"),
                         [("20261231", "20270102", n) for n in (5, 16, 41)])
        self.assertEqual(windows("12月18日、20日及25日市域机场线延时"),
                         [(key, key, 51) for key in ["20261218", "20261220", "20261225"]])
        self.assertEqual(windows("明日16号线限速运行"), [("20261217", "20261217", 16)])
        self.assertEqual(windows("运营调整：5号线限速运行"), [("20261216", "20261216", 5)])
        self.assertEqual(windows("全网限速"), [("20261216", "20261216", n) for n in self.stops])
        self.assertEqual(windows("未知线路停运"), [("20261216", "20261216", None)])
        self.assertEqual(windows("12月17日5号线限速。12月18日16号线延时"),
                         [("20261217", "20261217", 5), ("20261218", "20261218", 16)])

    def test_manual_rules_have_priority_and_survive_listing_rotation(self):
        rules = [["20261225", "20261225", [2, 10], "南京东路", "15:00", "28:00", "skip", "临时封站", "9001"]]
        for items in [{}, {"9001": article("运营调整", "12月24日2号线限速")}]:
            rows = list(notice_rows(items, rules, {2: 1, 10: 9}, {(2, "南京东路"): 4, (10, "南京东路"): 4}))
            self.assertEqual([r[:7] for r in rows],
                             [("20261225", "20261225", n, 4, 54000, 100800, "skip") for n in [1, 9]])

    def test_full_text_scanned_before_truncation(self):
        item = archive(article("出行攻略", "活动介绍。" * 55 + "12月20日16号线限速。"), self.stops)
        self.assertNotIn("body", item)
        self.assertLess(len(item["summary"]), 200)
        self.assertEqual(item["rules"][0][:3], ("20261220", "20261220", 16))
        self.assertEqual(item["rules"][0][-1], "advisory")

    def test_missing_timetable_fails(self):
        class EmptyExchange:
            def json(self, key, url):
                return [] if key.startswith("exchange") else [1]
        with self.assertRaisesRegex(ValueError, "missing first/last"):
            timetables(EmptyExchange())

    def test_new_and_edited_notices_publish(self):
        source = read_snapshot()
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            snapshot = folder / "source.gz"
            previous = None
            for i, (title, body, action, lines) in enumerate([
                ("乘车攻略", "2号线票务优惠", "info", [None]),
                ("临时封站", "12月17日 20:00起至运营结束，2号线南京东路站临时封站。", "closed", ["2"]),
                ("防台风", "12月17日至19日，5、16号线限速，运行调整详见附图。", "advisory", ["5", "16"]),
                ("防台风", "12月17日至19日，5、16号线限速，运营调整详见新版附图。", "advisory", ["5", "16"]),
            ]):
                code = str(9001 + min(i, 2))
                source["notices"][code] = item = article(title, body, code)
                write_snapshot(source, snapshot)
                target = folder / str(i)
                self.assertEqual(prepare(snapshot, target, previous)["changed"], "true")
                previous = target / "network.json"
                with sqlite3.connect(target / "city_cn-shanghai.sqlite") as db:
                    rows = db.execute("""SELECT n.action, l.code, n.title, n.published, n.summary
                        FROM notices n LEFT JOIN lines l ON l.id=n.line WHERE n.source=? ORDER BY n.line""",
                        (item["source"],)).fetchall()
                    self.assertEqual(rows, [(action, line, title, "20261216", body) for line in lines])
                    self.assertEqual(db.execute("PRAGMA integrity_check").fetchone(), ("ok",))

    def test_complete_title_date_plain_body_and_image_updates(self):
        class Pages:
            image = "a"
            def get(self, key, url):
                if key == "notice":
                    return ('<li><a href="/yygg/1234.htm" title="2号线运营调整">2号线…</a>'
                            '<span class="date">[2026-12-16]</span></li>').encode()
                return (f'<div id="ivs_content"><div class="con-news"><p>列车&nbsp;<b>限速</b></p>'
                        f'<img src="{self.image}"><script>ignore()</script></div><div class="share">分享</div></div>').encode()
        pages = Pages()
        first = announcements(pages)["1234"]
        self.assertEqual({k: v for k, v in first.items() if k != "sha256"}, article("2号线运营调整", "列车 限速", "1234"))
        pages.image = "b"
        self.assertNotEqual(first["sha256"], announcements(pages)["1234"]["sha256"])

    def test_listing_only_and_updates_after_excerpt(self):
        class Pages:
            content = b""
            def get(self, key, url):
                if key == "notice":
                    return ('<li><a href="9001.htm">16号线限速</a>'
                            '<span class="date">[2026-12-16]</span></li>').encode()
                return self.content
        pages = Pages()
        def read():
            return archive(announcements(pages)["9001"], self.stops)
        with redirect_stdout(StringIO()) as log:
            self.assertEqual(read()["rules"], [("20261216", "20261216", 16, None, "04:00", "28:00", "advisory")])
        self.assertIn("Announcement 9001 unavailable", log.getvalue())
        pages.content = ("<article>" + "出行指南。" * 60 + "变动一</article>").encode()
        first = read()
        pages.content = pages.content.replace("变动一".encode(), "变动二".encode())
        updated = read()
        self.assertEqual(first["summary"], updated["summary"])
        self.assertEqual(first["rules"], updated["rules"])
        self.assertNotEqual(first["sha256"], updated["sha256"])
        rows = [list(notice_rows({"9001": item}, [], {16: 15}, {})) for item in (first, updated)]
        self.assertNotEqual(*rows)
