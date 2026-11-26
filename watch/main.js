// ---------------------------------------------------------------------------
// Glucose Trace -- SuuntoPlus main.js
//
// Receives sealed glucose packets from the companion iOS bridge over BLE and
// displays current glucose, trend, age, and rate-of-change on the watch next
// to heart rate and pace, with optional alerts (low, high, falling and
// rising fast, AID alert, signal lost, no phone, login failed) and a post-workout summary. Two layouts, switched by holding
// the up button for 1 s (see onEvent): Sport (q.html: glucose, HR, pace) and
// Daily (daily.html: glucose, clock, date, battery, IOB/COB and a 3-hour
// graph).
//
// Memory: the watch gives an app ~28 KB, and every function, variable and
// string constant here stays in it for the whole workout. Run-once code
// therefore lives in ext files, which are loaded from flash, called, and
// freed (main.js sets ext = undefined):
//   ext1.js  BLE connection steps ext4.js  packet decoder
//   ext2.js  layout choice        ext5.js  settings (onLoad)
//   ext3.js  test mode readings   ext6.js  post-workout summary
// Comments cost nothing: the build strips them.
//
// BLE packet: 16 bytes, encrypted and authenticated with the shared bridge
// key -- see ext4.js and PROTOCOL.md (v5). Each packet carries one message:
//   live     glucose mg/dL, trend 0-7, display unit, AID alert, rate in
//            mg/dL per 5 min, age in minutes (capped 255), IOB, COB, loop age
//   history  five readings for the graph (on connect)
//   status   why the bridge has no (new) data
//
// The watch sends one thing back: a single byte 01 written to the characteristic
// when the workout is paused (onExercisePause), so the bridge can tell a
// finished workout from a lost link. A hint only; see PROTOCOL.md.
//
// Units: readings are kept in mg/dL and shown in the phone's unit. The
// thresholds accept either unit: below 30 is mmol/L, otherwise mg/dL.
//
// Settings (ext5.js): low / high thresholds, stale age, alerts on/off,
// record in workout, bridge key (32 hex digits shown in the bridge app), and
// the alert thresholds for quiet sports (see Alerts). Builds deployed from
// the SuuntoPlus Editor read them from data.json only -- the Suunto app's
// settings screen applies to store installs.
//
// Outputs (numbers only, and float32 on the watch: packed values stay below
// 2^24). A sport mode allows only ~15 subscriptions in total, and every
// template callback costs memory, so values are packed:
//   con                  : mandatory "connection alive" flag for device-type
//                          apps. Nonzero closes the Searching-view popup.
//   glState              : trend + 8 * colour + 32 * status + 256 * unit
//                          + 512 * glucose + 2^19 * bridge status
//                            trend   0-7
//                            colour  0=gray 1=green 2=orange 3=red
//                            status  0 ok, 1 stale, 2 no data, 3 no key set,
//                                    4 wrong key or another phone, 5 replayed packet / clock off,
//                                    6 phone disconnected
//                            unit    0 mmol/L, 1 mg/dL
//                            glucose in the display unit: mmol/L x 10 or
//                                    mg/dL, 0 = no data
//                            bridge status 0 ok, 1 no internet, 2 source
//                                    down, 3 login failed, 4 no new data,
//                                    5 no sensor, 6 bridge off (PROTOCOL.md)
//   ageRate              : age + 16384 * (rate + 128) + 2^22 * AID alert
//                            age     seconds since the reading, 9999 = no data
//                            rate    per 5 min: mmol/L x 10 or mg/dL
//                            AID alert 1 while the phone reports an open
//                                    pump / CGM alert (PROTOCOL.md, live message)
//   bloodGlucoseExercise : mmol/L (shown with one decimal), logged for the post-workout graph. Only
//                          set for fresh readings with recording enabled
//   bloodGlucoseMgdl     : mg/dL, the same for phones set to mg/dL; only
//                          one of the two is ever set
//   pumpState            : (IOB x10 + 512) * 16384 + 128 * loop + COB,
//                          one output (and one template callback) for the
//                          pump line, at 0.1 U and capped:
//                            IOB part  0-1022, 1023 = unknown (MDI)
//                            loop      age in minutes 0-126, 127 = unknown
//                            COB       g 0-126, 127 = unknown
//   graph                : the 3-hour graph, streamed: one of 19 parts per
//                          second, p + 32 * a + 16384 * b + 2^23 * s
//                          (a, b 0-511; s = this block number & 1, so the
//                          template shifts its dots the moment a new
//                          5-minute block starts):
//                            p 0-17  a, b = mg/dL of 5-min blocks 2p and
//                                    2p + 1 back (0 = this block), 0 = none
//                            p 18    a, b = the Low and High settings in mg/dL
//                          A template that reloads has the whole graph again
//                          within 19 s.
//
// Watch log lines ('NSG ' + code; short, as each text stays in memory):
//   load  app loaded              a+ / a-  view activated / deactivated
//   v+    sport view loaded       d+       daily view loaded
//   daily / sport   layout switched        quiet / normal   alert set chosen
//   c0! c1! c4! read! open! sport!  that call threw (c = connection step:
//         0 connect, 1 register, 4 notifications)
//   c0- c1- c4-  connection step failed (retried)
//   lay!  layout not saved        sub! <path>  subscription refused
//   lim <low> <high> <alert low> <alert high> r<repeat min>  settings (ext5.js)
//   aid   the phone reports an AID alert (pump / CGM problem)
//   e<n>  BLE event with no handler: 103 read failed, 104 pause byte sent,
//         105 pause byte refused (a bridge without Write), 111 connect made
// ---------------------------------------------------------------------------

