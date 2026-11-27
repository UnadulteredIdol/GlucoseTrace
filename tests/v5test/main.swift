import Foundation
import JavaScriptCore

// The watch app is ../../watch from this file (or set WATCH_DIR). Build with the bridge's
// BridgeSecurity.swift (GlucoseTrace-bridge repo), see tests/README.md.
let watchDir = ProcessInfo.processInfo.environment["WATCH_DIR"]
    ?? URL(fileURLWithPath: #filePath).absoluteURL.deletingLastPathComponent()
        .appendingPathComponent("../../watch").standardizedFileURL.path
let key = Data((0..<16).map { UInt8($0) })
func hex(_ d: [UInt8]) -> String { d.map { String(format: "%02X", $0) }.joined(separator: " ") }

// Protocol v6 messages (the same as v5's), built by the bridge's own BridgeMessage (BridgeSecurity.swift).
func live(_ g: Int, _ t: Int, mg: Bool = false, aid: Bool = false, rate: Int = 0, age: Int = 0,
          iob: Double? = nil, cob: Double? = nil, loop: Int? = nil) -> [UInt8] {
    BridgeMessage.live(glucose: g, trend: t, unitMgdl: mg, aidAlert: aid, rate: rate, age: age, iob: iob, cob: cob, loop: loop)
}
func pkt(_ m: [UInt8], _ n: UInt32) -> [UInt8] { [UInt8](PacketSealer.seal(m, nonce: n, key: key)) }
let liveNow = live(130, 4, age: 1, iob: 1.4, cob: 24, loop: 1) // 7.2 mmol/L, Flat

// --- Test vectors (Swift reference) ---
let vectors: [([UInt8], UInt32, String)] = [
    (live(130, 4, rate: -14, age: 3, iob: 1.35, cob: 24, loop: 3), 1792000000, "Live: 130 mg/dL (7.2 mmol/L), Flat, phone in mmol/L, rate -14 mg/dL, 3 min, COB 24 g, looped 3 min ago, IOB 1.35 -> 1.4 U"),
    (live(69, 6, mg: true, rate: -27, age: 12, iob: -0.42, loop: 12), 1792000001, "Live: 69 mg/dL, SingleDown, phone in mg/dL, rate -27 mg/dL, 12 min, COB unknown, 12 min, IOB -0.42 -> -0.4 U"),
    (live(0, 0, age: 255), 1792000002, "Live: no data, no AID, phone in mmol/L"),
    (BridgeMessage.history(offset: 6, readings: [150, 148, 0, 141, 139]), 1792000003, "History: 150, 148, none, 141, 139 mg/dL in blocks 6-10 before the nonce's"),
    (BridgeMessage.status(.loginFailed, source: .libreLinkUp), 1792000004, "Status: login failed, LibreLinkUp"),
]
var packets: [[UInt8]] = []
for (r, n, m) in vectors {
    let p = [UInt8](PacketSealer.seal(r, nonce: n, key: key))
    packets.append(p)
    print("VECTOR | `\(hex(r))` | \(m) | \(n) | `\(hex(p))` |")
}

// --- JS environment with watch stand-ins ---
let ctx = JSContext()!
var failures = 0
ctx.exceptionHandler = { _, e in print("JS EXCEPTION:", e!.toString()!); failures += 1 }
let readFile: @convention(block) (String) -> String = { path in
    (try? String(contentsOfFile: path, encoding: .utf8)) ?? "NOFILE"
}
ctx.setObject(readFile, forKeyedSubscript: "readFile" as NSString)
ctx.evaluateScript("""
var logs = [], indications = [], hi = [], texts = {};
function systemEvent(m) { logs.push('' + m); }
function playIndication(a, b, c) { indications.push(a); if (c == 2) hi.push(a); } // hi: high priority (every StopTimer since 17 Nov)
var evalCount = {}; function evalFile(p) { var f = p.slice(-7); evalCount[f] = (evalCount[f] || 0) + 1; return eval('(' + readFile(p) + ')'); }
var enabledZappId = 1;
var SETTINGS = { bridgeKey: '000102030405060708090A0B0C0D0E0F', low: 5.0, high: 10.0, staleMin: 6, alerts: true, record: true };
var STORE = {}, unloads = 0;
var localStorage = { getObject: function() { return SETTINGS; },
                     getItem: function(k) { return STORE[k]; }, setItem: function(k, v) { STORE[k] = '' + v; } };
function unload(v) { if (v === '_cm') unloads++; }
var subs = {}; var $ = { subscribe: function(p, fn) { subs[p.slice(p.lastIndexOf('/') + 1)] = fn; }, get: function() {}, put: function() {} };
var styles = {}; function setStyle(id, k, v) { if (k == 'visibility' && v !== 'VISIBLE' && v !== 'HIDDEN') { logs.push('NSG bad visibility ' + v); } styles[id + ' ' + k] = v; }
var connects = 0, regd = {}, failNotf = false; var appConn = { connect: function() { connects++; regd = {}; return 7; }, regUuid: function(c, id) { if (regd[id]) throw new Error('Duktape BLE API 6'); regd[id] = 1; }, enaCharNotf: function() { if (failNotf) throw new Error('Duktape BLE API 6'); }, readChar: function() {}, writeChar: function(c, id, d) { writes.push([c, id, d]); if (failWrite) throw new Error('Duktape BLE API 6'); } }; var writes = [], failWrite = false;
function setText(id, t) { texts[id] = t; }
function control() {}
function formatValue(v) { return '' + v; }
// Unpacked outputs (see main.js): glucose in display units (mmol x10 or mg/dL), age s, rate.
function G() { return Math.floor(output.glState / 512) % 1024; }
function AGE() { return output.ageRate % 16384; }
function RATE() { return Math.floor(output.ageRate / 16384) - 128; }
// What onLoad does with ext5.js, for re-reading changed SETTINGS.
function reloadSettings() { loadExt(5); var s = ext(); ext = undefined;
  LOW_THRESH = s[0]; HIGH_THRESH = s[1]; AGE_STALE_SEC = s[2]; ALERTS_ON = s[3]; RECORD_ON = s[4]; BRIDGE_KEY = s[5]; QUIET = s[6]; ALERT = s[7]; }
""")
let mainSrc = try! String(contentsOfFile: watchDir + "/main.js", encoding: .utf8)
    .replacingOccurrences(of: "{file_path}", with: watchDir)
ctx.evaluateScript(mainSrc)

func js(_ s: String) -> JSValue { ctx.evaluateScript(s)! }
func check(_ label: String, _ expr: String, _ expected: String) {
    let got = js(expr).toString()!
    if got == expected { print("ok   \(label): \(got)") } else { print("FAIL \(label): got \(got), want \(expected)"); failures += 1 }
}

// Bring the state machine up to "connected, exercise running".
js("""
var input = { now: 1792000000 }, output = {};
onLoad(input, output);
evaluate(input, output);          // state 0 -> connect
bleEventHandler(0, 100);          // CONNECTED
evaluate(input, output);          // register
bleEventHandler(0, 107);          // UUID_REGISTERED
evaluate(input, output);          // enable notifications
bleEventHandler(0, 109);          // CONFIG_DONE
evaluate(input, output);          // state 6
onExerciseStart(input, output);
evaluate(input, output);          // -> state 10
""")
check("state", "state", "10")

func feed(_ p: [UInt8], now: UInt32) {
    js("input.now = \(now); bleEventHandler(0, 106, [\(p.map(String.init).joined(separator: ","))]); evaluate(input, output);")
}

// Vector 1: phone in mmol/L
feed(packets[0], now: 1792000000)
check("v1 glucose (x10 mmol)", "G()", "72")
check("v1 rate (x10 mmol)", "RATE()", "-8")
check("v1 age 3 min + 1 tick", "AGE()", "181")
check("v1 unit bit", "Math.floor(output.glState / 256) % 2", "0")
check("v1 trend", "output.glState % 8", "4")
check("v1 colour green", "Math.floor(output.glState / 8) % 4", "1")
check("v1 logged mmol", "output.bloodGlucoseExercise", "7.2")
check("v1 logged mg/dL unset", "output.bloodGlucoseMgdl", "undefined")
check("v1 pump: IOB 1.35 -> 1.4 U, loop 3 min, COB 24 g", "output.pumpState", "\((14 + 512) * 16384 + 128 * 3 + 24)")
check("v1 pump decoded as sent (IOB 1.4 U, loop 3, COB 24)", "decode([\(packets[0].map(String.init).joined(separator: ","))], BRIDGE_KEY, 1792000000, 0)[5]", "\((14 + 512) * 16384 + 128 * 3 + 24)")
check("v2 COB unknown", "decode([\(packets[1].map(String.init).joined(separator: ","))], BRIDGE_KEY, 1792000001, 0)[5] % 128", "127")
check("key words from ext5.js = bridge keyWords", "BRIDGE_KEY.join()", PacketSealer.keyWords(key).map(String.init).joined(separator: ","))

// Vector 2: phone in mg/dL, low
feed(packets[1], now: 1792000001)
check("v2 glucose (mg/dL)", "G()", "69")
check("v2 COB unknown", "output.pumpState % 128", "127")
check("v2 rate (mg/dL)", "RATE()", "-27")
check("v2 unit bit", "Math.floor(output.glState / 256) % 2", "1")
check("v2 trend", "output.glState % 8", "6")
check("v2 stale -> gray", "Math.floor(output.glState / 8) % 4", "0")
check("v2 stale -> status 1", "Math.floor(output.glState / 32) % 8", "1")
check("v2 stale -> not logged", "String(output.bloodGlucoseMgdl) + String(output.bloodGlucoseExercise)", "undefinedundefined")
check("v2 signal-lost buzz", "indications.join()", "StopTimer")

// Vector 3: no data -- unit stays mmol/L, status no data
feed(packets[2], now: 1792000002)
check("v3 glucose blank", "G() + ' ' + AGE() + ' ' + RATE()", "0 9999 0")
check("v3 status no data", "Math.floor(output.glState / 32) % 8", "2")
check("v3 no AID: IOB, loop, COB unknown", "Math.floor(output.pumpState / 16384) + ' ' + Math.floor(output.pumpState / 128) % 128 + ' ' + output.pumpState % 128", "1023 127 127")

// Fresh low reading, phone in mg/dL (not a published vector)
js("indications = [];")
feed(pkt(live(69, 6, mg: true, rate: -27, age: 1, iob: -0.42, loop: 1), 1792000003), now: 1792000004)
check("low colour red", "Math.floor(output.glState / 8) % 4", "3")
check("low logged mg/dL", "output.bloodGlucoseMgdl", "69")
check("low logged mmol unset", "output.bloodGlucoseExercise", "undefined")
check("signal back + low alert", "indications.join()", "Confirm,StopTimer")

// Tampered packet rejected
var bad = packets[0]; bad[5] ^= 1
feed(bad, now: 1792000010)
check("tampered -> wrong key", "packetError", "4")

// History packets: five blocks each, built from a queue the way the bridge
// does it. Blocks 6, 7, 9, 10 and 11 back hold readings (8 is a gap): the
// first packet carries 6-10, the second 11.
let top = Int(1792000020 / 300) - 6
var queue: [(sgv: Int, block: Int)] = [(150, top), (148, top - 1), (141, top - 3), (139, top - 4), (137, top - 5)]
let h1 = BridgeMessage.history(from: &queue, nonce: 1792000020)!
check("history queue: one packet takes five blocks", "'\(queue.count) \(queue.first!.block == top - 5)'", "1 true")
js("var liveBefore = [rawGlucose, trend, localAgeSeconds, rateRaw, pump, loopOffset].join();")
feed(pkt(h1, 1792000020), now: 1792000021)
check("history: live reading, trend and pump untouched", "[rawGlucose, trend, localAgeSeconds - 1, rateRaw, pump, loopOffset].join() == liveBefore", "true")
js("function GBLK(k) { var b = Math.floor(1792000020 / 300) - k; return GB[b % 36] == b ? GH[b % 36] : 0; }")
check("history: blocks 6-10 back filled, the gap left empty", "[GBLK(6), GBLK(7), GBLK(8), GBLK(9), GBLK(10)].join()", "150,148,0,141,139")
check("history: counts for replay protection", "lastNonce", "1792000020")
feed(pkt(BridgeMessage.history(from: &queue, nonce: 1792000022)!, 1792000022), now: 1792000023)
check("history: second packet, block 11", "GBLK(11) + ' ' + \(queue.count)", "137 0")
feed(pkt(BridgeMessage.history(offset: 6, readings: [99, 0, 0, 0, 0]), 1792000024), now: 1792000025)
check("history: never overwrites a filled block", "GBLK(6)", "150")
check("history: next read 2 s later (watch-paced backfill)", "readTick >= 88 && readTick < 90", "true")
check("decoder loaded once for all packets", "evalCount['ext4.js']", "1")

// AID alert (bit 15): flag in ageRate, one urgent buzz, cleared with the bit; also without glucose
js("indications = []; logs = []; hi = [];")
feed(pkt(live(130, 4, aid: true), 1792000030), now: 1792000031)
check("AID alert: decoded, flagged in ageRate, glucose and unit untouched", "[trend & 32, Math.floor(output.ageRate / 4194304), G(), Math.floor(output.glState / 256) % 2].join()", "32,1,72,0")
js("function urgent() { return hi.length; }")
check("AID alert: one urgent buzz, logged", "urgent() + ' ' + logs.filter(function(l) { return l == 'NSG aid'; }).length", "1 1")
feed(pkt(live(130, 4, aid: true), 1792000032), now: 1792000033)
check("AID alert: no second buzz while it stays", "urgent()", "1")
feed(pkt(live(130, 4), 1792000034), now: 1792000035)
check("AID alert cleared: flag off", "Math.floor(output.ageRate / 4194304) + ' ' + (alertKind & 16)", "0 0")
feed(pkt(live(0, 0, aid: true, age: 255), 1792000036), now: 1792000037)
check("AID alert without glucose (sensor failure): still flagged, buzzes again (3 = 2 AID + signal lost, all high priority)", "Math.floor(output.ageRate / 4194304) + ' ' + G() + ' ' + urgent() + ' ' + logs.filter(function(l) { return l == 'NSG aid'; }).length", "1 0 3 2")
feed(pkt(live(130, 4), 1792000038), now: 1792000039)

// Status (type 2): kept until the next status, shown via glState; the live
// reading leaves it alone; 'Login failed' buzzes once; unknown codes and
// types are ignored.
js("indications = [];")
feed(pkt(BridgeMessage.status(.noInternet, source: .nightscout), 1792000040), now: 1792000041)
check("status: no internet in glState, glucose kept", "Math.floor(output.glState / 524288) + ' ' + G()", "1 72")
feed(pkt(live(131, 4), 1792000042), now: 1792000043)
check("status: survives a live reading", "Math.floor(output.glState / 524288) + ' ' + G() + ' ' + (trend & 63)", "1 73 4")
feed(pkt(BridgeMessage.status(.loginFailed, source: .libreLinkUp), 1792000044), now: 1792000045)
feed(pkt(BridgeMessage.status(.loginFailed, source: .libreLinkUp), 1792000046), now: 1792000047)
check("status: login failed buzzes once, as a data problem (not the low-alert pattern)", "Math.floor(output.glState / 524288) + ' ' + indications.join()", "3 StopTimer")
js("SETTINGS.alerts = false; reloadSettings(); indications = [];")
feed(pkt(BridgeMessage.status(.ok, source: .libreLinkUp), 1792000048), now: 1792000049)
feed(pkt(BridgeMessage.status(.loginFailed, source: .libreLinkUp), 1792000050), now: 1792000051)
check("status: no buzz with alerts off", "indications.length", "0")
js("SETTINGS.alerts = true; reloadSettings();")
var st = BridgeMessage.status(.ok, source: .nightscout); st[0] |= 9 << 3 // code 9: not defined yet
feed(pkt(st, 1792000052), now: 1792000053)
check("status: unknown code shows nothing", "Math.floor(output.glState / 524288)", "0")
var t5 = live(200, 2); t5[0] = (t5[0] & ~7) | 5 // a type this watch doesn't know
feed(pkt(t5, 1792000054), now: 1792000055)
check("unknown type: ignored, but counts for replay protection", "G() + ' ' + packetError + ' ' + lastNonce", "73 0 1792000054")
feed(pkt(BridgeMessage.status(.noSensor, source: .dexcomShare), 1792000056), now: 1792000057)
feed(pkt(live(0, 0, age: 255), 1792000057), now: 1792000057)
check("status: also shown with no reading", "Math.floor(output.glState / 524288) + ' ' + Math.floor(output.glState / 32) % 8 + ' ' + G()", "5 2 0")
feed(pkt(BridgeMessage.status(.ok, source: .dexcomShare), 1792000058), now: 1792000059)
check("status: ok clears it", "Math.floor(output.glState / 524288)", "0")
feed(pkt(live(130, 4), 1792000060), now: 1792000061)

// Review fixes (2026-11-04). The graph only takes blocks inside its 36, and a
// 'no reading' packet (age 255) leaves it alone: both used to take the slot of
// a newer block.
js("var gbBefore = GB.join() + '|' + GH.join();")
feed(pkt(BridgeMessage.history(offset: 36, readings: [111, 0, 0, 0, 0]), 1792000064), now: 1792000064)
check("history: a block 36 back (outside the graph) is ignored", "GB.join() + '|' + GH.join() == gbBefore", "true")
feed(pkt(live(0, 0, age: 255), 1792000065), now: 1792000065)
check("no-reading packet leaves the graph alone", "GB.join() + '|' + GH.join() == gbBefore", "true")
// Workout start with no reading resets the age; the loop age (and with it IOB) stays right.
feed(pkt(live(0, 0, age: 255, iob: 1.4, cob: 24, loop: 10), 1792000067), now: 1792000067)
js("onExerciseStart(input, output); evaluate(input, output);")
check("workout start without a reading: IOB, loop age and COB unchanged", "(Math.floor(output.pumpState / 16384) - 512) + ' ' + Math.floor(output.pumpState / 128) % 128 + ' ' + output.pumpState % 128", "14 10 24")
feed(pkt(live(130, 4), 1792000068), now: 1792000068)
// A packet that arrives late (relayed) shows its delay in the age.
js("input.now = 1792000369; evaluate(input, output);") // the watch clock moves on (each second on the watch)
feed(pkt(live(130, 4), 1792000069), now: 1792000369)
check("delayed packet: age includes the 300 s delay", "AGE() >= 300 && AGE() <= 302", "true")

// Review fixes (2026-11-10). Alerts sound for readings under 10 min old,
// whatever 'Stale (grey) after' is: grey at 3 min with a cloud source's lag
// used to mute them. Grey readings stay out of the log and the summary.
js("SETTINGS.staleMin = 3; reloadSettings(); indications = []; alertKind = 0; lowFor = 0; var s0 = stats[0];")
feed(pkt(live(69, 4, mg: true, age: 4), 1792000400), now: 1792000400)
check("grey at 3 min, reading 4 min old: grey, not logged, low alert sounds, not in the summary", "Math.floor(output.glState / 8) % 4 + ' ' + output.bloodGlucoseMgdl + ' ' + indications.join() + ' ' + (stats[0] - s0)", "0 undefined StopTimer 0")
js("indications = []; alertKind = 0;")
feed(pkt(live(69, 4, mg: true, age: 10), 1792000401), now: 1792000401)
check("reading 10 min old: no glucose alert (signal lost instead)", "indications.join()", "StopTimer")
js("SETTINGS.staleMin = 6; reloadSettings();")
feed(pkt(live(130, 4), 1792000402), now: 1792000402)
// Replays and packets outside the 10-min clock window are rejected (status 5); the reading stays.
feed(pkt(live(150, 4), 1792000300), now: 1792000403)
check("replayed (older nonce): rejected, reading kept", "packetError + ' ' + G() + ' ' + lastNonce", "5 72 1792000402")
feed(pkt(live(150, 4), 1792001100), now: 1792000404)
check("nonce 11 min ahead of the watch clock: rejected", "packetError + ' ' + G() + ' ' + lastNonce", "5 72 1792000402")
feed(pkt(live(130, 4), 1792000405), now: 1792000405)
check("next good packet clears the status", "packetError", "0")

// Alerts: once per crossing, back-in-range once clearly inside (default 5.0 / 10.0 mmol/L)
js("""
indications = []; alertKind = 0; trend = 4; rateRaw = 0;
function at(mg) { rawGlucose = mg; onFreshReading(true); }
at(170); at(180); at(181); at(182); at(183); at(182); at(181); at(178); at(182); at(170); at(170);
""")
check("high once, hover silent, back once", "indications.join()", "StopTimer,Confirm")
js("indications = []; alertKind = 0; at(95); at(89); at(88); at(90); at(91); at(95); at(96);")
check("low once (89), held at 90-91, back once at 95 (90 = 5.0 clears)", "indications.join()", "StopTimer,Confirm")
js("indications = []; alertKind = 0; trend = 6; at(120); at(118); at(115); trend = 4; at(115); trend = 6; at(112);")
check("falling fast once per episode", "indications.join()", "StopTimer,StopTimer")
js("indications = []; alertKind = 0; trend = 6; at(85);")
check("falling fast while low: only the low alert", "indications.join()", "StopTimer")
js("indications = []; alertKind = 0; trend = 2; at(120); at(125); at(130); trend = 4; at(132); trend = 1; at(140);")
check("rising fast once per episode (SingleUp, DoubleUp)", "indications.join()", "StopTimer,StopTimer")
js("indications = []; alertKind = 0; trend = 0; rateRaw = 12; at(120); at(124); rateRaw = 10; at(126); rateRaw = 0;")
check("rising fast from the rate when the arrow is unknown (+12)", "indications.join()", "StopTimer")
js("indications = []; alertKind = 0; trend = 2; at(190);")
check("rising fast while high: only the high alert", "indications.join()", "StopTimer")

// Quiet sports (yoga 103): only below 3.9, above 13.9, and falling fast below 6.5 sound
js("logs = []; input.sport = 103; evaluate(input, output);")
check("yoga switches to quiet alerts", "QUIET.slice(0, 4).join() + ' ' + logs.join('|')", "3.9,13.9,6.5,1 NSG quiet")
js("indications = []; alertKind = 0; trend = 4; at(170); at(185); at(251); at(252); at(240); at(200);")
check("quiet: 10.3 silent, 14.0 (252) high once, back silent", "indications.join()", "StopTimer")
js("indications = []; alertKind = 0; at(100); at(72); at(70); at(69); at(80); at(100);")
check("quiet: 4.0/3.9 silent, 3.8 (69) low once, back silent", "indications.join()", "StopTimer")
js("indications = []; alertKind = 0; trend = 6; at(130); at(117); at(116); at(110);")
check("quiet: falling fast only below 6.5 (116 = 6.4), once", "indications.join()", "StopTimer")
js("indications = []; alertKind = 0; trend = 2; at(110); at(115); trend = 4;")
check("quiet: rising fast sounds", "indications.join()", "StopTimer")
js("indications = []; lossAlerted = 0; localAgeSeconds = 699; evaluate(input, output);")
check("quiet: signal lost buzzes (17 Nov)", "indications.join() + ' ' + lossAlerted", "StopTimer 1")
js("function tq(n) { for (var i = 0; i < n; i++) { quietSec = 0; evaluate(input, output); } return indications.join(); } indications = []; var q1 = tq(599), q2 = tq(1); tq(599);")
check("quiet: signal lost again 10 min after the first buzz, nothing between (ticks 599 / 600 / 1199)", "q1 + '|' + q2 + '|' + indications.join()", "|StopTimer|StopTimer")
js("indications = []; quietSec = 0; localAgeSeconds = 10; evaluate(input, output);")
check("quiet: readings back: no 'back' sound", "indications.join() + ' ' + lossAlerted", " 0")
js("lossAlerted = 0; logs = []; input.sport = 3; evaluate(input, output);")
check("running: normal alerts again", "QUIET[3] + ' ' + logs.join('|')", "0 NSG normal")
// Alert low / high apart from Low / High: Low 3.9 for the colours, alert at 5.0
js("SETTINGS.low = 3.9; SETTINGS.alertLow = 5.0; reloadSettings(); indications = []; alertKind = 0; trend = 4; at(100); at(85); at(80); at(100);")
check("Alert low 5.0 with Low 3.9: alerts at 4.7, screen stays green", "indications.join() + ' ' + colorIndex(85, 0) + ' ' + ALERT.slice(0, 3).join('/')", "StopTimer,Confirm 1 5/10/900")
js("delete SETTINGS.alertLow; reloadSettings();")
check("Alert low defaults to 5.0, Alert high to High", "ALERT.slice(0, 3).join('/')", "5/10/900")
check("graph part 18 precomputed: Low 3.9 (70) / High 10 (180) mg/dL", "ALERT[3]", "\(32 * 70 + 16384 * 180)")
js("SETTINGS.alertLow = 5.0; SETTINGS.repeatLow = 1; reloadSettings(); indications = []; alertKind = 0; lowFor = 0; trend = 4; at(100); for (var i = 0; i < 60; i++) at(85); var r1 = indications.join(); at(85); at(100);")
check("repeat low alert (1 min): once at the crossing, again after 60 s still low, then back in range", "r1 + ' | ' + indications.join()", "StopTimer | StopTimer,StopTimer,Confirm")
js("SETTINGS.repeatLow = 0; reloadSettings(); indications = []; alertKind = 0; at(100); for (var i = 0; i < 200; i++) at(85);")
check("repeat low alert 0 = off", "indications.join() + ' ' + ALERT[2]", "StopTimer 0")
js("delete SETTINGS.repeatLow; delete SETTINGS.alertLow; reloadSettings();")
// 17 Nov: one sound for every problem, Confirm for all-clear; a low cuts in (priority 2), a high does not
js("hi = []; indications = []; alertKind = 0; lowFor = 0; trend = 4; at(100); at(85); at(100); at(190); at(100);")
check("sounds: low and high both StopTimer at high priority, back Confirm at normal", "indications.join() + ' | ' + hi.join()", "StopTimer,Confirm,StopTimer,Confirm | StopTimer,StopTimer")
// A 'no reading' packet (sensor gap) during a low: the low sounds again when readings return
js("var keep2 = [state, exerciseStarted]; indications = []; alertKind = 0; lowFor = 0; at(100); at(85); state = 10; exerciseStarted = 1; localAgeSeconds = 0; quietSec = 0; rawGlucose = 0; evaluate(input, output); state = keep2[0]; exerciseStarted = keep2[1]; at(85);")
check("sensor gap during a low: the low sounds again after it", "indications.join()", "StopTimer,StopTimer")
check("repeat low alert default 15 min", "ALERT[2]", "900")
js("SETTINGS.low = 5.0; reloadSettings();")
js("trend = 14;") // back to the last packet (mg/dL flag) for the summary checks

// Threshold edges, via colorIndex directly (age 0 = fresh)
check("mmol low 5.0: 90 mg/dL (5.0) not low", "colorIndex(90, 0)", "1")
check("mmol low 5.0: 89 mg/dL (4.9) low", "colorIndex(89, 0)", "3")
check("mmol high 10.0: 181 mg/dL (10.0) not high", "colorIndex(181, 0)", "1")
check("mmol high 10.0: 182 mg/dL (10.1) high", "colorIndex(182, 0)", "2")
js("SETTINGS.low = 80; SETTINGS.high = 160; reloadSettings();")
check("mg/dL low 80: 80 not low", "colorIndex(80, 0)", "1")
check("mg/dL low 80: 79 low", "colorIndex(79, 0)", "3")
check("mg/dL high 160: 161 high", "colorIndex(161, 0)", "2")
check("stale overrides", "colorIndex(120, 9999)", "0")
js("SETTINGS = { bridgeKey: SETTINGS.bridgeKey, lowMmol: 4.5, highMmol: 9 }; reloadSettings();")
check("old setting names still read", "LOW_THRESH + '/' + HIGH_THRESH", "4.5/9")
js("SETTINGS = { bridgeKey: SETTINGS.bridgeKey, low: 10, high: 4, quietLow: 13.9, quietHigh: 3.9, alerts: '' }; reloadSettings();")
check("Low above High swapped (normal and quiet)", "[LOW_THRESH, HIGH_THRESH, QUIET[0], QUIET[1]].join('/')", "4/10/3.9/13.9")
check("empty alerts setting -> default on", "ALERTS_ON", "true")
js("SETTINGS.low = 200; SETTINGS.high = 9; reloadSettings();") // 200 mg/dL above 9 mmol/L (162)
check("Low above High in mixed units swapped", "LOW_THRESH + '/' + HIGH_THRESH", "9/200")
js("SETTINGS.low = 5; SETTINGS.high = 180; reloadSettings();") // 5 mmol/L (90) below 180 mg/dL
check("mixed units in order kept", "LOW_THRESH + '/' + HIGH_THRESH", "5/180")
js("SETTINGS = { bridgeKey: SETTINGS.bridgeKey, lowMmol: 4.5, highMmol: 9 }; reloadSettings();")
check("no record setting -> not saved to the workout", "RECORD_ON", "false")
js("SETTINGS.record = true; reloadSettings();")
js("var keyWas = BRIDGE_KEY.join(); SETTINGS.bridgeKey = '00010203 04050607 08090a0b 0c0d0e0f'; reloadSettings();")
check("key with spaces and lower case", "BRIDGE_KEY.join() == keyWas", "true")
js("SETTINGS.bridgeKey = '000102030405060708090A0B0C0D0E'; reloadSettings();")
check("31 hex digits -> no key", "BRIDGE_KEY", "0")
js("SETTINGS.bridgeKey = '000102030405060708090A0B0C0D0E0F'; reloadSettings();")

// Summary in the last unit seen (the low reading = mg/dL)
check("summary unit", "getSummaryOutputs(input, output)[0].postfix", "mg/dL")
js("trend = 8;")
check("summary mg/dL format", "getSummaryOutputs(input, output)[1].format + ' ' + getSummaryOutputs(input, output)[1].value", "Count_Threedigits 69")

// --- Layout switching (hold up -> event 1) ---
check("layout default sport", "getUserInterface(input, output).template", "q")
// The Editor's simulator (1.45) calls getUserInterface() without arguments
check("no arguments (simulator): sport, no exception", "getUserInterface().template", "q")
js("onEvent(input, output, 1);")
check("hold up -> daily", "getUserInterface(input, output).template + ' ' + STORE.layout + ' ' + unloads", "daily 1 1")
js("onEvent(input, output, 7);")
check("other events ignored", "getUserInterface(input, output).template + ' ' + unloads", "daily 1")
js("onEvent(input, output, 1);")
check("hold up again -> sport", "getUserInterface(input, output).template + ' ' + STORE.layout + ' ' + unloads", "q 0 2")
js("var ls = localStorage; localStorage = undefined; onEvent(input, output, 1);")
check("no storage: stays on sport", "getUserInterface(input, output).template + ' ' + logs[logs.length - 2]", "q NSG lay!")
js("localStorage = ls; STORE = {};")
// Start layout by sport: quiet sports open on Daily, a hold lasts one workout
js("var sports = [12, 98, 10, 79, 102, 103, 112, 3, 4, 11, 104].map(function(id) { input.sport = id; return id + getUserInterface(input, output).template[0]; }).join(' ');")
check("walking, hunting, yoga, pilates, stretching, meditation start on Daily", "sports", "12d 98d 10d 79d 102d 103d 112d 3q 4q 11q 104q")
js("input.sport = 12; evaluate(input, output); onEvent(input, output, 1);")
check("walking + hold up -> sport", "getUserInterface(input, output).template + ' ' + STORE.layout", "q 0")
js("var keep = [state, registered, exerciseStarted, packetError, output.con]; onLoad(input, output);")
check("next workout starts by sport again", "getUserInterface(input, output).template + ' ' + STORE.layout", "daily ")
js("state = keep[0]; registered = keep[1]; exerciseStarted = keep[2]; packetError = keep[3]; output.con = keep[4]; input.sport = 3; evaluate(input, output); STORE = {};")

// --- Template scripts ---
// A double quote inside an attribute script ends the attribute on the watch,
// so each script must run up to the quote that starts the next attribute.
func script(_ t: String, _ name: String, _ attr: String, _ next: String) -> String {
    let a = t.range(of: attr + "=\"")!.upperBound
    let b = t.range(of: "\"\n  " + next + "=")!.lowerBound
    if t[a...].firstIndex(of: "\"")! != b { print("FAIL \(name): double quote inside the \(attr) script"); failures += 1 }
    else { print("ok   \(name) \(attr) has no stray double quote") }
    return String(t[a..<b])
}

// --- Graph stream from main.js (output.graph, see main.js) ---
js("""
var GRAPH = [];
for (var t = 0; t < 19; t++) { input.now = 1792003000; evaluate(input, output); GRAPH.push(output.graph); } // the watch's now can stand still
input.now = 1792000010;
""")
check("graph: 19 parts in 19 s, each below 2^24", "GRAPH.map(function(v) { return v % 32; }).sort(function(a, b) { return a - b; }).join() + ' ' + GRAPH.every(function(v) { return v < 16777216; })", "0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18 true")
check("graph: limits part = Low / High in mg/dL", "GRAPH.filter(function(v) { return v % 32 == 18; }).map(function(v) { return Math.floor(v / 32) % 512 + '/' + Math.floor(v / 16384) % 512; })[0]", "81/162") // the earlier test left Low/High at 4.5 / 9 mmol/L
js("""
GH = new Float32Array(36); GB = new Float32Array(36);
var blk = Math.floor(1792003000 / 300);
[[0, 120], [1, 130], [5, 300], [35, 60]].forEach(function(e) { GH[(blk - e[0]) % 36] = e[1]; GB[(blk - e[0]) % 36] = blk - e[0]; });
GH[(blk - 2) % 36] = 99; GB[(blk - 2) % 36] = blk - 2 - 36; // a reading from 3 hours earlier in that slot
var GOT = [];
for (var t = 0; t < 19; t++) { input.now = blk * 300 + t * 1; evaluate(input, output); var v = output.graph, p = v % 32;
  if (p < 18) { GOT[2 * p] = Math.floor(v / 32) % 512; GOT[2 * p + 1] = Math.floor(v / 16384) % 512; } }
input.now = 1792000010;
""")
check("graph: blocks by age, 3-hour-old slot dropped", "[GOT[0], GOT[1], GOT[2], GOT[5], GOT[35]].join()", "120,130,0,300,60")
js("var bits = []; [0, 299, 300, 600].forEach(function(t) { input.now = blk * 300 + t; evaluate(input, output); bits.push(output.graph >= 8388608 ? 1 : 0); }); input.now = 1792000010;")
check("graph: block bit flips each new 5-min block", "bits[0] == bits[1] && bits[1] != bits[2] && bits[2] != bits[3]", "true")

// A canvas stand-in that checks the Race S limits: points (moveTo + lineTo)
// per stroke or fill <= 24, and 2 * (strokes + fills) + lineTo <= 200 per frame.
js("""
function canvasCheck(w, h) {
  var c = { width: w, height: h, pts: 0, maxPts: 0, ops: 0, lines: 0, strokes: [], cur: [] };
  c.beginPath = function() { c.pts = 0; c.cur = []; };
  c.moveTo = function(x, y) { c.pts++; c.cur.push([x, y]); };
  c.lineTo = function(x, y) { c.pts++; c.lines++; c.cur.push([x, y]); };
  c.closePath = function() {};
  c.stroke = c.fill = function() { c.maxPts = Math.max(c.maxPts, c.pts); c.ops++; c.strokes.push({ style: c.strokeStyle, n: c.pts, pts: c.cur.slice() }); };
  c.budget = function() { return 2 * c.ops + c.lines; };
  return c;
}
""")

// Phone lost: 'No phone' at once on DISCONNECTED; one buzz once nothing has
// come from the bridge for 2 min, one when a packet is back.
js("var c0 = connects; indications = []; logs = []; quietSec = 0; lossAlerted = 0; localAgeSeconds = 60; bleEventHandler(0, 101); evaluate(input, output);")
check("disconnect: status no phone, no buzz yet", "Math.floor(output.glState / 32) % 8 + ' ' + indications.length", "6 0")
js("for (var i = 0; i < 118; i++) evaluate(input, output);")
check("disconnect: still quiet at 119 s", "indications.length", "0")
js("evaluate(input, output);")
check("disconnect: one buzz at 2 min, logged, waits for the system to reconnect", "indications.join() + ' ' + logs.join() + ' ' + state", "StopTimer NSG phone- 97")
js("for (var i = 0; i < 30; i++) evaluate(input, output);")
check("disconnect: no repeat", "indications.join()", "StopTimer")
js("bleEventHandler(0, 100); evaluate(input, output); bleEventHandler(0, 109); evaluate(input, output); evaluate(input, output);")
check("reconnected, no packet yet: still no phone, no buzz", "indications.join() + ' ' + Math.floor(output.glState / 32) % 8 + ' ' + state", "StopTimer 6 10")
var n = UInt32(js("lastNonce").toInt32()) + 1
feed(pkt(liveNow, n), now: n)
js("evaluate(input, output);")
check("packet back: buzz, reading and status back", "indications.join() + ' ' + G() + ' ' + Math.floor(output.glState / 32) % 8", "StopTimer,Confirm 72 0")

// The case seen on 2026-10-30: the bridge stops answering but the Bluetooth
// link stays up (no DISCONNECTED). The 90 s read gets no packet.
js("indications = []; logs = []; quietSec = 0; for (var i = 0; i < 119; i++) evaluate(input, output);")
check("silent bridge: quiet for 119 s", "indications.length + ' ' + Math.floor(output.glState / 32) % 8", "0 0")
js("alertKind = 2; lowFor = 5; rawGlucose = 0;") // a high had sounded (no reading on screen, so nothing else resets it)
js("evaluate(input, output); evaluate(input, output);")
check("silent bridge: no phone, reading blanked, one buzz", "Math.floor(output.glState / 32) % 8 + ' ' + G() + ' ' + indications.join()", "6 0 StopTimer")
check("silent bridge: glucose alerts re-armed (a high that still applies sounds again)", "alertKind + ' ' + lowFor", "0 0")
check("silent bridge: notifications enabled again on the same connection after 2 min", "state + ' ' + logs.join() + ' ' + connection", "98 NSG phone-,NSG rr 7")
// Step 4 waits 30 s for its event (state 98 counts it down). The step itself ran in the 'rr'
// tick, the second evaluate above was tick 1 of the wait, so 28 more ticks
// are tick 29. localAgeSeconds is set low so the 90 s read interval applies
// (reads every 20 s start at 4.5 min of age), and readTick to 60 to show the
// read timer stands still in 98 and carries on in 10: the read then comes
// 30 ticks after resuming.
js("var reads = 0; appConn.readChar = function() { reads++; }; localAgeSeconds = 0; readTick = 60; for (var i = 0; i < 28; i++) evaluate(input, output);")
check("silent bridge: 29 s without an answer: still waiting (98), nothing new logged, no read", "state + ' ' + logs.join() + ' ' + reads + ' ' + readTick", "98 NSG phone-,NSG rr 0 60")
js("evaluate(input, output);")
check("silent bridge: 30 s without an answer: running again (10), nothing logged", "state + ' ' + logs.join()", "10 NSG phone-,NSG rr")
js("for (var i = 0; i < 29; i++) evaluate(input, output);")
check("silent bridge: no read yet 29 ticks after resuming", "reads", "0")
js("evaluate(input, output);")
check("silent bridge: the read comes on schedule, 30 ticks after resuming (readTick was 60)", "reads + ' ' + readTick", "1 0")
js("for (var i = 0; i < 59; i++) evaluate(input, output);")
check("silent bridge: nothing more until 4 min of silence (quietSec 239)", "quietSec + ' ' + state + ' ' + reads + ' ' + logs.join()", "239 10 1 NSG phone-,NSG rr")
js("evaluate(input, output);")
check("silent bridge: at the next multiple of 120 s one more 'rr', waiting again", "quietSec + ' ' + state + ' ' + logs.join()", "240 98 NSG phone-,NSG rr,NSG rr")
js("bleEventHandler(0, 109); evaluate(input, output);")
check("silent bridge: connected again, still waiting for a packet", "state + ' ' + Math.floor(output.glState / 32) % 8", "10 6")
n += 600
// Two packets before the next tick (live reading, then backfill): the
// 'back' buzz must survive the second.
js("bleEventHandler(0, 106, [\(pkt(liveNow, n - 1).map(String.init).joined(separator: ","))]);")
feed(pkt(liveNow, n), now: n)
js("evaluate(input, output);")
check("silent bridge back: buzz and reading", "indications.join() + ' ' + G() + ' ' + logs.join()", "StopTimer,Confirm 72 NSG phone-,NSG rr,NSG rr,NSG phone+")
js("indications = []; for (var i = 0; i < 60; i++) evaluate(input, output);")
n += 61
feed(pkt(liveNow, n), now: n)
check("a 60 s gap stays quiet", "indications.length", "0")
js("logs = []; indications = []; quietSec = 0; for (var i = 0; i < 120; i++) evaluate(input, output); bleEventHandler(0, 109); evaluate(input, output); for (var i = 0; i < 120; i++) evaluate(input, output);")
check("still silent after enabling: again 2 min later, one buzz, never connect or register", "logs.join() + ' ' + indications.join() + ' ' + connection + ' ' + (connects - c0)", "NSG phone-,NSG rr,NSG rr StopTimer 7 0")
check("no second regUuid (it throws on the watch)", "logs.filter(function(l) { return l.indexOf('!') > 0; }).join()", "")
// A failing step leaves a retry pending; data from the bridge ends it.
js("bleEventHandler(0, 109); evaluate(input, output); failNotf = true; logs = []; quietSec = 0; for (var i = 0; i < 121; i++) evaluate(input, output); failNotf = false;")
check("enable fails: logged, retry pending", "logs.join() + ' ' + state", "NSG phone-,NSG rr,NSG c4! 98")
n += 400
feed(pkt(liveNow, n), now: n)
check("data back during a retry: running again, reading shown", "state + ' ' + G()", "10 72")

// Lost while low or falling fast (owner, 26 Nov 2026): 'No phone' repeats every
// 2 min until the bridge is back, as the watch can't see a low develop meanwhile.
// In range it stays one buzz. Quiet sports buzz 'No phone' too.
n += 61
feed(pkt(live(60, 4), n), now: n) // 3.3 mmol/L, below every alert low
js("indications = []; logs = []; quietSec = 0; for (var i = 0; i < 360; i++) evaluate(input, output);")
check("silent bridge while low: 'No phone' at 2, 4 and 6 min, logged once", "indications.join() + ' ' + logs.filter(function(l) { return l == 'NSG phone-'; }).length + ' ' + (alertKind & 32)", "StopTimer,StopTimer,StopTimer 1 32")
n += 361
js("indications = [];")
feed(pkt(liveNow, n), now: n)
check("bridge back: repeat cleared, 'back' sounds", "(alertKind & 32) + ' ' + indications.join()", "0 Confirm")
js("indications = []; for (var i = 0; i < 240; i++) evaluate(input, output);")
check("lost again while in range: one buzz at 2 min, none at 4", "indications.join()", "StopTimer")
n += 241
feed(pkt(live(130, 6), n), now: n) // 7.2 falling fast
js("indications = []; quietSec = 0; bleEventHandler(0, 101); for (var i = 0; i < 240; i++) evaluate(input, output);")
check("disconnect while falling fast: remembered over the reset, 'No phone' at 2 and 4 min", "indications.join() + ' ' + (alertKind & 32) + ' ' + state", "StopTimer,StopTimer 32 97")
js("bleEventHandler(0, 100); evaluate(input, output); bleEventHandler(0, 109); evaluate(input, output); evaluate(input, output);")
check("reconnected, no packet yet: still remembered", "alertKind & 32", "32")
n += 243
feed(pkt(liveNow, n), now: n)
js("indications = []; for (var i = 0; i < 100; i++) evaluate(input, output);")
check("packet back after the disconnect: repeat cleared, quiet", "(alertKind & 32) + ' ' + indications.length", "0 0")
js("input.sport = 103; evaluate(input, output);")
n += 101
feed(pkt(liveNow, n), now: n)
js("indications = []; quietSec = 0; for (var i = 0; i < 240; i++) evaluate(input, output);")
check("quiet sport: 'No phone' buzzes (26 Nov), once while in range", "indications.join()", "StopTimer")
n += 241
feed(pkt(live(130, 6), n), now: n) // falling fast, but above Quiet falling-fast 6.5
js("indications = []; quietSec = 0; for (var i = 0; i < 240; i++) evaluate(input, output);")
check("quiet sport: lost while falling above 6.5: no repeat (that fall doesn't alert there either)", "indications.join()", "StopTimer")
n += 241
feed(pkt(live(110, 6), n), now: n) // 6.1 falling fast, below 6.5
js("indications = []; quietSec = 0; for (var i = 0; i < 240; i++) evaluate(input, output);")
check("quiet sport: lost while falling below 6.5: repeats", "indications.join()", "StopTimer,StopTimer")
n += 241
js("indications = [];")
feed(pkt(liveNow, n), now: n)
check("quiet sport: back: no 'back' sound", "indications.join()", "")
js("input.sport = 3; evaluate(input, output);")
js("logs = []; bleEventHandler(0, 104);")
check("BLE events without a handler are logged (104 write done)", "logs.join()", "NSG e104")
js("logs = []; var sv0 = [state, registered, connection]; bleEventHandler(0, 105);")
check("105 write failed (bridge without Write): logged, no state change", "logs.join() + ' ' + (state == sv0[0] && registered == sv0[1] && connection === sv0[2])", "NSG e105 true")

// Pause: one byte 01 to characteristic 0 on the current connection (hint to the bridge).
js("var svp = [connection, state, exerciseStarted]; writes = []; failWrite = false; connection = 7; state = 10; exerciseStarted = 1; logs = []; onExercisePause(input, output);")
check("pause while connected: one write of [1] to id 0 on the connection", "JSON.stringify(writes) + ' ' + logs.length", "[[7,0,[1]]] 0")
js("writes = []; connection = undefined; var thrown = ''; try { onExercisePause(input, output); } catch (e) { thrown = 'threw'; }")
check("pause before any connection: no throw, no write attempted", "thrown + writes.length", "0")
js("connection = 7; failWrite = true; writes = []; thrown = ''; try { onExercisePause(input, output); } catch (e) { thrown = 'threw'; } failWrite = false; logs = []; localAgeSeconds = 5; evaluate(input, output);")
check("writeChar throws: swallowed, attempted once, evaluate runs on", "thrown + writes.length + ' ' + localAgeSeconds", "1 6")
js("connection = svp[0]; state = svp[1]; exerciseStarted = svp[2]; writes = []; logs = [];")

// Waiting for 'notifications enabled' (step 4) is limited to 30 s (state 98 counts
// it down, see case 4 in main.js). Saved and restored around these checks.
js("var sv = [retryDelay, retryWait, retryState, readTick, quietSec, state, exerciseStarted]; logs = [];")
// Before the workout starts no reads are needed: try step 4 again, with the usual back-off.
js("exerciseStarted = 0; state = 4; evaluate(input, output); for (var i = 0; i < 29; i++) evaluate(input, output);") // the step, then 29 ticks
check("step 4 unanswered for 29 s, workout not started: still waiting (98), nothing logged", "state + ' ' + logs.join()", "98 ")
js("var rd0 = retryDelay; evaluate(input, output);")
check("step 4 unanswered for 30 s, workout not started: back to step 4, nothing logged, back-off untouched", "state + ' ' + logs.join() + ' ' + (retryDelay == rd0)", "4  true")
js("evaluate(input, output);")
check("step 4 tried again: waiting for its event again (98, 30 s)", "state + ' ' + retryWait + ' ' + retryState", "98 30 4")
// Steps 0 and 1 have no limit.
js("logs = []; regd = {}; state = 1; evaluate(input, output); for (var i = 0; i < 300; i++) evaluate(input, output);")
check("step 1 (register) unanswered for 300 s: still waiting, nothing logged", "state + ' ' + logs.join()", "99 ")
// The event arriving in time works as before.
js("exerciseStarted = 1; quietSec = 0; logs = []; state = 4; evaluate(input, output); for (var i = 0; i < 9; i++) evaluate(input, output); bleEventHandler(0, 109);")
check("event 109 after 10 s: notifications on (state 6)", "state", "6")
js("evaluate(input, output);")
check("event 109 after 10 s: then running (state 10)", "state", "10")
js("for (var i = 0; i < 60; i++) evaluate(input, output);")
check("event 109 after 10 s: nothing logged later", "state + ' ' + logs.join()", "10 ")
js("retryDelay = sv[0]; retryWait = sv[1]; retryState = sv[2]; readTick = sv[3]; quietSec = sv[4]; state = sv[5]; exerciseStarted = sv[6]; logs = [];")

// --- q.html (Sport): runs its own scripts and gets the outputs via $.subscribe ---
let q = try! String(contentsOfFile: watchDir + "/q.html", encoding: .utf8)
ctx.evaluateScript(script(q, "q.html", "onLoad", "onActivate"))
js("subs = {}; var GETS = {}; $.get = function(p, fn) { GETS[p] = fn; };")
ctx.evaluateScript(script(q, "q.html", "onActivate", "onDeactivate"))
check("q subscribes to three outputs", "Object.keys(subs).sort().join()", "ageRate,glState,pumpState")
js("subs.glState(4 + 8 * 1 + 512 * 72); subs.ageRate(130 + 16384 * (128 - 8));")
check("q mmol glucose, rate, age", "[texts['#glucose-val'], texts['#rate-val'], texts['#age-val']].join('|')", "7.2|-0.8|2 min")
check("q fresh age line in light grey", "styles['#age-val color']", "#cccccc")
js("subs.glState(4 + 8 + 512 * 100); subs.ageRate(131 + 16384 * 128);")
check("q mmol 10.0, zero rate", "texts['#glucose-val'] + ' ' + texts['#rate-val']", "10.0 +0.0")
js("subs.glState(256 + 6 + 8 * 3 + 512 * 69); subs.ageRate(132 + 16384 * (128 - 27));")
check("q mg/dL low", "[texts['#glucose-val'], texts['#rate-val'], styles['#glucose-val color']].join('|')", "69|-27|#ff0000")
js("subs.glState(256 + 32 * 2); subs.ageRate(9999 + 16384 * 128);")
check("q mg/dL no data", "texts['#glucose-val'] + ' ' + texts['#age-val']", "--- --")
js("subs.glState(32 * 2);")
check("q mmol no data", "texts['#glucose-val']", "--.-")
js("subs.glState(32 * 1 + 8 * 0 + 512 * 72); subs.ageRate(400 + 16384 * 128);")
check("q stale: age stays grey", "texts['#age-val'] + ' ' + styles['#age-val color']", "6 min #cccccc")
js("subs.ageRate(600 + 16384 * 128);")
check("q 10 min old: age red (the signal-lost buzz)", "texts['#age-val'] + ' ' + styles['#age-val color']", "10 min #ff0000")
js("subs.glState(32 * 6); subs.ageRate(9999 + 16384 * 128);")
check("q phone disconnected", "texts['#glucose-val'] + ' ' + texts['#age-val'] + ' ' + styles['#age-val color']", "--.- No phone #ffa500")
js("subs.glState(32 * 4 + 512 * 72);")
check("q wrong key", "texts['#age-val']", "Key/phone?")
js("function P(iob10, loop, cob) { return (iob10 + 512) * 16384 + 128 * loop + cob; } subs.pumpState(P(14, 3, 127));")
check("q pump line, COB unknown shown as --", "texts['#pump-val'] + '|' + styles['#pump-val color'] + '|' + styles['#pump-val * visibility']", "IOB 1.4 U  COB --  Loop 3 m|#bbbbbb|VISIBLE")
js("subs.pumpState(P(14, 3, 24));")
check("q pump line with COB", "texts['#pump-val']", "IOB 1.4 U  COB 24 g  Loop 3 m")
js("subs.pumpState(P(14, 126, 127));")
check("q loop at the cap: 2h+, red", "texts['#pump-val'] + '|' + styles['#pump-val color']", "IOB 1.4 U  COB --  Loop 2 h+|#ff0000")
js("subs.pumpState(P(14, 125, 127));")
check("q loop just below the cap shown as is", "texts['#pump-val']", "IOB 1.4 U  COB --  Loop 125 m")
js("subs.pumpState(P(-4, 127, 127));")
check("q pump negative IOB, no loop", "texts['#pump-val']", "IOB -0.4 U  COB --")
js("subs.pumpState(P(0, 127, 30));")
check("q MDI with COB from Nightscout", "texts['#pump-val']", "IOB 0.0 U  COB 30 g")
js("subs.pumpState(P(99, 127, 0));")
check("q COB 0 g shown", "texts['#pump-val']", "IOB 9.9 U  COB 0 g")
js("subs.pumpState(P(510, 127, 126));")
check("q capped IOB and COB shown with +", "texts['#pump-val']", "IOB 51+ U  COB 126+ g")
js("subs.pumpState(P(509, 127, 125));")
check("q just below the caps shown as is", "texts['#pump-val']", "IOB 50.9 U  COB 125 g")
js("subs.pumpState(P(511, 127, 30));")
check("q IOB unknown but COB known: line shown", "texts['#pump-val'] + '|' + styles['#pump-val visibility']", "IOB --  COB 30 g|VISIBLE")
js("subs.pumpState(P(511, 127, 127));")
check("q CGM only (all unknown): pump line hidden", "styles['#pump-val visibility'] + '|' + styles['#pump-val * visibility']", "HIDDEN|HIDDEN")
js("subs.ageRate(120 + 16384 * 128 + 4194304);")
check("q AID alert replaces the pump line, red, even on MDI", "texts['#pump-val'] + '|' + styles['#pump-val color'] + '|' + styles['#pump-val * visibility']", "AID alert|#ff0000|VISIBLE")
js("subs.ageRate(120 + 16384 * 128);")
check("q AID alert cleared: CGM-only line hidden again", "styles['#pump-val visibility']", "HIDDEN")
js("subs.glState(512 * 72 + 8 + 524288 * 5);")
check("q bridge status replaces the pump line, orange, also when CGM only", "texts['#pump-val'] + '|' + styles['#pump-val color'] + '|' + styles['#pump-val * visibility'] + '|' + texts['#glucose-val']", "No sensor|#ffa500|VISIBLE|7.2")
js("subs.ageRate(120 + 16384 * 128 + 4194304);")
check("q AID alert beats the bridge status", "texts['#pump-val'] + '|' + styles['#pump-val color']", "AID alert|#ff0000")
js("subs.ageRate(120 + 16384 * 128); subs.pumpState(P(14, 3, 24));")
check("q bridge status also replaces a known pump line", "texts['#pump-val']", "No sensor")
js("var all = []; for (var c = 1; c <= 6; c++) { subs.glState(512 * 72 + 8 + 524288 * c); all.push(texts['#pump-val']); } subs.glState(512 * 72 + 8);")
check("q all bridge status texts; ok brings the pump line back", "all.join('/') + '|' + texts['#pump-val']", "No internet/Source down/Login failed/No new data/No sensor/Bridge off|IOB 1.4 U  COB 24 g  Loop 3 m")
js("subs.pumpState(P(511, 127, 127));")

// Arrow: direction, double arrows, colour, stroke limits
func arrowCheck(_ tr: Int, _ label: String, _ want: String) {
    js("trend = \(tr); colour = 1; var AC = canvasCheck(64, 64); drawArrow(AC);")
    // tip direction from the first shaft: [dx, dy] rounded; number of arrows; max points per stroke
    let got = js("""
      AC.strokes.length == 0 ? 'none' : (function() { var p = AC.strokes[0].pts; var d = [Math.round(p[1][0] - p[0][0]), Math.round(p[1][1] - p[0][1])];
        return (d[0] > 0 ? 'r' : d[0] < 0 ? 'l' : '') + (d[1] < 0 ? 'u' : d[1] > 0 ? 'd' : '') + ' x' + (AC.strokes[0].n / 5) + ' ' + AC.strokes[0].style + ' max' + AC.maxPts; })()
      """).toString()!
    if got == want { print("ok   arrow \(label): \(got)") } else { print("FAIL arrow \(label): got \(got), want \(want)"); failures += 1 }
}
arrowCheck(0, "unknown", "none")
arrowCheck(1, "DoubleUp", "u x2 #26f45e max10")
arrowCheck(2, "SingleUp", "u x1 #26f45e max5")
arrowCheck(3, "FortyFiveUp", "ru x1 #26f45e max5")
arrowCheck(4, "Flat", "r x1 #26f45e max5")
arrowCheck(5, "FortyFiveDown", "rd x1 #26f45e max5")
arrowCheck(6, "SingleDown", "d x1 #26f45e max5")
arrowCheck(7, "DoubleDown", "d x2 #26f45e max10")
js("var refreshed = []; control = function(id) { refreshed.push(id); }; arrowKey = null; subs.glState(6 + 8 * 3 + 512 * 40); subs.glState(6 + 8 * 3 + 512 * 39); subs.glState(7 + 8 * 3 + 512 * 35);")
check("arrow redrawn only when trend or colour changes", "refreshed.join()", "#arrow,#arrow")

// Pace / speed per sport: setSport shows one of four native fields
func shown() -> String { js("[0, 1, 2, 3].filter(function(i) { return styles['#spd' + i + ' visibility'] == 'VISIBLE' && styles['#spd' + i + ' * visibility'] == 'VISIBLE'; }).join()").toString()! }
for (id, want, label) in [(3, "0", "running: pace"), (82, "0", "trail: pace"), (4, "1", "cycling: speed"), (6, "2", "pool swim: swim pace"), (71, "3", "indoor rowing: rowing pace")] {
    js("setSport(\(id));")
    let got = shown()
    if got == want { print("ok   \(label): field \(got)") } else { print("FAIL \(label): got \(got), want \(want)"); failures += 1 }
}
js("logs = []; setSport(NaN);")
check("unknown sport: speed, sport logged", "styles['#spd1 visibility'] + ' ' + logs.join('|')", "VISIBLE NSG sp NaN")
check("q reads the sport as a number from a hidden eval", "\(q.contains("<eval hidden input=\"/Settings/Activity/Current/ActivityID\" onValueChanged=\"setSport(+targetData)\" />") && !q.contains("$.get('/Activity/SportMode"))", "true")
check("q: glucose row below (70.8 %), arrow above the rate", "\(q.contains("style=\"top:calc(70.8% - 50%e); left:calc(61.4% - 100%e); text-align:right;\"") && q.contains("top:calc(64.7% - 50%e); left:calc(73% - 50%e); width:14%") && q.contains("top:calc(75.5% - 50%e); left:calc(73% - 50%e)"))", "true")
// 15 Nov 2026: the 13 Nov metric-based alignment and the 22 px graph labels looked wrong on the watch; reverted.
check("q: no inline font sizes (the watch ignores them: graph labels came out larger and clipped)", "\(q.contains("font-size"))", "false")
for f in ["Pace_Fivedigits", "Speed_Fivedigits", "SwimPace_Fivedigits", "RowingPace_Fivedigits"] {
    // The unit right after its value, as in Suunto's examples (a <br/> between them lost it on the watch)
    let ok = q.contains("outputFormat=\"\(f)\" default=\"--\" /></span><span optional class=\"postfix-m sp-t-s cm-mid\"><postfix /></span>")
    if ok { print("ok   q.html \(f) with its unit") } else { print("FAIL q.html: no \(f) field with postfix"); failures += 1 }
}

