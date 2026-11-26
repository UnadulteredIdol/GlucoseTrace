// ---------------------------------------------------------------------------
// Glucose Trace -- ext4.js
// Packet decoder for sealed 16-byte packets from the bridge (protocol v5).
// Must match BridgeSecurity.swift (PacketSealer, BridgeMessage) and PROTOCOL.md.
//
//   Byte 0-3   : nonce uint32 LE = unix seconds, strictly increasing
//   Byte 4-11  : 8-byte message, XOR-encrypted with E(nonce, 0)
//   Byte 12-15 : tag = first word of E(E(nonce, 0xFFFFFFFF) ^ message)
//
// E is XTEA with the 128-bit key from the "Bridge key" setting, which
// ext5.js turns into 4 words once, in onLoad (0 = no valid key).
//
// Loaded once via loadExt(4) and called with no arguments; returns the
// decoder function, which main.js keeps for the whole workout. Loading it
// per packet created functions each time, and a function created inside
// another forms a reference cycle with its scope that only the occasional
// mark-and-sweep frees; that garbage piled up until the watch unloaded the
// app (Zapp:relMemCb, 2026-10-21). The decoder is one function with the
// three XTEA blocks in a loop: every function costs a few hundred bytes of
// the ~28 KB heap.
//
// The message type (bits 0-2) decides what the decoder returns; r[4] is
// always the nonce:
//   0 live     [glucose mg/dL, flags (trend 0-7 + 8 if the phone shows mg/dL
//              + 32 for an AID alert), ageMin, rate mg/dL per 5 min, nonce,
//              pump = (IOB x10 + 512) * 16384 + 128 * loop + COB, as sent
//              (1023 / 127 / 127 unknown): main.js's pumpState as is]
//   1 history  [block of the first reading, 16, 0, 0, nonce, h]: h holds the
//              readings (mg/dL, 0 = none) of that block and the four before
//              it; the array is reused, so it is read at once
//   2 status   [code 0-15, 64, source 0-3, 0, nonce]
//   3-7        [0, 128, 0, 0, nonce]: a type this watch doesn't know, ignored
// or an error code:
//   -1 no/invalid key   -2 wrong key or tampered   -3 replayed / clock off
// ---------------------------------------------------------------------------
function() {
  var p = [0, 0, 0, 0, 0, 0, 0, 0]; // decrypted message, reused
  var h = [0, 0, 0, 0, 0];          // history readings, reused

  return function(data, k, now, lastNonce) {
    var i, c, b, r, s, v0, v1, x0, x1, nonce;

    if (!k) return -1;

    if (data.length != 16) return -2;
    nonce = (data[0] | (data[1] << 8) | (data[2] << 16) | (data[3] << 24)) >>> 0;

    // Three XTEA blocks: b 0 = keystream E(nonce, 0), b 1 = MAC start
    // E(nonce, 0xFFFFFFFF), b 2 = tag E(MAC start ^ message).
    for (b = 0; b < 3; b++) {
      if (b < 2) { v0 = nonce; v1 = b ? 0xFFFFFFFF : 0; }
      else {
        v0 = (x0 ^ (p[0] | (p[1] << 8) | (p[2] << 16) | (p[3] << 24))) >>> 0;
        v1 = (x1 ^ (p[4] | (p[5] << 8) | (p[6] << 16) | (p[7] << 24))) >>> 0;
      }
      for (s = 0, r = 0; r < 32; r++) {
        v0 = (v0 + ((((v1 << 4) ^ (v1 >>> 5)) + v1) ^ (s + k[s & 3]))) >>> 0;
        s = (s + 0x9E3779B9) >>> 0;
        v1 = (v1 + ((((v0 << 4) ^ (v0 >>> 5)) + v0) ^ (s + k[(s >>> 11) & 3]))) >>> 0;
      }
      if (b == 0) {
        for (i = 0; i < 8; i++) { p[i] = data[4+i] ^ (((i < 4 ? v0 : v1) >>> ((i & 3) * 8)) & 255); }
      } else if (b == 1) { x0 = v0; x1 = v1; }
    }
    if (v0 !== ((data[12] | (data[13] << 8) | (data[14] << 16) | (data[15] << 24)) >>> 0)) return -2;
    if (!(now > 0) || nonce <= lastNonce || nonce > now + 600 || nonce < now - 600) return -3;

    // The message as two words, p0 = bytes 0-3 and p1 = bytes 4-7 (v0, v1).
    v0 = (p[0] | (p[1] << 8) | (p[2] << 16) | (p[3] << 24)) >>> 0;
    v1 = (p[4] | (p[5] << 8) | (p[6] << 16) | (p[7] << 24)) >>> 0;
    b = v0 & 7;
    if (b == 1) { // history: offset (p0 bits 3-10), then five 10-bit readings
      h[0] = v0 >>> 11 & 1023; h[1] = v0 >>> 21 & 1023;
      h[2] = v1 & 1023; h[3] = v1 >>> 10 & 1023; h[4] = v1 >>> 20 & 1023;
      return [Math.floor(nonce / 300) - (v0 >>> 3 & 255), 16, 0, 0, nonce, h];
    }
    if (b) return b == 2 ? [v0 >>> 3 & 15, 64, v0 >>> 7 & 3, 0, nonce] : [0, 128, 0, 0, nonce];
    // Live: p0 glucose (bits 3-12), trend (13-15), unit (16), AID alert (17),
    // rate (18-25); p1 age (0-7), then COB (8-14), loop (15-21) and
    // IOB x10 + 512 (22-31), which is pumpState's layout.
    c = v0 >>> 18 & 255;
    return [v0 >>> 3 & 1023,
            (v0 >>> 13 & 15) | (v0 >>> 12 & 32),
            v1 & 255,
            c > 127 ? c - 256 : c,
            nonce,
            v1 >>> 8];
  };
}