var TEST_MODE = 0; // 1 = readings from ext3.js instead of BLE (simulator)

// --- Settings (ext5.js) --------------------------------------------------
var LOW_THRESH, HIGH_THRESH, AGE_STALE_SEC, ALERTS_ON, RECORD_ON;
var BRIDGE_KEY; // the key as 4 words, 0 when missing or not 32 hex digits
// Quiet sports: [low, high, falling fast only below, 1 while in one,
// ' id id ... ' Suunto activity IDs of the quiet sports (ext5.js)]
var QUIET;
var ALERT; // [alert low, alert high, repeat-low s (0 off)]: alerts outside quiet sports;
           // ALERT[3] = Low/High packed for graph part 18 (ext5.js)

// --- Units -------------------------------------------------------------------
// Converts a mg/dL value for display, or for comparing with a threshold
// (mmol = threshold < 30): mmol/L rounded to 0.1 with Nightscout's factor,
// as the phone shows it, or whole mg/dL.
var inUnit = function(mg, mmol) {
  return mmol ? Math.round(mg * 10 / 18.01559) / 10 : Math.round(mg);
};

// --- State machine & BLE connection plumbing -------------------------------
// States: 0 connect, 1 register, 4 enable notifications, 5 disconnected,
// 6 notifications on, 10 running, 97 waiting after a disconnect, 98 waiting
// to retry (also: up to 30 s for notifications to be enabled), 99 waiting for
// a BLE event. The notification characteristic is id 0 (see ext1.js).
var state, connection, registered, exerciseStarted;

// --- Failure retry ----------------------------------------------------------
// On a failed connect/register/config the state machine parks in state 98
// for retryDelay seconds, then re-enters retryState. The delay doubles per
// consecutive failure (5 s -> 60 s cap) and resets once notifications are on.
var retryState = 0;
var retryWait  = 0;
var retryDelay = 5;

var scheduleRetry = function(target) {
  retryState = target;
  retryWait  = retryDelay;
  retryDelay = Math.min(60, retryDelay * 2);
  state = 98;
};

// --- External-function holder ---------------------------------------------
// All ext files assign into this single var. Overwriting it lets the previous
// closure be GC'd before the next one is allocated. This mirrors the Suunto
// reference example pattern and is the documented memory-safety idiom.
var ext;

var loadExt = function(ix) {
  ext = undefined; // gc hint -- allow previous ext to be collected first
  ext = evalFile('{file_path}/ext' + ix + '.js');
};

// --- Read-heartbeat: only when the bridge has gone quiet --------------------
// The bridge notifies on every new CGM reading, so the watch only reads when
// nothing has arrived for 90 s (every packet resets the count; 20 s near
// the next reading, see evaluate). 90 s, not 60: with 1-minute sensors a
// 60 s read landed in the same second as the next notification, decoding
// every reading twice. Test mode uses the same count to take a reading
// every 11 s.
var readTick = 0;

