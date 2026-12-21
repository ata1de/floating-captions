import Foundation

@main struct Tests {
    static func main() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { for suffix in ["","-shm","-wal"] { try? FileManager.default.removeItem(atPath:path+suffix) } }
        let call = Conversation()
        var log = Transcript()
        let t = Date(timeIntervalSince1970:1000)
        do {
            let db = try Archive(path:path)
            func revise(_ text:String,_ mine:Bool,_ starts:[Int:Date]) {
                let indices = log.revise(text,mine:mine,starts:starts)
                db.save(call,changes:indices.map { ($0,log.messages[$0]) }) { fatalError($0) }
            }
            revise("Hi. Later.",false,[0:t,4:t+4])
            revise("Hello!",true,[0:t+2])
            precondition(log.order.map { log.messages[$0].original } == ["Hi.","Hello!","Later."])
            let id = log.messages[0].id
            log.messages[0].translation = "Oi."
            revise("Hi there",false,[0:t])
            precondition(log.messages[0].id == id && log.messages[0].translation.isEmpty)
            precondition(log.order == [0,2])
            revise("Hi there. Let's go!",false,[0:t,10:t+5])
            log.messages[1].translation = "Vamos! 🇧🇷"
            db.save(call,changes:[(1,log.messages[1])]) { fatalError($0) }
            log.finish(false)
            revise("Again.",false,[0:t+9])
            revise("Again.",false,[0:t+9])
            precondition(log.order.count == 4)
            revise("Again today.",false,[0:t+9])
            db.flush()
        }
        let db = try Archive(path:path)
        let restored = try Transcript(db.load(call))
        precondition(restored.order.map { restored.messages[$0] } == log.order.map { log.messages[$0] })
        let next = Conversation()
        db.save(next,changes:[]) { fatalError($0) }
        let list = try db.sessions()
        precondition(list == [next,call])
        try db.delete(call)
        let deleted = try db.load(call)
        let remaining = try db.sessions()
        precondition(deleted.isEmpty && remaining == [next])
        var long = Transcript()
        for i in 0..<5000 {
            let mine = i%2 == 0
            long.finish(mine)
            _ = long.revise("Hello number \(i)",mine:mine)
            _ = long.revise("Hello number \(i) corrected",mine:mine)
        }
        precondition(long.order.count == 5000)
        print("OK: corrections, merging, order, UTF-8, reopening, deletion, 5000 alternating messages")
    }
}
