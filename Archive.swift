import Foundation
import SQLite3

struct Message: Identifiable, Codable, Equatable {
    var id = UUID()
    var time: Date
    let mine: Bool
    var original: String
    var translation = ""
}

struct Conversation: Identifiable, Hashable, Codable {
    var id = UUID()
    var date = Date()
    var ended: Date?
    static func == (lhs: Self,rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct Transcript {
    var messages: [Message] = []
    private(set) var order = [Int]()
    init(_ restored: [Message] = []) {
        messages = restored
        order = restored.indices.sorted { restored[$0].time < restored[$1].time }
    }
    private mutating func position(_ i: Int) {
        if let old = order.lastIndex(of:i) { order.remove(at:old) }
        guard !messages[i].original.isEmpty else { return }
        let previous = order.lastIndex { j in
            messages[j].time < messages[i].time || (messages[j].time == messages[i].time && j < i)
        }
        order.insert(i,at:(previous ?? -1)+1)
    }
    private var active: [Bool:[Int]] = [:]
    mutating func finish(_ mine: Bool) { active[mine] = [] }

    // Each Speech request reissues the entire hypothesis for just one channel.
    mutating func revise(_ text: String, mine: Bool, starts: [Int:Date] = [:], pauses: Set<Int> = []) -> [Int] {
        var chunks: [(String,Date?)] = []
        var part = [String]()
        var start: Date?
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            let position = token.startIndex.utf16Offset(in:text)
            if !part.isEmpty && pauses.contains(position) {
                chunks.append((part.joined(separator:" "),start))
                part.removeAll()
            }
            if part.isEmpty { start = starts[position] }
            part.append(String(token))
            if part.count >= 14 || ".!?".contains(token.last!) {
                chunks.append((part.joined(separator:" "),start))
                part.removeAll()
            }
        }
        if !part.isEmpty { chunks.append((part.joined(separator:" "),start)) }
        guard !chunks.isEmpty else { return [] }
        var indices = active[mine] ?? []
        var changed = [Int]()
        for (n,chunk) in chunks.enumerated() {
            if n == indices.count {
                indices.append(messages.count)
                messages.append(Message(time:chunk.1 ?? Date(),mine:mine,original:chunk.0))
            } else {
                let i = indices[n]
                let time = chunk.1 ?? messages[i].time
                guard messages[i].original != chunk.0 || messages[i].time != time else { continue }
                if messages[i].original != chunk.0 { messages[i].translation = "" }
                messages[i].original = chunk.0
                messages[i].time = time
            }
            changed.append(indices[n])
        }
        // Stable slots keep in-flight translation indices valid after a merge.
        for i in indices.dropFirst(chunks.count) where !messages[i].original.isEmpty {
            messages[i].original = ""
            messages[i].translation = ""
            changed.append(i)
        }
        for i in changed { position(i) }
        active[mine] = indices
        return changed
    }
}

final class Archive: @unchecked Sendable {
    private let queue = DispatchQueue(label:"br.app.floatingcaptions.sqlite",qos:.utility)
    private var db: OpaquePointer?
    struct Failure: LocalizedError {
        let detail: String
        var errorDescription: String? { detail }
    }
    private var failure: Failure { Failure(detail:String(cString:sqlite3_errmsg(db))) }

    init(path: String? = nil) throws {
        var file = path
        if file == nil {
            let dir = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
                .appendingPathComponent("Floating Captions",isDirectory:true)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            file = dir.appendingPathComponent("History.sqlite").path
        }
        guard sqlite3_open(file!,&db) == SQLITE_OK else { throw failure }
        sqlite3_busy_timeout(db,2000)
        try execute("""
        PRAGMA journal_mode=WAL;
        PRAGMA foreign_keys=ON;
        CREATE TABLE IF NOT EXISTS sessions(id TEXT PRIMARY KEY, started REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS session_ends(session TEXT PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE, ended REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS messages(session TEXT REFERENCES sessions(id) ON DELETE CASCADE,
          slot INTEGER, body BLOB NOT NULL, PRIMARY KEY(session,slot));
        """)
    }
    deinit { sqlite3_close(db) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK else { throw failure }
    }
    private func rows(_ sql: String, _ read:(OpaquePointer)throws->Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK, let stmt else { throw failure }
        defer { sqlite3_finalize(stmt) }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return
            case SQLITE_ROW: try read(stmt)
            default: throw failure
            }
        }
    }
    func sessions() throws -> [Conversation] {
        try queue.sync {
            var list = [Conversation]()
            try rows("SELECT id,started,ended FROM sessions LEFT JOIN session_ends ON session=id ORDER BY started DESC,sessions.rowid DESC") { stmt in
                guard let id = UUID(uuidString:String(cString:sqlite3_column_text(stmt,0))) else { throw failure }
                let ended = sqlite3_column_type(stmt,2) == SQLITE_NULL ? nil : Date(timeIntervalSince1970:sqlite3_column_double(stmt,2))
                list.append(Conversation(id:id,date:Date(timeIntervalSince1970:sqlite3_column_double(stmt,1)),ended:ended))
            }
            return list
        }
    }
    func load(_ session: Conversation) throws -> [Message] {
        try queue.sync {
            var list = [Message]()
            try rows("SELECT body FROM messages WHERE session='\(session.id.uuidString)' ORDER BY slot") { stmt in
                let data = Data(bytes:sqlite3_column_blob(stmt,0),count:Int(sqlite3_column_bytes(stmt,0)))
                list.append(try JSONDecoder().decode(Message.self,from:data))
            }
            return list
        }
    }
    func save(_ session: Conversation, changes: [(Int,Message)], onError: @escaping @Sendable (String)->Void) {
        queue.async { [self] in
            do {
                try execute("BEGIN IMMEDIATE")
                let id = session.id.uuidString
                try execute("INSERT OR IGNORE INTO sessions VALUES ('\(id)',\(session.date.timeIntervalSince1970))")
                if let end = session.ended {
                    try execute("INSERT OR REPLACE INTO session_ends VALUES ('\(id)',\(end.timeIntervalSince1970))")
                }
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO messages VALUES ('\(id)',?,?)",-1,&stmt,nil) == SQLITE_OK else { throw failure }
                defer { sqlite3_finalize(stmt) }
                for (slot,message) in changes {
                    if message.original.isEmpty {
                        try execute("DELETE FROM messages WHERE session='\(id)' AND slot=\(slot)")
                        continue
                    }
                    let data = try JSONEncoder().encode(message)
                    sqlite3_reset(stmt)
                    sqlite3_bind_int64(stmt,1,Int64(slot))
                    try data.withUnsafeBytes { bytes in
                        guard sqlite3_bind_blob(stmt,2,bytes.baseAddress,Int32(bytes.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self)) == SQLITE_OK,
                              sqlite3_step(stmt) == SQLITE_DONE else { throw failure }
                    }
                }
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                onError(error.localizedDescription)
            }
        }
    }
    func flush() { queue.sync {} }
    func delete(_ session: Conversation) throws {
        try queue.sync { try execute("DELETE FROM sessions WHERE id='\(session.id.uuidString)'") }
    }
}