// --- Decoded BLE values (refreshed on every accepted packet) ---------------
var rawGlucose      = 0; // mg/dL
var trend           = 0; // trend 0-7, + 8 when the phone shows mg/dL, + 32 AID alert, + 64 * bridge status 0-6
var localAgeSeconds = 0; // age of the newest reading; keeps counting while disconnected
var rateRaw         = 0; // mg/dL per 5 min
var watchNow;            // watch clock (unix s), from the "now" input
var lastNonce       = 0; // newest accepted packet; older ones are replays
var packetError     = 0; // status code of the last rejected packet, 0 = none; 6 = phone disconnected
var quietSec        = 0; // seconds since the bridge last sent anything; -1 = back after 'No phone'
var pump            = 16777215; // IOB, loop age and COB as the bridge packs them (pumpState layout), all unknown
var loopOffset      = 0;        // loop age minus reading age, in s

// --- 3-hour graph ----------------------------------------------------------
// The newest reading of each 5-minute block (block = unix time / 300), kept
// for 36 blocks: GH holds mg/dL (max 511), GB the block number, both at
// block % 36, so an old block is recognised by its number. In test mode a
// block is one reading. graphTick picks the part sent each second: the "now"
// input does not change every second on the watch (2026-10-23: the same part
// was sent for a minute, so a reloaded graph showed one pair of dots).
var GH = new Float32Array(36), GB = new Float32Array(36), graphTick = 0;

// --- Colour logic ----------------------------------------------------------
// Gray overrides everything else when data is missing or stale, so a
// forgotten phone in the changing room doesn't keep showing a "green" reading
// from 20 minutes ago.
// With t ([low, high]) the alert thresholds are used instead (Alert low /
// high, or the quiet-sport ones): alerts only; the screen and the summary
// always use Low and High.
var colorIndex = function(raw, ageSec, t) {
  var lo = t ? t[0] : LOW_THRESH, hi = t ? t[1] : HIGH_THRESH;
  if (raw <= 0)                return 0;
  if (ageSec >= AGE_STALE_SEC) return 0;
  if (inUnit(raw, lo < 30) < lo) return 3;
  if (inUnit(raw, hi < 30) > hi) return 2;
  return 1;
};

// --- Blank all glucose outputs (startup, disconnect, no reading yet) -------
var writeNoData = function(output) {
  output.bloodGlucoseExercise = undefined;
  output.bloodGlucoseMgdl     = undefined;
  output.ageRate              = 9999 + 16384 * 128 + (trend & 32 ? 4194304 : 0); // no data, rate 0; an AID alert still shows (sensor failure)
  output.glState              = 32 * (packetError || 2) + 256 * (trend >> 3 & 1) + 524288 * (trend >> 6);
};

// --- Open a sealed packet (shared by notification and read_done events) ----
// A rejected packet keeps the last good reading but flags the status, so a
// wrong key or a replay attempt is visible on the watch. The decoder is
// loaded on the first packet and kept: building it per packet left garbage
// that only a rare full GC frees (see ext4.js). In test mode the reading
// comes from ext3.js, which stands in for the decoder. A history packet (flag 16,
// sent by the bridge on connect to backfill the graph; five readings) only
// fills empty graph blocks: the live reading, alerts and pump data stay as
// they are. A status packet (flag 64) sets the bridge's status, kept in
// trend bits 6-9 until the next one; 'Login failed' (3) buzzes once (the check-the-watch sound, see Alerts), as only
// the phone can fix it. Other types (flag 128) are ignored.
// The bridge answers reads with its queued history, so after a history
// packet the watch reads again 2 s later until the live one comes back:
// the watch sets the pace, which also works with the phone app in the
// background (iOS pauses its timers there).
var decode;
var openPacket = function(data) {
  var r = -2, b, i;
  if (readTick < 88) { readTick = 0; } // a live notification must not end a backfill (1-min CGMs)
  quietSec = (quietSec >= 120 || quietSec < 0) ? -1 : 0; // the bridge is there (even if the packet is rejected); -1 survives a second packet before the next tick (2026-11-01: a backfill right after a reconnect lost the 'back' buzz)
  alertKind &= 31; // and the repeating 'No phone' stops
  try {
    if (!decode) { loadExt(TEST_MODE ? 3 : 4); decode = ext(); ext = undefined; }
    r = decode(data, BRIDGE_KEY, watchNow, lastNonce);
  } catch (e) { systemEvent('NSG open!'); }
  if (typeof r === 'number') {
    packetError = (r == -1) ? 3 : (r == -2) ? 4 : 5;
    return;
  }
  packetError = 0;
  lastNonce   = r[4];
  // Data flows, so the link works: drop a pending retry or wait (2026-11-01:
  // a retry loop kept going after the bridge was back, with no reads).
  if (registered && exerciseStarted && state >= 98) { state = 10; }
  if (r[1] & 208) {
    if (r[1] & 16) {
      for (i = 0; i < 5; i++) {
        b = r[0] - i; // only blocks inside the graph's 36 (an older one would take a newer one's slot)
        if (r[5][i] && GB[b % 36] != b && b > Math.floor(watchNow / 300) - 36 && b <= watchNow / 300) { GH[b % 36] = Math.min(511, r[5][i]); GB[b % 36] = b; }
      }
      readTick = 88;
    } else if (r[1] & 64) {
      i = r[0] < 7 ? r[0] : 0; // codes this watch can show
      if (i == 3 && trend >> 6 != 3 && ALERTS_ON) { playIndication('StopTimer', false, 2); }
      trend = (trend & 63) + 64 * i;
    }
    return;
  }
  b = TEST_MODE ? lastNonce : Math.floor((r[4] - r[2] * 60) / 300); // the reading's block
  if (r[0] && r[2] < 180) { // a 'no reading' packet (age 255) or an old one would wipe a newer block's dot
    GH[b % 36] = Math.min(511, r[0]);
    GB[b % 36] = b;
  }
  rawGlucose      = r[0];
  trend           = r[1] + (trend & 960); // the bridge status stays
  localAgeSeconds = r[2] * 60 + (TEST_MODE ? 0 : Math.max(0, watchNow - r[4])); // + the packet's own delay: a relayed packet can't look fresh
  rateRaw         = r[3];
  pump            = r[5];
  loopOffset      = ((r[5] >> 7 & 127) - r[2]) * 60;
};

