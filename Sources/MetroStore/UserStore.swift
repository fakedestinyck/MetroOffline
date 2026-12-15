import Foundation
import GRDB
import MetroCore

public final class UserStore: Sendable {
    private let queue: DatabaseQueue

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        queue = try DatabaseQueue(path: directory.appending(path: "user_state.sqlite").path)
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE IF NOT EXISTS profiles(city_id TEXT PRIMARY KEY, state BLOB NOT NULL)")
        }
    }

    public func profile(for city: String) throws -> UserProfile {
        try queue.read { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT state FROM profiles WHERE city_id=?", arguments: [city])
            else { return UserProfile() }
            return try JSONDecoder().decode(UserProfile.self, from: data)
        }
    }

    public func save(_ profile: UserProfile, for city: String) throws {
        let data = try JSONEncoder().encode(profile)
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO profiles VALUES (?,?)
                ON CONFLICT(city_id) DO UPDATE SET state=excluded.state
                """, arguments: [city, data])
        }
    }
}
