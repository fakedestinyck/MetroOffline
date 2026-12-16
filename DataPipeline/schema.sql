PRAGMA foreign_keys=ON;
PRAGMA user_version=1;
PRAGMA application_id=1296389202;

CREATE TABLE metadata(
    city_id TEXT PRIMARY KEY, name TEXT NOT NULL, timezone TEXT NOT NULL, version INTEGER NOT NULL,
    source_date TEXT NOT NULL, attribution TEXT NOT NULL
);
CREATE TABLE lines(
    city_id TEXT NOT NULL REFERENCES metadata, id INTEGER PRIMARY KEY, code TEXT NOT NULL,
    name TEXT NOT NULL, mode TEXT NOT NULL, background TEXT NOT NULL, foreground TEXT NOT NULL,
    upstream_color TEXT NOT NULL, UNIQUE(city_id,code)
);
CREATE TABLE stations(
    city_id TEXT NOT NULL REFERENCES metadata, id INTEGER PRIMARY KEY, stable_id TEXT NOT NULL,
    name TEXT NOT NULL, english TEXT NOT NULL, pinyin TEXT NOT NULL, initials TEXT NOT NULL,
    aliases TEXT NOT NULL, latitude REAL NOT NULL, longitude REAL NOT NULL, osm_ids TEXT NOT NULL,
    x REAL NOT NULL, y REAL NOT NULL, entry_seconds INTEGER NOT NULL CHECK(entry_seconds>0),
    UNIQUE(city_id,stable_id)
);
CREATE TABLE stops(
    city_id TEXT NOT NULL REFERENCES metadata, id INTEGER PRIMARY KEY, code TEXT NOT NULL,
    station INTEGER NOT NULL REFERENCES stations, line INTEGER NOT NULL REFERENCES lines,
    gate_seconds INTEGER NOT NULL, door_seconds INTEGER NOT NULL,
    UNIQUE(city_id,code), UNIQUE(station,line)
);
CREATE TABLE segments(
    city_id TEXT NOT NULL REFERENCES metadata, origin INTEGER NOT NULL REFERENCES stops,
    destination INTEGER NOT NULL REFERENCES stops, seconds INTEGER NOT NULL CHECK(seconds>0),
    source TEXT NOT NULL, PRIMARY KEY(origin,destination)
);
CREATE TABLE directed_transfers(
    city_id TEXT NOT NULL REFERENCES metadata, id INTEGER PRIMARY KEY,
    origin INTEGER NOT NULL REFERENCES stops, destination INTEGER NOT NULL REFERENCES stops,
    walk_seconds INTEGER NOT NULL CHECK(walk_seconds>0), transfer_kind TEXT NOT NULL,
    precision_source TEXT NOT NULL, security_seconds INTEGER NOT NULL CHECK(security_seconds>=0),
    note TEXT NOT NULL, from_axis INTEGER NOT NULL, to_axis INTEGER NOT NULL,
    UNIQUE(origin,destination,from_axis,to_axis), CHECK(origin<>destination)
);
CREATE TABLE service_patterns(
    city_id TEXT NOT NULL REFERENCES metadata, id INTEGER PRIMARY KEY, line INTEGER NOT NULL REFERENCES lines,
    direction TEXT NOT NULL, axis INTEGER NOT NULL, kind TEXT NOT NULL, days INTEGER NOT NULL,
    loop_span INTEGER NOT NULL, allow_through_riding INTEGER NOT NULL
);
CREATE TABLE pattern_stops(
    city_id TEXT NOT NULL REFERENCES metadata, pattern INTEGER NOT NULL REFERENCES service_patterns,
    seq INTEGER NOT NULL, stop INTEGER NOT NULL REFERENCES stops, first_time INTEGER,
    last_time INTEGER, elapsed INTEGER NOT NULL CHECK(elapsed>=0),
    can_board INTEGER NOT NULL, PRIMARY KEY(pattern,seq)
);
CREATE TABLE frequencies(
    city_id TEXT NOT NULL REFERENCES metadata, line INTEGER NOT NULL REFERENCES lines,
    category INTEGER NOT NULL, start_time INTEGER NOT NULL, end_time INTEGER NOT NULL,
    typical INTEGER NOT NULL CHECK(typical>0), max_gap INTEGER CHECK(max_gap>0),
    PRIMARY KEY(line,category,start_time)
);
CREATE TABLE calendar_exceptions(
    city_id TEXT NOT NULL REFERENCES metadata, date TEXT PRIMARY KEY, day INTEGER NOT NULL, reason TEXT NOT NULL
);
CREATE TABLE notices(
    city_id TEXT NOT NULL REFERENCES metadata, from_date TEXT NOT NULL, to_date TEXT NOT NULL,
    line INTEGER REFERENCES lines, station INTEGER REFERENCES stations,
    start_time INTEGER NOT NULL, end_time INTEGER NOT NULL,
    action TEXT NOT NULL, summary TEXT NOT NULL, source TEXT NOT NULL,
    title TEXT NOT NULL, published TEXT NOT NULL, content_sha256 TEXT NOT NULL,
    CHECK (from_date<=to_date AND start_time<end_time),
    CHECK (action IN ('info','advisory') OR (line IS NOT NULL AND action IN ('closed','skip','early_end')))
);
CREATE TABLE waterways(
    city_id TEXT NOT NULL REFERENCES metadata, path INTEGER NOT NULL, seq INTEGER NOT NULL,
    x REAL NOT NULL, y REAL NOT NULL, width REAL NOT NULL, PRIMARY KEY(path,seq)
);