// --- Alerts ------------------------------------------------------------------
// One alert when glucose goes below Alert low or above Alert high (by
// default 5.0 and High; e.g. Low 3.9 for the colours with Alert low 5.0 for
// an early warning during exercise), and one softer notice
// once it is back in range; only a low repeats (Repeat low alert). Back in range needs 5 mg/dL
// (~0.3 mmol/L) inside the limit, so a reading hovering at the limit does
// not buzz every minute. "Falling fast" alerts once when it starts, unless
// glucose is already low: the CGM's own SingleDown / DoubleDown arrow -- no
// extrapolation -- with the rate (-11 mg/dL = -0.6 mmol/L per 5 min or
// steeper) as fallback when the arrow is unknown. "Rising fast" is the
// mirror image (SingleUp / DoubleUp, or +11 mg/dL per 5 min), once, unless
// glucose is already high. Both are the CGM's trend, not a forecast.
// Sounds (owner's choice, 17 Nov 2026): every problem plays StopTimer,
// "check the watch" (the screen says what is wrong): low, high, falling or
// rising fast, AID alert, no phone, signal lost, login failed. Every
// all-clear plays Confirm. The third argument of playIndication is the
// priority (0-2: whether it cuts into a sound already playing), not a
// count: 2 for every StopTimer, so a problem is never swallowed by a sound
// still playing (owner, 17 Nov; it also cuts into the watch's own workout
// sounds), 1 for Confirm. Vibrates, and beeps
// if tones are on (the watch setting: apps can't ask for vibration only).
//
// Quiet sports (yoga, pilates, walking, stretching, meditation, hunting) are
// for quiet surroundings, so fewer alerts sound there, each with its own
// setting: below Quiet low (3.9), above Quiet high (13.9), falling fast only
// while below Quiet falling-fast (6.5), and rising fast. No back-in-range
// or 'back' notices; 'No phone' does buzz (owner, 26 Nov 2026: a fall that
// starts just after the link drops must not go unannounced until signal
// lost); signal lost (no reading for 10 min) buzzes every 10 min while it
// lasts, as the alerts can't work then.
// + 32: contact was lost while the last reading was low or falling fast (by
// the alert limits in use), so 'No phone' repeats every 2 min until the
// bridge is back (owner, 26 Nov 2026). Cleared by any packet.
var alertKind = 0; // range 0 in, 1 low, 2 high; + 4 falling fast, + 8 rising fast; + 16 AID alert sounded; + 32 lost while low / falling
var lossAlerted = 0; // seconds without a reading since 'signal lost' (10 min), 0 = not lost
// A low that persists sounds again every ALERT[2] seconds (setting "Repeat
// low alert", 15 min by default; quiet sports too): one buzz is easy to miss
// mid-effort. Highs and falling fast stay one alert per episode.
var lowFor = 0;