// Heart-rate zone arc: Suunto's gauge (SUUNTO_GAUGE in make.py), or our own
// canvas arc from the watch's CurrentZone (zone + fraction)
if !q.contains("zone-g") && !q.contains("drawZones") {
    check("q: no zone arc (ARC = None in make.py)", "\(!q.contains("z-ind") && !q.contains("CurrentZone"))", "true")
    check("q: pace left, heart rate right (grey heart above), in the middle row", "\(q.contains("id=\"spd0\" class=\"p-hc\" style=\"top:calc(39.9% - 50%e); left:calc(32.2% - 50%e)") && q.contains("<div class=\"f-ico p-hc cm-mid\" style=\"top:calc(28.5% - 50%e); left:calc(73.5% - 50%e);\">&#xF101;</div>"))", "true")
} else if q.contains("<import src=\"#zone-g\" />") {
    check("q uses Suunto's zone gauge, no arc or pointer code", "\(!q.contains("drawZones") && !q.contains("turnPointer") && !q.contains("CurrentZone"))", "true")
    check("q hides the gauge's pointer (upper case)", "styles['#z-ind visibility'] + ' ' + styles['#z-ind * visibility']", "HIDDEN HIDDEN")
    check("q: pace left, heart rate right with the heart icon above", "\(q.contains("id=\"spd0\" class=\"p-hc\" style=\"top:calc(39.9% - 50%e); left:calc(32.2% - 50%e)") && q.contains("<div class=\"f-ico p-hc cm-mid\" style=\"top:calc(28.5% - 50%e); left:calc(73.5% - 50%e);\">&#xF101;</div>"))", "true")
} else {
    check("q reads the current zone from a hidden eval", "\(q.contains("<eval hidden input=\"/Activity/Zones/HeartRate/CurrentZone\" onValueChanged=\"onZone(targetData)\" />"))", "true")
    js("refreshed = []; logs = []; onZone(3.4); onZone(3.41); onZone(3.6); onZone(4.1); onZone(0);")
    check("arc redrawn when zone / tick moves, not per value", "refreshed.join() + ' ' + logs.join('|')", "#zones,#zones,#zones,#zones NSG z 3.4|NSG z 3.6|NSG z 4.1|NSG z 0") // each change logged
    js("onZone(3.4); var ZC = canvasCheck(466, 107); drawZones(ZC);")
    check("arc: zone 3 lit, others dim, a tick", "ZC.strokes.map(function(s) { return s.style; }).join()", "#303A44,#10294A,#34C759,#4D350A,#4D1210,#FFFFFF")
    check("arc: within the Race S limits", "ZC.maxPts + ' ' + ZC.budget()", "5 33") // 6 strokes, 21 lineTo
    js("var lowest = 0; ZC.strokes.forEach(function(s) { s.pts.forEach(function(p) { lowest = Math.max(lowest, p[1]); }); });")
    check("arc fits the canvas (23% of the screen)", "lowest < 107", "true")
    js("onZone(0.5); ZC = canvasCheck(466, 107); drawZones(ZC);")
    check("below zone 1: all dim, no tick", "ZC.strokes.map(function(s) { return s.style; }).join()", "#303A44,#10294A,#11401C,#4D350A,#4D1210")
    js("onZone(5); ZC = canvasCheck(466, 107); drawZones(ZC);")
    check("zone 5: lit, tick at its start", "ZC.strokes[4].style + ' ' + ZC.strokes.length", "#FF3B30 6")
}

