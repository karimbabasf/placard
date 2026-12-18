// run: tests/run.sh sessions
import Foundation

var fails = 0
func eq<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    if got != want { fails += 1 }
    print(got == want ? "ok  " : "FAIL", what, got == want ? "" : "-> \(got), want \(want)")
}
func json(_ pid: Int, _ status: String, _ name: String, kind: String = "interactive") -> Data {
    Data("{\"pid\":\(pid),\"sessionId\":\"s\(pid)\",\"cwd\":\"/Users/k/Developer/Apps/placard\",\"kind\":\"\(kind)\",\"name\":\"\(name)\",\"status\":\"\(status)\"}".utf8)
}
let busy = Session.parse(json(10, "busy", "Placard flash cost"))!
eq(busy.state, .working, "busy is working")
eq(Session.parse(json(10, "idle", "x y"))!.state, .yourTurn, "idle is your turn")
eq(Session.parse(json(10, "waiting", "x y"))!.state, .needsYou, "waiting is needs you")
eq(busy.cwd, "/Users/k/Developer/Apps/placard", "cwd read")
eq(Session.parse(json(10, "idle", "x", kind: "sdk")) == nil, true, "non-interactive sessions skipped")
eq(Session.parse(Data("not json".utf8)) == nil, true, "garbage skipped")
eq(Session.parse(json(10, "idle", "probe-7d"))!.hasRealName, false, "folder slug is a placeholder")
eq(Session.parse(json(10, "idle", "placard-3f"))!.hasRealName, false, "slug with project name is a placeholder")
eq(Session.parse(json(10, "idle", "Probe file touch"))!.hasRealName, true, "real name")
eq(Session.parse(json(10, "idle", "fix-the-bug"))!.hasRealName, true, "hyphenated words without hex tail are real")
func named(_ name: String, _ source: String) -> Session {
    Session.parse(Data("{\"pid\":10,\"sessionId\":\"s\",\"name\":\"\(name)\",\"nameSource\":\"\(source)\",\"status\":\"waiting\",\"statusUpdatedAt\":1797616119671}".utf8))!
}
eq(named("\(Session.host)-shimmering-corbato", "").hasRealName, false, "remote control name with this Mac's name is a placeholder")
eq(named("Karim's folder", "derived").hasRealName, false, "derived names are placeholders")
eq(named("\(Session.host)-menu-bug", "auto").hasRealName, true, "a name Claude chose is real")
func waiting(_ reason: String) -> WorkState {
    Session.parse(Data("{\"pid\":10,\"sessionId\":\"s\",\"name\":\"x\",\"status\":\"waiting\",\"waitingFor\":\"\(reason)\"}".utf8))!.state
}
eq(waiting("dialog open"), .yourTurn, "a menu you opened yourself is not a call")
eq(waiting("permission prompt"), .needsYou, "a permission prompt is")
eq(waiting("input needed"), .needsYou, "so is a question")
eq(Int(named("x", "auto").since.timeIntervalSince1970), 1797616119, "status time read from milliseconds")

// byTTY on a scratch folder, with this process standing in as the live session.
let dir = NSTemporaryDirectory() + "placard-sessions-\(getpid())"
try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
Sessions.dir = dir
let me = Int(getpid())
try! json(me, "waiting", "Arcium wallet status").write(to: URL(fileURLWithPath: dir + "/\(me).json"))
try! json(999_999, "busy", "Dead session").write(to: URL(fileURLWithPath: dir + "/999999.json"))
let fake = Procs(list: [Procs.P(pid: pid_t(me), ppid: 1, pgid: 0, tpgid: 0, tty: "/dev/ttys042", comm: "claude")])
var calls = 0
var map = Sessions.byTTY { calls += 1; return fake }
eq(map["/dev/ttys042"]?.name, "Arcium wallet status", "live session found by tty")
eq(map.count, 1, "dead pid dropped")
_ = Sessions.byTTY { calls += 1; return fake }
eq(calls, 1, "process table read only when a session is new")
func fresh(_ ago: Double) -> Data { Data("{\"pid\":\(me),\"sessionId\":\"s\",\"name\":\"n\",\"status\":\"waiting\",\"statusUpdatedAt\":\(Int((Date().timeIntervalSince1970 - ago) * 1000))}".utf8) }
try! fresh(0).write(to: URL(fileURLWithPath: dir + "/\(me).json"))
eq(Sessions.byTTY { fake }["/dev/ttys042"]?.state, .working, "a wait that just began may answer itself")
Thread.sleep(forTimeInterval: 1.6)
eq(Sessions.byTTY { fake }["/dev/ttys042"]?.state, .needsYou, "one that lasts needs you, with no change to the file")
try! json(me, "busy", "Arcium wallet status").write(to: URL(fileURLWithPath: dir + "/\(me).json"))
map = Sessions.byTTY { calls += 1; return fake }
eq(map["/dev/ttys042"]?.state, .working, "status change picked up")
try? FileManager.default.removeItem(atPath: dir)
eq(Sessions.byTTY { fake }.isEmpty, true, "removed files forgotten")
print(fails == 0 ? "all passed" : "\(fails) failed")
exit(fails == 0 ? 0 : 1)