// Runs once per second while the reading is under 10 min old: alerts, then
// (only while fresh, i.e. not grey) the post-workout stats (one function
// instead of two: each costs a few hundred bytes of the ~28 KB heap).
var onFreshReading = function(fresh) {
  var q     = QUIET[3];
  var t     = q ? QUIET : ALERT;
  var c     = colorIndex(rawGlucose, 0, t);
  var range = (c == 3) ? 1 : (c == 2) ? 2 : 0;
  var tr    = trend & 7; // 1-2 rising fast, 6-7 falling fast, 0 unknown
  var fast  = (tr >= 6 || (!tr && rateRaw <= -11)) ? 4 : ((tr && tr <= 2) || (!tr && rateRaw >= 11)) ? 8 : 0;
  var was   = alertKind & 3;
  if (q && fast == 4 && !(inUnit(rawGlucose, QUIET[2] < 30) < QUIET[2])) { fast = 0; }
  if (!range && was == 2 && colorIndex(rawGlucose + 5, 0, t) == 2) { range = 2; } // not clearly back yet
  if (!range && was == 1 && colorIndex(rawGlucose - 5, 0, t) == 3) { range = 1; }
  c = colorIndex(rawGlucose, 0); // the summary counts time in Low-High
  if (ALERTS_ON) {
    if (range != was && (range || !q)) {
      playIndication(range ? 'StopTimer' : 'Confirm', false, range ? 2 : 1);
      lowFor = 0;
    } else if (range == 1 && ALERT[2] && ++lowFor >= ALERT[2]) {
      lowFor = 0;
      playIndication('StopTimer', false, 2);
    } else if (fast && !(alertKind & fast) && range != fast / 4) { // not when already low (falling) / high (rising)
      playIndication('StopTimer', false, 2);
    }
  }
  alertKind = range + fast + (alertKind & 16);
  if (RECORD_ON && fresh) { // the summary counts fresh readings only
    if (stats[0] == 0 || rawGlucose < stats[2]) { stats[2] = rawGlucose; }
    if (rawGlucose > stats[3]) { stats[3] = rawGlucose; }
    stats[1] += rawGlucose;
    stats[0]++;
    if (c == 1) { stats[4]++; }
  }
};

// --- Post-workout summary (sampled once per second from fresh readings) -----
// One array instead of five variables: Duktape grows its scope record once
// a script has more than ~56 top-level names.
// stats = [samples, sum, min, max (mg/dL), samples in range]
var stats = new Float32Array(5);

// ---------------------------------------------------------------------------
// BLE event handler -- dispatches state-machine transitions on framework
// events. The framework attempts automatic reconnection on DISCONNECT (101),
// which re-fires CONNECTED (100) and re-enters the registration flow. Failure
// events (108/110/112) schedule a delayed retry of the step that failed.
// ---------------------------------------------------------------------------
var bleEventHandler = function(characteristicId, eventId, data) {
  // systemEvent('BLE ' + eventId); // uncomment to trace events in the watch log
  switch (eventId) {
    case 100: // CONNECTED
      // If we've already registered the characteristic (reconnect case),
      // skip straight to re-enabling notifications. Otherwise register first.
      state = registered ? 4 : 1;
      break;

    case 107: // UUID_REGISTERED
      registered = 1;
      state = 4; // next: enable notifications
      break;

    case 101: // DISCONNECTED (framework will auto-reconnect)
      state = 5;
      break;

    case 109: // CONFIG_DONE (notifications enabled)
      retryDelay = 5;
      state = 6;
      break;

    case 108: // UUID_REGISTER_FAILED
    case 110: // CONFIG_FAILED
    case 112: // CONNECT_FAILED
      // Retry the connection step that failed: 1 register, 4 notifications,
      // 0 connect (with a new connection).
      var step = eventId == 108 ? 1 : eventId == 110 ? 4 : 0;
      systemEvent('NSG c' + step + '-');
      if (!step) { connection = undefined; }
      scheduleRetry(step);
      break;

    case 102: // READ_DONE (age re-sync)
    case 106: // NOTIFICATION (new reading)
      if (characteristicId == 0) { openPacket(data); }
      break;

    default: // logged: 103 READ_FAILED (link up, bridge not answering), 104 / 105 WRITE_DONE / FAILED (pause byte; 105 = bridge without Write), 111 CONNECT_DONE (attempt made)
      systemEvent('NSG e' + eventId);
  }
};