// --- daily.html: runs its own scripts and gets the outputs via $.subscribe ---
let d = try! String(contentsOfFile: watchDir + "/daily.html", encoding: .utf8)
check("daily: no inline font sizes (graph labels at the built-in small size, 15 Nov 2026)", "\(d.contains("font-size"))", "false")
ctx.evaluateScript(script(d, "daily.html", "onLoad", "onActivate"))
js("subs = {};")
ctx.evaluateScript(script(d, "daily.html", "onActivate", "onDeactivate"))
check("daily keeps glucose on top (39.9 %)", "\(d.contains("style=\"top:calc(39.9% - 50%e); left:calc(61.4% - 100%e); text-align:right;\""))", "true")
check("daily subscribes to four outputs", "Object.keys(subs).sort().join()", "ageRate,glState,graph,pumpState")
js("subs.glState(4 + 8 * 1 + 512 * 72); subs.ageRate(130 + 16384 * (128 - 8));")
check("daily mmol glucose, rate, age, axis", "[texts['#glucose-val'], texts['#rate-val'], texts['#age-val'], texts['#y0'] || '13.9'].join('|')", "7.2|-0.8|2 min|13.9")
js("subs.pumpState(P(14, 12, 24));")
check("daily pump line", "texts['#pump-val'] + '|' + styles['#pump-val color']", "IOB 1.4 U  COB 24 g  Loop 12 m|#ffa500")
js("subs.pumpState(P(511, 127, 127));")
check("daily CGM only (all unknown): pump line hidden", "styles['#pump-val visibility']", "HIDDEN")
js("subs.glState(256 + 6 + 8 * 3 + 512 * 69); subs.ageRate(140 + 16384 * (128 - 27));")
check("daily mg/dL: rate and axis ticks follow the unit", "[texts['#glucose-val'], texts['#rate-val'], texts['#y0'], texts['#y1'], texts['#y2']].join('|')", "69|-27|250|180|70")
js("subs.glState(32 * 4 + 512 * 72);")
check("daily wrong key", "texts['#age-val']", "Key/phone?")

