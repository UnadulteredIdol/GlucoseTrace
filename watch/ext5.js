// ---------------------------------------------------------------------------
// Glucose Trace -- ext5.js
// Reads the settings once, in onLoad, and returns them to main.js:
//   [low, high, stale age in s, alerts on, record on, bridge key, quiet,
//    [alert low, alert high, repeat-low s, Low/High for the graph]]
// The bridge key comes back as 4 32-bit words for the decoder (ext4.js), or
// 0 when it isn't 32 hex digits (spaces and case ignored); quiet is
// [quiet low, quiet high, quiet falling-fast-below, 0, quiet sport IDs].
// Quiet sports (Suunto activity IDs): 10 yoga/pilates, 12 walking,
// 79 stretching, 98 hunting, 102 pilates, 103 yoga, 112 meditation; they get
// the quiet alerts and start on the Daily layout. Alert low defaults to
// 5.0 (an early warning during exercise), Alert high to High. A Low above High (normal, alert or quiet) is taken as the two typed the wrong way round and
// swapped; an empty setting gets its default. Low/High for the graph is
// graph part 18 minus the 18 (see main.js Outputs): 32 * Low + 16384 * High
// in mg/dL. Also clears a layout chosen by holding up (see ext2.js), so each
// workout starts on its sport's layout.
//
// Loaded from main.js via loadExt(5), then freed: none of this code needs to
// stay in memory during the workout. Values arrive as strings (data.json and
// the Suunto app store them that way), hence + and the 'true' check.
// ---------------------------------------------------------------------------
function() {
  var s = null, nib = [], n = 0, i, c, key = 0;
  try { s = localStorage.getObject('settings'); } catch (e) { s = null; }
  s = s || {};
  var num  = function(v, d) { v = +v; return v > 0 ? v : d; };
  var flag = function(v, d) { return (v === undefined || v === null || v === '') ? d : (v === true || v === 'true'); };
  var pair = function(lo, hi) { return (lo < 30 ? lo * 18.016 : lo) > (hi < 30 ? hi * 18.016 : hi) ? [hi, lo] : [lo, hi]; };
  var t = pair(num(s.low || s.lowMmol, 3.9), num(s.high || s.highMmol, 10.0));
  var q = pair(num(s.quietLow, 3.9), num(s.quietHigh, 13.9));
  var a = pair(num(s.alertLow, 5.0), num(s.alertHigh, t[1]));
  // Repeat low alert, minutes: 0 = off, empty = 15.
  var mg = function(v) { return Math.min(511, Math.round(v < 30 ? v * 18.01559 : v)); };
  a[3] = 32 * mg(t[0]) + 16384 * mg(t[1]);
  try { localStorage.setItem('layout', ''); } catch (e) {}
  a[2] = (s.repeatLow === undefined || s.repeatLow === null || s.repeatLow === '' || !(+s.repeatLow >= 0) ? 15 : +s.repeatLow) * 60;

  // Bridge key: 32 hex digits -> 4 little-endian words, as the bridge's
  // PacketSealer.keyWords does.
  s.bridgeKey = s.bridgeKey ? '' + s.bridgeKey : '';
  for (i = 0; i < s.bridgeKey.length; i++) {
    c = s.bridgeKey.charCodeAt(i);
    if (c >= 48 && c <= 57) { nib[n++] = c - 48; }
    else if (c >= 97 && c <= 102) { nib[n++] = c - 87; }
    else if (c >= 65 && c <= 70) { nib[n++] = c - 55; }
  }
  if (n == 32) {
    key = [];
    for (i = 0; i < 4; i++) {
      key[i] = ((nib[8*i] << 4 | nib[8*i+1]) | (nib[8*i+2] << 4 | nib[8*i+3]) << 8 |
                (nib[8*i+4] << 4 | nib[8*i+5]) << 16 | (nib[8*i+6] << 4 | nib[8*i+7]) << 24) >>> 0;
    }
  }

  // Thresholds in either unit, see inUnit in main.js. lowMmol / highMmol:
  // older setting names, still read.
  systemEvent('NSG lim ' + t[0] + ' ' + t[1] + ' ' + a[0] + ' ' + a[1] + ' r' + a[2] / 60); // the settings in use
  return [t[0],
          t[1],
          num(s.staleMin, 6) * 60, // older readings turn gray
          flag(s.alerts, true),
          flag(s.record, false), // off unless chosen: workouts sync on to Suunto, Strava, ...
          key,
          [q[0], q[1], num(s.quietFastBelow, 6.5), 0, ' 10 12 79 98 102 103 112 '],
          a];
}