// ---------------------------------------------------------------------------
// Lifecycle callbacks
// ---------------------------------------------------------------------------
function onLoad(input, output) {
  systemEvent('NSG load'); // diagnosis: logs a restart mid-workout
  loadExt(5);
  var s = ext();
  ext = undefined;
  LOW_THRESH = s[0]; HIGH_THRESH = s[1]; AGE_STALE_SEC = s[2]; ALERTS_ON = s[3];
  RECORD_ON  = s[4]; BRIDGE_KEY  = s[5]; QUIET         = s[6]; ALERT = s[7];
  packetError = BRIDGE_KEY ? 0 : 3;
  output.con = 0;
  writeNoData(output);
  registered      = 0;
  exerciseStarted = 0;
  state           = 0;
}

// A workout must be paused before it can be ended, and onExerciseEnd comes too
// late for a write to go out: tell the bridge now (PROTOCOL.md, pause message).
// The guard skips the call before any connection exists; the try/catch is
// still needed, as the handle is stale after a disconnect and appConn throws.
function onExercisePause(input, output) {
  if (connection != null) { try { appConn.writeChar(connection, 0, [1]); } catch (e) {} }
}

function onExerciseStart(input, output) {
  exerciseStarted = 1;
  if (rawGlucose <= 0) { loopOffset += localAgeSeconds; localAgeSeconds = 0; } // give the link 10 min before "signal lost"; the loop age stays right
}

// Once per second while the workout runs (from evaluate): alerts, outputs
// and graph. Its own function so neither stays one large compiled block
// (evaluate was 3.9 KB; the largest block the watch can place is ~4.1 KB).
var exerciseTick = function(output) {
  // One buzz when no reading has arrived for 10 min (phone out of range,
  // Nightscout down, bridge stopped, sensor gap), and one when readings are
  // back. Quiet sports: no 'back', but the lost buzz again every 10 min while
  // it lasts. Counted per tick in lossAlerted, not from the age: packets that
  // carry no reading or an old one reset the age, so it never reached the
  // next 10-min mark.
  if (localAgeSeconds >= 600) {
    if (ALERTS_ON && (!lossAlerted || (QUIET[3] && lossAlerted % 600 == 0))) { playIndication('StopTimer', false, 2); }
    lossAlerted++;
  } else if (lossAlerted) {
    lossAlerted = 0;
    if (ALERTS_ON && !QUIET[3]) { playIndication('Confirm', false, 1); }
  }
  // 'No phone' and one buzz when nothing has come from the bridge for
  // 2 min, one buzz when it is back. The watch reads at least every 90 s
  // (each read is answered), so that is a missed read. Silence, not the
  // DISCONNECTED event: the Bluetooth link to the phone often stays up
  // (the Suunto app shares it), and a stopped bridge only showed as a
  // failed read (2026-10-30). Short drops (~45 s) stay quiet. Quiet sports
  // buzz 'No phone' too, but not 'back'. If the last reading was low or
  // falling fast, 'No phone' repeats every 2 min until the bridge is back:
  // the watch can't see a low that develops meanwhile.
  if (quietSec < 0) {
    systemEvent('NSG phone+');
    if (ALERTS_ON && !QUIET[3]) { playIndication('Confirm', false, 1); }
  }
  if (++quietSec >= 120) {
    if (packetError != 3 && packetError != 4) { packetError = 6; } // unless the key is the problem
    rawGlucose = 0; // the next packet brings the reading back
    if (alertKind & 5) { alertKind |= 32; } // lost while low or falling fast
    alertKind &= 48; lowFor = 0; // and a glucose alert that still applies sounds again
    writeNoData(output); // here too: a connect step (below) writes no outputs
    if (quietSec == 120) { systemEvent('NSG phone-'); }
    if (ALERTS_ON && (quietSec == 120 || (alertKind & 32 && quietSec % 120 == 0))) { playIndication('StopTimer', false, 2); }
    // Enable the notifications again on the same connection, every 2 min
    // while it lasts: what brought the data back after 'Service vanishes'
    // and 'Drop and hide' (2026-11-01). Never a second connection: there
    // is no way to close one, and a second connect to the same phone
    // dropped the whole phone link, after which every connect threw. Nor
    // a second regUuid: the same id throws ('Duktape BLE API 6'), a new id
    // gets no notifications (they keep coming under the first) and the
    // third throws ('Duktape BLE API 9'). After a DISCONNECTED (97) the
    // system reconnects by itself.
    if (quietSec % 120 == 0 && state == 10) {
      systemEvent('NSG rr');
      state = 4;
    }
  }
  // One urgent buzz when the phone reports an AID alert (occlusion, pump
  // fault, reservoir empty, sensor failure...; quiet sports too, like the
  // low alert); the details are on the phone. Again only after it cleared
  // (acknowledged there) or the link dropped.
  if (!(trend & 32) != !(alertKind & 16)) {
    alertKind ^= 16;
    if (alertKind & 16) {
      systemEvent('NSG aid');
      if (ALERTS_ON) { playIndication('StopTimer', false, 2); }
    }
  }
  // Loop age counts up with the reading's age between packets.
  b = pump >> 7 & 127; // loop age when the packet came, 127 = unknown
  output.pumpState = b == 127 ? pump : pump + 128 * (Math.min(126, Math.max(0, Math.floor((localAgeSeconds + loopOffset) / 60))) - b);
  // Graph part p, see Outputs.
  var p = graphTick++ % 19;
  var b = (TEST_MODE ? lastNonce : Math.floor(watchNow / 300)) - 2 * p;
  output.graph = 8388608 * (b & 1) + (p < 18
    ? p + 32 * (GB[b % 36] == b ? GH[b % 36] : 0) + 16384 * (GB[(b + 35) % 36] == b - 1 ? GH[(b + 35) % 36] : 0)
    : 18 + ALERT[3]);
};