// Graph: draws as parts arrive in the first cycle after opening, then one
// redraw per changed cycle; colours, triangles, limits
js("""
refreshed = [];
function feedGraph(vals, lo, hi) { for (var p = 0; p < 18; p++) subs.graph(p + 32 * (vals[2 * p] || 0) + 16384 * (vals[2 * p + 1] || 0)); subs.graph(18 + 32 * lo + 16384 * hi); }
var MEAL = [];
for (var k = 0; k < 36; k++) MEAL[k] = [130, 128, 126, 120, 110, 100, 90, 80, 70, 64, 63, 66, 75, 90, 110, 140, 170, 200, 230, 260, 275, 270, 255, 240, 0, 0, 200, 170, 150, 130, 120, 115, 112, 110, 110, 108][k];
feedGraph(MEAL, 90, 180);
""")
check("graph: first cycle after opening redraws as parts arrive", "refreshed.length", "19") // every part changes something (Low 90, not the default 70)
js("refreshed = []; feedGraph(MEAL, 90, 180);")
check("graph: unchanged cycle, no redraw", "refreshed.length", "0")
js("refreshed = []; MEAL[3] = 125; feedGraph(MEAL, 90, 180); MEAL[3] = 120;")
check("graph: changed cycle, one redraw", "refreshed.join()", "#graph")
js("refreshed = []; subs.graph(8388608 + 5 + 32 * 100 + 16384 * 101);")
check("graph: new 5-min block shifts every dot at once", "GV[0] + ',' + GV[1] + ',' + GV[10] + ' ' + refreshed.length + ' ' + GV.length", "0,130,100 1 36")
js("refreshed = []; subs.glState(4 + 8 * 1 + 512 * 81); var g0 = refreshed.filter(function(r) { return r == '#graph'; }).length; subs.graph(8388608 + 7 + 32 * MEAL[14] + 16384 * MEAL[15]);")
check("graph: newest dot follows the shown reading, drawn on the next graph tick", "GV[0] + ' ' + g0 + ' ' + refreshed.filter(function(r) { return r == '#graph'; }).length", "146 0 1")
js("subs.graph(8388608 + 0 + 32 * 145 + 16384 * 130); refreshed = []; subs.graph(8388608 + 0 + 32 * 145 + 16384 * 130);")
check("graph: part 0 rounding vs shown reading, no redraw", "GV[0] + ' ' + refreshed.length", "146 0")
js("subs.glState(4 + 8 * 0 + 512 * 81); refreshed = []; GV[0] = 0; subs.glState(5 + 8 * 0 + 512 * 81);")
check("graph: a gray (stale) reading is not plotted", "GV[0] + ' ' + refreshed.filter(function(r) { return r == '#graph'; }).length", "0 0")
js("refreshed = []; subs.glState(4 + 8 * 1 + 512 * 84); subs.graph(18 + 32 * 72 + 16384 * 180);") // new reading, block shift and Low change together
check("graph: at most one redraw per second", "refreshed.filter(function(r) { return r == '#graph'; }).length", "1")
js("refreshed = []; feedGraph(MEAL, 90, 180);")
js("var GC = canvasCheck(308, 110); drawGraph(GC); var byStyle = {}; GC.strokes.forEach(function(s) { byStyle[s.style] = (byStyle[s.style] || 0) + s.n; });")
check("graph: band, frame, dots by colour (points)", "[byStyle['#1E5A30'], byStyle['#555555'], byStyle['#FFFFFF'], byStyle['#FFA500'], byStyle['#FF0000']].join()", "2,12,40,20,12") // 20 white dots; 4 orange dots + 4 triangles; 6 red dots
check("graph: within the Race S limits", "GC.maxPts <= 24 && GC.budget() <= 200", "true")
js("var ALLHIGH = []; for (var k = 0; k < 36; k++) ALLHIGH[k] = 300; feedGraph(ALLHIGH, 90, 180); GC = canvasCheck(308, 110); drawGraph(GC);")
check("graph worst case (36 triangles): within the limits", "GC.maxPts + ' ' + GC.budget()", "15 99") // batches of 5 triangles: 15 points, 20 with closePath
js("var ALLIN = []; for (var k = 0; k < 36; k++) ALLIN[k] = 120; feedGraph(ALLIN, 90, 180); GC = canvasCheck(308, 110); drawGraph(GC);")
check("graph 36 dots: strokes of 10", "GC.maxPts + ' ' + GC.budget()", "20 55") // 6 strokes, 1 + 6 + 36 lineTo
js("var ONE = [50]; feedGraph(ONE, 70, 180); GC = canvasCheck(308, 110); drawGraph(GC); var red = 0; GC.strokes.forEach(function(s) { if (s.style == '#FF0000') red += s.n; });")
check("graph floor 3.0: 50 mg/dL (2.8) is a triangle, not a dot", "red", "3")
for (name, t) in [("q.html", q), ("daily.html", d)] {
    let ok = t.contains("<pushButton name=\"up\" longPressDuration=\"1\" onLongPressFull=\"$.put('/Zapp/{zapp_index}/Event', 1, null, 'int32');\" />")
    if ok { print("ok   \(name) holds up 1 s -> event 1") } else { print("FAIL \(name): no up long-press"); failures += 1 }
}

