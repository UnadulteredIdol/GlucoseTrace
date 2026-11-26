// ---------------------------------------------------------------------------
// Glucose Trace -- ext3.js
// Test mode (TEST_MODE = 1 in main.js): a stand-in for the packet decoder
// (ext4.js) with the same interface (its live form), so main.js treats test readings like
// real ones. Each call gives the next simulated reading, numbered n from 1:
// row n of the table, with nonce n (main.js uses it as the graph block);
// every second pass adds 8 to the trend (the phone shows mg/dL), so the
// simulator shows both units.
//
// Loaded from main.js via loadExt(3) in place of ext4.js and kept, like the
// decoder; main.js asks for a reading every 11 s. Keeping the table here
// keeps it out of the shipped main.js.
//
// Each row: [glucose mg/dL, trend 0-7, age minutes, rate mg/dL per 5 min,
// 32 for an AID alert (optional)],
// or a decoder error code instead: -1 no key, -2 wrong key, -3 clock off.
// Glucose 0 = no data (the gray placeholder); age 7 min = stale; 280 and 36
// are off the graph's scale (triangles at its edges).
// ---------------------------------------------------------------------------
function() {
  var n = 0;
  var rows = [
    [130, 4, 0,   2],
    [133, 3, 0,   5],
    [135, 2, 0,   9],
    [198, 1, 0,  -4],
    [280, 1, 0,  12],
    [68,  6, 0, -18],
    [81,  5, 0,  -9],
    [99,  4, 7,   0],
    [150, 4, 0,   1, 32],
    [0,   0, 0,   0],
    [62,  7, 0, -30],
    [36,  7, 0, -20],
    -1,
    -2,
    -3
  ];
  return function() {
    var r = rows[++n % rows.length];
    if (typeof r === 'number') return r;
    // IOB 1.4 U, looped 3 min ago, COB 24 g (pumpState layout, as ext4.js)
    return [r[0], r[1] + (r[4] || 0) + (Math.floor(n / rows.length) % 2 ? 8 : 0), r[2], r[3], n, 526 * 16384 + 128 * (r[2] + 3) + 24];
  };
}