// ---------------------------------------------------------------------------
// Main loop -- fires ~1 Hz after onLoad, before and during the workout.
// ---------------------------------------------------------------------------
function evaluate(input, output) {
  // systemEvent('STATE ' + state); // uncomment for state-machine debugging
  watchNow = input.now;
  // Sport of this sport mode, from the manifest input: quiet sports (list in
  // ext5.js) get the quiet alerts and start on the Daily layout.
  var sport = QUIET[4].indexOf(' ' + input.sport + ' ') >= 0 ? 1 : 0;
  if (sport != QUIET[3]) {
    QUIET[3] = sport;
    systemEvent(sport ? 'NSG quiet' : 'NSG normal');
  }

  // Test mode: no BLE, a reading from ext3.js every 11 s.
  if (TEST_MODE) {
    exerciseStarted = 1;
    state = 10;
    if (readTick == 11) { openPacket(); }
  }

  // --- Local age heartbeat ------------------------------------------------
  // Tick every second so the age display updates smoothly between BLE pushes.
  // Re-synced to authoritative value from the bridge on every packet. It
  // keeps counting while disconnected, which drives the signal-lost alert.
  localAgeSeconds++;

  if (exerciseStarted) { exerciseTick(output); }

  // Explicit read every 90 s while running (age re-sync); before the start
  // only the reads that continue a graph backfill (2 s apart, see openPacket).
  // With the phone locked, a read is what makes the bridge fetch (iOS pauses
  // its timers), so from 4.5 min after a reading (the age is in whole
  // minutes: up to 59 s short) the watch reads every 20 s until the next one
  // arrives: no later than ~45 s after it is taken, before the 6-min stale
  // mark (2026-11-01: 90 s reads delivered up to 95 s late, grey for 30 s).
  // Back to 90 s from 10 min (signal lost): no fast reads through an outage.
  if (state == 10 || (state == 6 && readTick >= 88)) {
    if (++readTick >= (localAgeSeconds >= 270 && localAgeSeconds < 600 ? 20 : 90)) {
      readTick = 0;
      try { appConn.readChar(connection, 0); } catch (e) { systemEvent('NSG read!'); }
    }
  }

  switch (state) {
    // appConn calls can throw on the watch; an uncaught throw would abort
    // evaluate(), so each step falls back to the timed retry instead.
    case 0:
    case 1:
    case 4:
      // Connection step from ext1.js (0 connect, 1 register the
      // characteristic, 4 enable notifications), loaded, called and freed;
      // then wait for its BLE event (100 / 107 / 109).
      try {
        loadExt(1);
        connection = ext(state, connection, bleEventHandler);
        // Step 4 waits only 30 s for its event (state 98 counts it down): with
        // the phone locked it sends only when read, so an enable that is never
        // answered (109 / 110) must not stop the reads for good. Running: on
        // to state 10 (reads resume; the 2-minute silence rule enables again
        // later). Not started: the step is run again. Steps 0 and 1 wait as
        // long as it takes.
        if (state == 4) { retryWait = 30; retryState = exerciseStarted ? 10 : 4; state = 98; }
        else { state = 99; }
      } catch (e) { systemEvent('NSG c' + state + '!'); scheduleRetry(state); }
      ext = undefined;
      break;

    case 5:
      // Post-disconnect cleanup. The framework auto-reconnects, which will
      // re-fire CONNECTED. We keep `registered = 1` so the reconnect path
      // skips straight to enabling notifications (state 4) rather than
      // re-registering. Blank the outputs so the screen doesn't freeze on
      // the last reading while disconnected.
      output.con = 0;
      if (packetError != 3 && packetError != 4) { packetError = 6; } // 'No phone', unless the key is the problem
      rawGlucose = 0;
      trend     &= 8; // keep the unit for the placeholder and summary
      rateRaw    = 0;
      alertKind  = alertKind & 5 ? 32 : 0; // remember a low / fall for the repeating 'No phone'
      writeNoData(output);
      state = 97;
      break;

    case 6:
      // Notifications enabled -- close the Searching-view.
      output.con = 1;
      if (exerciseStarted) { state = 10; }
      break;

    case 98:
      // Back off after a failure event, then retry the failed step (or, after
      // step 4, go on to state 10: see case 4).
      retryWait--;
      if (retryWait <= 0) { state = retryState; }
      break;

    case 10:
      // Connected and exercise running. Write outputs every tick.
      output.con = 1;
      if (rawGlucose > 0) {
        var fresh = localAgeSeconds < AGE_STALE_SEC;
        var mmol  = !(trend & 8);
        output.bloodGlucoseExercise = (RECORD_ON && fresh && mmol) ? inUnit(rawGlucose, true) : undefined;
        output.bloodGlucoseMgdl     = (RECORD_ON && fresh && !mmol) ? rawGlucose : undefined;
        output.ageRate = Math.min(localAgeSeconds, 9998)
                       + 16384 * ((mmol ? Math.round(rateRaw * 10 / 18.01559) : rateRaw) + 128)
                       + (trend & 32 ? 4194304 : 0);
        output.glState = (trend & 7) + 8 * colorIndex(rawGlucose, localAgeSeconds)
                       + 32 * (packetError || (fresh ? 0 : 1)) + 256 * (trend >> 3 & 1)
                       + 512 * (mmol ? Math.round(rawGlucose * 10 / 18.01559) : rawGlucose)
                       + 524288 * (trend >> 6);
        if (fresh || localAgeSeconds < 600) { // alerts until 'signal lost', whatever the grey setting (a 3-min grey with a cloud source's 3-5 min lag would mute them)
          onFreshReading(fresh);
        } else {
          alertKind &= 16; // after a data gap, a glucose alert that still applies sounds again
        }
      } else {
        writeNoData(output);
        alertKind &= 48; lowFor = 0; // a 'no reading' packet (sensor gap), or reconnected with no packet yet: a glucose alert that still applies sounds again after it
      }
      break;

    // 97, 99: idle (97 after a disconnect); the next state is set by the BLE event handler.
  }
}