// --- Converging reads: every 20 s from 4.5 min after a reading until the next, 90 s otherwise ---
js("function runTicks(n) { for (var i = 0; i < n; i++) { quietSec = 0; evaluate(input, output); } } var reads = 0; appConn.readChar = function() { reads++; }; exerciseStarted = 1; state = 10; rawGlucose = 130; reads = 0; readTick = 0; localAgeSeconds = 0; runTicks(240);")
check("fresh reading: reads every 90 s", "reads", "2")
js("reads = 0; readTick = 0; localAgeSeconds = 270; runTicks(60);")
check("from 4.5 min: reads every 20 s", "reads", "3")
js("reads = 0; readTick = 0; localAgeSeconds = 600; runTicks(90);")
check("from 10 min (outage): back to 90 s", "reads", "1")
js("reads = 0; readTick = 0; localAgeSeconds = 280; runTicks(15); localAgeSeconds = 0; readTick = 0; runTicks(85);") // a new reading, as openPacket sets it
check("new reading ends the fast reads", "reads", "0")

// --- Test mode runs through both units without errors ---
let ctx2Src = mainSrc.replacingOccurrences(of: "var TEST_MODE = 0;", with: "var TEST_MODE = 1;")
js("logs = [];")
ctx.evaluateScript(ctx2Src)
js("decode = undefined;") // a fresh load on the watch; re-running main.js here keeps the old var
js("var o2 = {}, i2 = {}; onLoad(i2, o2); var units = {}, codes = {}; for (var t = 0; t < 11 * 11 * 2 + 5; t++) { evaluate(i2, o2); var g = Math.floor(o2.glState / 512); if (g > 0) units[Math.floor(o2.glState / 256) % 2] = g; codes[Math.floor(o2.glState / 32) % 8] = 1; }")
check("test mode both units seen", "(units[0] > 0) + ' ' + (units[1] > 0)", "true true")
check("test mode shows every status", "Object.keys(codes).sort().join()", "0,1,2,3,4,5")
check("test mode no errors logged (settings line at load; its AID alert row aside)", "logs.filter(function(l) { return l != 'NSG aid'; }).join('|')", "NSG load|NSG lim 4.5 9 5 9 r15")

