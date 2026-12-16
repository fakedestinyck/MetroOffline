"""Extract dated Shanghai service changes. Only complete, unambiguous clauses restrict travel."""
from datetime import date, timedelta
import re
from unicodedata import normalize

SPECIAL = {"浦江线": 41, "磁浮线": 42, "市域机场线": 51, "机场联络线": 51}
NUMBERED = r"(?<!\d)(?<!\d:)\d{1,2}(?:[、,/和及]\d{1,2})*号线"
LINE = NUMBERED + "|" + "|".join(SPECIAL)
DAY = r"(?:\d{4}年)?\d{1,2}月\d{1,2}日"
RANGE = r"(?:至|到|[-—~])"
DATES = re.compile(rf"({DAY})(?:{RANGE}((?:次年|\d{{4}}年)?(?:\d{{1,2}}月)?\d{{1,2}}日))?")
RISK = re.compile(r"停运|停止运营|封站|跳停|跳站|不停站|不停靠|限速|缩线|提前(?:结束|收车)|延时|延长运营|专项(?:列车)?运行图|"
                  r"(?:运营|运行|行车|交路|线路|临时|首末班车|区段|运力|发车间隔)(?:时间|计划)?调整|调整(?:运营|行车|列车|运行图)|"
                  rf"(?:{LINE})(?:将|临时)?调整")
TIME = r"(?:[01]?\d|2[0-3])(?::[0-5]\d|时(?:[0-5]?\d分)?)"
WINDOW = re.compile(rf"(?<!\d)(?:自|从)?({TIME}|运营开始)起?{RANGE}(?:次日)?({TIME}|24:00|运营结束|末班车)(?!\d)")
TARGET = re.compile(rf"(?:上海地铁|上海轨道交通|地铁)?({LINE})([^,。;]{{1,20}}?站)"
                    r"(?:将|实施|采取|临时|实行)*(封站[并、/]?跳停|封站|跳停|停运|停止运营|提前结束运营|提前收车)(?:措施)?")
AMBIGUOUS = re.compile(r"预计|可能|视情|或将|拟|计划|若|如遇|根据现场|取消|解除|暂缓|不再|不实施|不封站|不跳停|"
                       r"暂不|恢复|另行通知|详见|以图")


def line_numbers(text):
    result = set()
    for token in re.findall(LINE, text):
        if token in SPECIAL:
            result.add(SPECIAL[token])
        else:
            result.update(map(int, re.findall(r"\d+", token)))
    return result


def parse_day(text, anchor, end=False):
    year, month, day = re.fullmatch(r"(?:(\d{4})年|次年)?(?:(\d{1,2})月)?(\d{1,2})日", text).groups()
    month = int(month) if month else anchor.month
    if year:
        year = int(year)
    elif end:
        year = anchor.year + int(text.startswith("次年") or month < anchor.month)
    else:
        # Infer the nearest New Year from the publication date, not the build clock.
        year = anchor.year + int(anchor.month-month > 6) - int(month-anchor.month > 6)
    return date(year, month, int(day))


def date_windows(text, published):
    windows = set()
    try:
        anchor = date(int(published[:4]), int(published[4:6]), int(published[6:]))
    except ValueError:
        return []
    for match in DATES.finditer(text):
        try:
            first = parse_day(match[1], anchor)
            last = parse_day(match[2], first, end=True) if match[2] else first
            if first <= last:
                windows.add((first, last))
            for day in re.match(r"(?:[、,及和]\d{1,2}日)*", text[match.end():])[0].split("日")[:-1]:
                extra = last.replace(day=int(day[1:]))
                windows.add((extra, extra))
        except ValueError:
            continue
    if not windows:
        day = anchor + timedelta(days=int("明日" in text or "明天" in text))
        windows.add((day, day))
    merged = []
    for first, last in sorted(windows):
        if merged and first <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(last, merged[-1][1]))
        else:
            merged.append((first, last))
    return [(a.strftime("%Y%m%d"), b.strftime("%Y%m%d")) for a, b in merged]


def service_time(token):
    if token == "运营开始":
        return "04:00"
    if token in ("运营结束", "末班车"):
        return "28:00"
    hour, *minutes = map(int, re.findall(r"\d+", token))
    return f"{hour + 24 if hour < 4 else hour:02}:{minutes[0] if minutes else 0:02}"


def restriction(clause, published, stops):
    day = DATES.search(clause)
    time = WINDOW.search(clause)
    if not day or not time or (day[2] and not re.search("每日|每天", clause)):
        return
    try:
        first = parse_day(day[1], date(int(published[:4]), int(published[4:6]), int(published[6:])))
        last = parse_day(day[2], first, end=True) if day[2] else first
    except ValueError:
        return
    start, end = map(service_time, time.groups())
    if "次日" in time[0] and end == "04:00":
        end = "28:00"
    if last < first or start >= end or ("次日" in time[0] and end < "24:00"):
        return
    if start >= "24:00":
        if end == "28:00" or "次日" in time[0]:
            return
        first -= timedelta(days=1)
        last -= timedelta(days=1)
    target = re.sub(r"(?:自|从|将于|于)?" + re.escape(day[0]), "", clause, count=1)
    target = target.replace(time[0], "", 1)
    target = re.sub(r"^(?:【运营公告】|因[^,]{1,32},)", "", target)
    match = TARGET.fullmatch(re.sub(r"每日|每天|,", "", target))
    if not match:
        return
    lines, location, change = match.groups()
    action = "skip" if "跳停" in change else "closed" if change == "封站" else "early_end"
    numbers = sorted(line_numbers(lines))
    station = next((name for name in (location, location[:-1])
                    if all(name in stops.get(line, ()) for line in numbers)), None)
    if not station:
        return
    return [(first.strftime("%Y%m%d"), last.strftime("%Y%m%d"), line, station, start, end, action)
            for line in numbers]


def classify(article, stops):
    title, body = (normalize("NFKC", "".join(article[key].split())) for key in ("title", "body"))
    published = article["published"]
    text = title + "。" + body
    if not RISK.search(text):
        return [(published, published, None, None, "04:00", "28:00", "info")]
    lines = line_numbers(text)
    clauses = [c for c in re.split(r"[。;!]", body or title) if RISK.search(c)]
    if not AMBIGUOUS.search(text):
        rules = [restriction(c, published, stops) for c in clauses or [title.strip("。;!")]]
        if all(rules):
            precise = sorted(set(row for group in rules for row in group))
            if lines == {row[2] for row in precise}:
                return precise
    # Preserve explicit line/date pairs instead of combining different days across sentences.
    if not clauses or any(not DATES.search(c) or not line_numbers(c) for c in clauses) or \
            line_numbers("。".join(clauses)) != lines:
        clauses = [text]
    result = set()
    for clause in clauses:
        numbers = line_numbers(clause)
        affected = sorted(numbers.intersection(stops))
        if not numbers and "全网" in clause:
            affected = sorted(stops)
        for a, b in date_windows(clause, published) or [(published, published)]:
            for line in affected or [None]:
                result.add((a, b, line, None, "04:00", "28:00", "advisory"))
    return sorted(result, key=lambda row: (row[:2], row[2] or 0))


def archive(article, stops):
    """Classify the entire text before keeping only a short excerpt in the public snapshot."""
    if "rules" in article:
        return article
    rules = classify(article, stops)
    item = article.copy()
    body = item.pop("body")
    item["summary"] = body[:180] + ("…" if len(body) > 180 else "")
    item["rules"] = rules
    return item