// ---------------------------------------------------------------------------
// Layout switching, UI template selection and post-workout summary
// ---------------------------------------------------------------------------
// A workout starts on Daily in a quiet sport (walking, yoga, ...) and on
// Sport otherwise; holding up for 1 s (event 1 from both templates; short
// presses keep their usual job) switches for the rest of the workout. The
// logic lives in ext2.js, loaded only for these rare calls.
function onEvent(input, output, eventId) {
  if (eventId != 1) return;
  loadExt(2);
  ext(1, input.sport, QUIET[4]);
  ext = undefined;
}

function getUserInterface(input, output) {
  graphTick = 18; // a new template gets Low / High (graph part 18) first
  loadExt(2);
  // The Editor's simulator (1.45) calls this without arguments: no input, so
  // it gets Sport (or the layout last switched to) instead of an exception.
  // try/catch, not 'input && input.sport': the build rewrites input.sport but
  // leaves a bare 'input', which does not exist in the built package (found
  // 2026-11-15 with sp-mem: ReferenceError, no template on the watch).
  var sport;
  try { sport = input.sport; } catch (e) {}
  var daily = ext(0, sport, QUIET[4]);
  ext = undefined;
  return { template: daily ? 'daily' : 'q' };
}

// The summary is built once, after the workout, by ext6.js.
function getSummaryOutputs(input, output) {
  if (!RECORD_ON || stats[0] == 0) return [];
  loadExt(6);
  var r = ext(stats, !(trend & 8), inUnit);
  ext = undefined;
  return r;
}