js("var off = []; loadExt(3); var f3 = ext(); ext = undefined; for (var n = 0; n < 14; n++) { var r = f3(); if (typeof r !== 'number' && (r[0] > 250 || (r[0] > 0 && r[0] < 40))) off.push(r[0]); }")
check("test mode has readings off the graph (triangles)", "off.join()", "280,36")
js("var reads = 0; appConn.readChar = function() { reads++; }; exerciseStarted = 0; state = 6; readTick = 88; evaluate(input, output); evaluate(input, output); var r1 = reads; for (var i = 0; i < 95; i++) evaluate(input, output);")
check("before the start: backfill reads go on, no 90 s reads", "r1 + ' ' + reads", "1 1")
js("state = 10; exerciseStarted = 1; readTick = 89; var rk = readTick; openPacket(); var kept = readTick; readTick = 5; openPacket();")
check("a live packet keeps a running backfill going, else resets", "kept + ' ' + readTick", "89 0")
js("graphTick = 3; getUserInterface(input, output);")
check("a new template gets Low / High first", "graphTick % 19", "18")
js("var sv = [state, retryDelay, connection]; logs = []; bleEventHandler(0, 108); var f1 = [logs[0], state, retryState].join(); bleEventHandler(0, 112); var f2 = [logs[1], retryState, connection].join(); state = sv[0]; retryDelay = sv[1]; connection = sv[2];")
check("failed steps logged and retried: register c1-, connect c0- (new connection)", "f1 + ' ' + f2", "NSG c1-,98,1 NSG c0-,0,")

