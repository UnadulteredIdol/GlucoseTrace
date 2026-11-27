// ---------------------------------------------------------------------------
// Glucose Trace -- ext4.js
// Packet decoder for sealed 16-byte packets from the bridge (protocol v6).
// Must match BridgeSecurity.swift (PacketSealer, BridgeMessage) and PROTOCOL.md.
//
//   Byte 0-3   : nonce uint32 LE = unix seconds, strictly increasing
//   Byte 4-11  : 8-byte message, AES-CCM ciphertext
//   Byte 12-15 : AES-CCM tag, 4 bytes
//
// AES-CCM (RFC 3610, NIST SP 800-38C) with AES-128, the 128-bit key from the
// "Bridge key" setting (ext5.js gives it as 4 little-endian words, 0 = no
// valid key), tag length M = 4, length field L = 2, no associated data. The
// 13-byte CCM nonce is the packet's 4 nonce bytes followed by 9 zero bytes
// (not sent). Four AES encryptions per packet, encrypt direction only:
//   A1 = 01 N 00 01  keystream for the message
//   B0 = 09 N 00 08  start of the CBC-MAC, then E(E(B0) ^ message || 0^8)
//   A0 = 01 N 00 00  masks the tag
//
// Memory: the S-box, round keys and AES state share one Uint8Array (a plain
// 256-entry array would cost about 2 KB), the S-box built once when the
// decoder is loaded, the round keys when the key object changes. The decoder
// is the only function and is created once (AES runs inline in it): a
// function created per packet piled up as garbage until the watch unloaded
// the app (Zapp:relMemCb, 2026-10-21).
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
  var g = [0, 0, 0, 0];             // CBC-MAC tag before masking, reused
  // One byte table: S-box at 0, AES-128 round keys at 256 (176 bytes), state
  // at 432, scratch at 448. One Uint8Array costs less than four.
  var T = new Uint8Array(464);
  var kk = 0;                       // key object the round keys came from
  var a = 1, q = 1, x;

  // S-box from the multiplicative inverse in GF(2^8): a runs over the powers
  // of 3, q over the powers of 1/3, so q = 1/a.
  do {
    a = (a ^ (a << 1) ^ (a & 128 ? 27 : 0)) & 255;
    q ^= q << 1; q ^= q << 2; q ^= q << 4; q &= 255;
    if (q & 128) q ^= 9;
    x = q ^ (q << 1 | q >>> 7) ^ (q << 2 | q >>> 6) ^ (q << 3 | q >>> 5) ^ (q << 4 | q >>> 4);
    T[a] = x ^ 99;
  } while (a != 1);
  T[0] = 99;

  return function(data, k, now, lastNonce) {
    var i, j, c, b, r, e, a0, a1, a2, a3, v0, v1, nonce;

    if (!k) return -1;

    if (data.length != 16) return -2;
    nonce = (data[0] | (data[1] << 8) | (data[2] << 16) | (data[3] << 24)) >>> 0;

    // Round keys at T[256..431], once per key (ext5.js gives the same array
    // for a whole load). c = round constant.
    if (k !== kk) {
      for (i = 0; i < 16; i++) T[256 + i] = k[i >> 2] >>> ((i & 3) * 8);
      for (i = 272, c = 1; i < 432; i += 4) {
        if (i & 15) { for (j = 0; j < 4; j++) T[i + j] = T[i - 16 + j] ^ T[i - 4 + j]; }
        else {
          T[i]     = T[i - 16] ^ T[T[i - 3]] ^ c;
          T[i + 1] = T[i - 15] ^ T[T[i - 2]];
          T[i + 2] = T[i - 14] ^ T[T[i - 1]];
          T[i + 3] = T[i - 13] ^ T[T[i - 4]];
          c = (c << 1 ^ (c & 128 ? 27 : 0)) & 255;
        }
      }
      kk = k;
    }

    // Four AES blocks in the state T[432..447]: b 0 = A1 (keystream), b 1 =
    // B0, b 2 = E(B0) ^ message (tag before masking), b 3 = A0 (tag mask).
    for (b = 0; b < 4; b++) {
      if (b == 2) { for (i = 0; i < 8; i++) T[432 + i] ^= p[i]; }
      else {
        if (b == 3) { for (i = 0; i < 4; i++) g[i] = T[432 + i]; }
        for (i = 0; i < 16; i++) T[432 + i] = i > 4 ? 0 : i ? data[i - 1] : (b == 1 ? 9 : 1);
        T[447] = b == 0 ? 1 : b == 1 ? 8 : 0;
      }
      // AES-128 encryption of the state (FIPS-197, byte-oriented).
      for (i = 0; i < 16; i++) T[432 + i] ^= T[256 + i];
      for (r = 16; r < 176; r += 16) {
        // SubBytes and ShiftRows into the scratch: byte i = row (i & 3) + 4 * column.
        for (i = 0; i < 16; i++) T[448 + i] = T[T[432 + ((i + 4 * (i & 3)) & 15)]];
        for (j = 448; j < 464; j += 4) {
          if (r < 160) { // MixColumns, all rounds but the last
            a0 = T[j]; a1 = T[j + 1]; a2 = T[j + 2]; a3 = T[j + 3];
            e = a0 ^ a1 ^ a2 ^ a3;
            i = a0 ^ a1; T[j]     = a0 ^ e ^ (i << 1) ^ (i & 128 ? 27 : 0);
            i = a1 ^ a2; T[j + 1] = a1 ^ e ^ (i << 1) ^ (i & 128 ? 27 : 0);
            i = a2 ^ a3; T[j + 2] = a2 ^ e ^ (i << 1) ^ (i & 128 ? 27 : 0);
            i = a3 ^ a0; T[j + 3] = a3 ^ e ^ (i << 1) ^ (i & 128 ? 27 : 0);
          }
          for (i = j; i < j + 4; i++) T[i - 16] = T[i] ^ T[i + r - 192]; // state = scratch ^ round key
        }
      }
      if (b == 0) { for (i = 0; i < 8; i++) p[i] = data[4 + i] ^ T[432 + i]; }
    }
    for (i = 0; i < 4; i++) { if ((g[i] ^ T[432 + i]) != data[12 + i]) return -2; }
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