// --- Tampering and extreme values, on a fresh normal-mode watch --------------
// The checks above end in test mode, so load main.js again (TEST_MODE 0) and
// bring the state machine up as at the top.
ctx.evaluateScript(mainSrc)
js("""
decode = undefined; logs = []; indications = [];
var input = { now: 1792100000 }, output = {};
onLoad(input, output);
evaluate(input, output); bleEventHandler(0, 100); evaluate(input, output); bleEventHandler(0, 107);
evaluate(input, output); bleEventHandler(0, 109); evaluate(input, output);
onExerciseStart(input, output); evaluate(input, output);
""")
check("fresh watch for the tamper and edge checks: running", "state + ' ' + lastNonce + ' ' + packetError", "10 0 0")
func arr(_ p: [UInt8]) -> String { "[" + p.map(String.init).joined(separator: ",") + "]" }

// PROTOCOL.md section 8: flipping any single bit of a packet makes the watch
// reject it. The watch shows 100 mg/dL; a sealed 150 mg/dL packet is fed with
// each of its 128 bits flipped in turn, each time with lastNonce just below its
// nonce (so only the flip can make it fail). Rejected = the decoder returns a
// negative number AND the reading, trend and nonce on the watch stay as they were.
// Flipped nonce bits end as -2 (tag) or -3 (clock window), both count.
var tn = UInt32(1792100100)
feed(pkt(live(100, 4, age: 0), tn - 1), now: tn - 1)
let tamperPkt = pkt(live(150, 2, age: 0), tn)
js("""
var tp = \(arr(tamperPkt)), tN = \(tn), tRej = 0, tBad = [], tCodes = {}, tG = G(), tRaw = rawGlucose;
input.now = tN;
for (var bit = 0; bit < 128; bit++) {
  var q = tp.slice(); q[bit >> 3] ^= 1 << (bit & 7);
  var r = decode(q, BRIDGE_KEY, tN, tN - 1);
  lastNonce = tN - 1;
  bleEventHandler(0, 106, q); evaluate(input, output);
  var same = rawGlucose == tRaw && G() == tG && lastNonce == tN - 1 && (trend & 7) == 4;
  if (typeof r === 'number' && r < 0 && same) { tRej++; tCodes[r] = (tCodes[r] || 0) + 1; } else { tBad.push(bit + ':' + (typeof r === 'number' ? r : 'accepted')); }
}
lastNonce = tN - 1; packetError = 0;
bleEventHandler(0, 106, tp); evaluate(input, output);
""")
check("tamper: every one of the 128 single-bit flips rejected (count, bits that failed)", "tRej + ' ' + tBad.join()", "128 ")
check("tamper: all rejected as -2 (the tag is checked before the clock window, so even nonce flips end as -2)", "Object.keys(tCodes).sort().join() + ' ' + tCodes[-2]", "-2 128")
check("tamper: the unflipped packet is accepted under the same conditions", "rawGlucose + ' ' + lastNonce + ' ' + packetError", "150 \(tn) 0")

// Extreme but legal values (third-party bridges may send any of them): the
// outputs (float32 on the watch) must stay finite, non-negative and below
// 2^24, over a full 19-tick graph cycle (22 ticks here), with no JS exception
// and no '!' line in the log. Each packet must also be accepted.
js("""
var edgeBad = [], edgeN = 0;
function runEdge(label, q, nonce) {
  input.now = nonce; evaluate(input, output); // the watch's clock (watchNow) moves on with its tick
  logs = []; packetError = 0; bleEventHandler(0, 106, q);
  if (packetError !== 0 || lastNonce !== nonce) { edgeBad.push(label + ' not accepted ' + packetError); }
  for (var t = 0; t < 22; t++) {
    evaluate(input, output);
    ['glState', 'ageRate', 'pumpState', 'graph'].forEach(function(f) {
      var v = output[f];
      if (!(typeof v === 'number' && isFinite(v) && v >= 0 && v < 16777216)) { edgeBad.push(label + ' t' + t + ' ' + f + '=' + v); }
    });
  }
  if (logs.some(function(l) { return l.indexOf('!') >= 0; })) { edgeBad.push(label + ' log ' + logs.join('|')); }
  edgeN++;
}
""")
var en = tn + 1000
let edgeCount = 2 * 2 * 2 * 3 * 2 + 2 + 1 + 2 + 5   // 48 live matrix + 2 + status + 2 history + 5 types
let failuresBefore = failures
func edge(_ label: String, _ m: [UInt8]) {
    en += 1
    js("runEdge('\(label)', \(arr(pkt(m, en))), \(en));")
}
for mg in [false, true] {
    for rate in [-128, 127] {
        for age in [0, 255] {
            for (iob, cob, loop) in [(100.0, 126.0, 126), (-100.0, 126.0, 126), (nil, nil, nil)] as [(Double?, Double?, Int?)] {
                for reserved in [false, true] {
                    var m = live(1023, 7, mg: mg, aid: true, rate: rate, age: age, iob: iob, cob: cob, loop: loop)
                    if reserved { m[3] |= 0xFC } // p0 bits 26-31, which BridgeMessage.live sends as 0
                    let iobText = iob.map { String($0) } ?? "-"
                    edge("live mg=\(mg) rate=\(rate) age=\(age) iob=\(iobText) res=\(reserved)", m)
                }
            }
        }
    }
}
edge("live no reading, reserved bits", { var m = live(0, 0, age: 255); m[3] |= 0xFC; return m }())
edge("live 1 mg/dL, trend 0, no AID", live(1, 0, mg: true, rate: 0, age: 0, iob: 0, cob: 0, loop: 0))
var st15 = BridgeMessage.status(.ok, source: .other); st15[0] |= 15 << 3
edge("status code 15, source 3", st15)
edge("history offset 255, all 1023", BridgeMessage.history(offset: 255, readings: [1023, 1023, 1023, 1023, 1023]))
edge("history offset 0, all 1023", BridgeMessage.history(offset: 0, readings: [1023, 1023, 1023, 1023, 1023]))
for ty in 3...7 {
    var m = live(1023, 7, mg: true, aid: true, rate: 127, age: 255, iob: 100, cob: 126, loop: 126)
    m[0] = (m[0] & ~7) | UInt8(ty)
    edge("type \(ty)", m)
}
check("edge values: no JS exception", "\(failures == failuresBefore)", "true")
check("edge values: all packets accepted, outputs finite, 0 <= x < 2^24 (count, problems)", "edgeN + ' ' + edgeBad.slice(0, 5).join(' | ')", "\(edgeCount) ")

// --- Signal lost with the bridge still answering (17 Nov) ---------------------
// The bridge keeps sending packets that reset the age: 'no reading' packets
// (sensor gap) or the old reading with its growing age (CGM app stopped). The
// 10-min repeat in quiet sports must still come, counted per tick.
js("""
function lostRun(sport, pk, from, n) {
  ctx_reload(); input.sport = sport; indications = [];
  var i = 0, t;
  for (t = 0; t <= n; t++) {
    input.now = from + t;
    while (i < pk.length && pk[i][0] == input.now) { bleEventHandler(0, 106, pk[i][1]); i++; }
    evaluate(input, output);
  }
  return indications.join();
}
""")
func lostPkts(_ ps: [(UInt32, [UInt8])]) -> String {
    "[" + ps.map { "[\($0.0),\(arr(pkt($0.1, $0.0)))]" }.joined(separator: ",") + "]"
}
ctx.setObject(unsafeBitCast({ () -> Void in
    ctx.evaluateScript(mainSrc)
    js("decode = undefined; logs = []; input = { now: 1793000000, sport: 3 }; output = {}; onLoad(input, output); evaluate(input, output); bleEventHandler(0, 100); evaluate(input, output); bleEventHandler(0, 107); evaluate(input, output); bleEventHandler(0, 109); evaluate(input, output); onExerciseStart(input, output); evaluate(input, output);")
} as @convention(block) () -> Void, to: AnyObject.self), forKeyedSubscript: "ctx_reload" as NSString)
let gapT0: UInt32 = 1793001000
var gap: [(UInt32, [UInt8])] = [(gapT0, live(130, 4))]
for k in 0..<17 { gap.append((gapT0 + 60 + 90 * UInt32(k), live(0, 0, age: 255))) }
check("quiet, sensor gap ('no reading' every 90 s, 25 min): lost at once, again at 10 and 20 min", "lostRun(12, \(lostPkts(gap)), \(gapT0), 1560)", "StopTimer,StopTimer,StopTimer")
let oldT0: UInt32 = 1793010000
var old: [(UInt32, [UInt8])] = []
for m in 0...25 { old.append((oldT0 + 60 * UInt32(m), live(130, 4, age: m))) }
check("quiet, CGM app stopped (old reading, age growing, 25 min): at 10 and 20 min only", "lostRun(12, \(lostPkts(old)), \(oldT0), 1500)", "StopTimer,StopTimer")
check("running, CGM app stopped: once at 10 min, no repeat", "lostRun(3, \(lostPkts(old)), \(oldT0), 1500)", "StopTimer")

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILURE(S)")
