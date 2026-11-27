# Glucose Trace bridge protocol — version 6

This document specifies how a phone app (a "bridge") sends glucose readings to the **Glucose Trace** SuuntoPlus watch app over Bluetooth Low Energy. Any app on any platform can act as a bridge if it implements this page. The watch app does not know or care which bridge it talks to.

Reference implementations:

| Side | File | Language |
|---|---|---|
| Bridge (sealing, messages) | [`BridgeSecurity.swift`](https://github.com/UnadulteredIdol/GlucoseTrace-bridge/blob/main/Glucose%20Trace/BridgeSecurity.swift) in GlucoseTrace-bridge (`PacketSealer`, `BridgeMessage`) | Swift |
| Watch (opening) | [`watch/ext4.js`](watch/ext4.js) | ES5 JavaScript |

The watch harness in [`tests/v5test`](tests/v5test) checks the watch against the bridge's own code and prints the test vectors in section 7.

## 1. Roles

- **Bridge = BLE peripheral (GATT server).** It advertises, holds the reading, and pushes it.
- **Watch = BLE central (GATT client).** It scans, connects, subscribes to notifications and reads periodically. It writes only one optional byte, when the workout is paused (section 5.1).

## 2. GATT layout

| Item | UUID |
|---|---|
| Primary service | `F17F3300-386E-46B5-A72A-C2FC31F7A639` |
| Characteristic (v6) | `7FF01101-9D5B-4569-950A-63A16B8B6B56` |

The characteristic must support **Notify** and **Read**, with no encryption or pairing requirement. It may also support **Write**, for the pause message (section 5.1); this is optional for bridges. Confidentiality comes from the packet itself (section 4), because SuuntoPlus apps cannot pair.

## 3. Advertising

- Advertise the service UUID in the 128-bit UUID list (complete or partial). The watch searches both lists.
- **Do not advertise a local name or anything else that identifies the device as glucose-related.** Anyone scanning nearby can see advertisements.
- **iOS limitation:** a backgrounded iOS app moves its service UUIDs to an Apple-only "overflow" area, which the watch cannot see. The watch can therefore only *find* an iOS bridge while the bridge app is in the foreground. An established connection survives backgrounding. iOS bridges should keep the screen awake until the watch has connected.

## 4. Packet (16 bytes)

All multi-byte integers are **little-endian**.

```
offset  size  field
0       4     nonce       uint32, unix time in seconds (UTC), strictly increasing
4       8     ciphertext  the 8-byte message (4.1), AES-CCM encrypted (4.2)
12      4     tag         AES-CCM authentication tag, 4 bytes (4.2)
```

### 4.1 Message (plaintext, 8 bytes)

Every packet carries one message. Read its 8 bytes as two little-endian 32-bit words, **p0** = bytes 0-3 and **p1** = bytes 4-7. Bits 0-2 of p0 are the message **type**. No field crosses from p0 into p1.

- Send reserved bits as 0; the watch ignores them.
- The watch ignores message types it does not know (it still counts their nonce, section 4.5). New types can be added without breaking older watches.

| Type | Message | Sent |
|---|---|---|
| 0 | Live reading | on every new CGM reading, and as the answer to a read |
| 1 | History (graph backfill) | after the watch subscribes |
| 2 | Status | when it changes, and after the live reading on every new subscription |
| 3-7 | reserved | |

#### Type 0: Live

```
word  bits   field
p0    0-2    type = 0
p0    3-12   glucose, mg/dL 0-1023 (130 = 7.2 mmol/L); 0 = no reading
p0    13-15  trend 0-7 (table below)
p0    16     display unit: 0 = mmol/L, 1 = mg/dL
p0    17     AID alert (below)
p0    18-25  rate, int8, mg/dL per 5 minutes, clamped to -128..127
p0    26-31  reserved
p1    0-7    age, minutes since the CGM reading, capped at 255
p1    8-14   COB, grams 0-126 (capped); 127 = unknown
p1    15-21  loop age, minutes 0-126 (capped); 127 = unknown
p1    22-31  IOB x 10 + 512, so -51.2 ... +51.0 U at 0.1 U (capped); 1023 = unknown
```

| Trend | Nightscout `direction` |
|---|---|
| 0 | unknown / NOT COMPUTABLE / RATE OUT OF RANGE |
| 1 | DoubleUp |
| 2 | SingleUp |
| 3 | FortyFiveUp |
| 4 | Flat |
| 5 | FortyFiveDown |
| 6 | SingleDown |
| 7 | DoubleDown |

Rules for bridges:

- **No reading available:** send glucose 0, trend 0, age 255, rate 0. The watch shows "no data". The unit bit and the pump fields are still sent.
- **No AID system** (MDI, or nothing uploading device status): send IOB, COB and loop age as unknown. The watch then hides its pump line.
- **IOB** comes from Nightscout `devicestatus` → `openaps.iob.iob` (an object from Trio, an array from oref0 rigs). Send unknown when its `time` is more than 30 minutes old. In open loop Trio uploads no `openaps.iob`; then use `IOB` of the newer of `openaps.suggested` and `openaps.enacted` if under 30 minutes old.
- **COB** comes from the newer of `openaps.suggested` and `openaps.enacted` → `COB` (grams). Send unknown when that loop result is more than 30 minutes old or has no COB.
- **IOB / COB:** preferably as the data source shows them (Nightscout bridges: `iob.iob` and `cob.cob` from the same `/api/v2/properties` request). Values with `source` "Care Portal" come from logged treatments: a bridge may offer a "CGM only logging" setting that sends them as unknown, so users who log nothing don't see "IOB 0.0U". A bridge may also send IOB 0 as unknown when no bolus was ever logged (the reference bridge leaves this to its CGM only logging setting). The watch shows COB 0 as *0 g*; send unknown to hide it.
- **AID alert:** set while the AID app has an open, unacknowledged pump or CGM alert at Critical or Time-Sensitive level (occlusion, pump or pod fault, reservoir or battery empty or low, delivery uncertain, sensor failure, a failed bolus, ...). Not for glucose alerts or not-looping: the watch raises its own glucose alerts and shows the loop age. Clear it once the alert is acknowledged on the phone. It may be set with or without a glucose reading (a sensor failure has none). The watch shows *AID alert* in red instead of the IOB/COB/loop line and buzzes once when it is set; the details stay on the phone. A bridge that only knows Nightscout may set it from what Nightscout reports (for example the pump suspended or the reservoir at 0), or leave it 0.
- **Loop age** is measured from the last change the pump confirmed: `openaps.enacted.timestamp` of the newest device status that has an `enacted` not marked `received: false` (oref0 spells it `recieved`). A suggestion alone does not count: the AID app keeps suggesting while the pump is out of reach, and the age must show that nothing reached it. Open loop enacts nothing, so it sends unknown and the watch leaves the loop part out. Also send unknown once the last confirmed change is more than 6 hours old: the AID app has stopped uploading, and a permanent red loop age is noise. The watch shows 126 minutes as *2h+*.
- **Age is computed when the packet is built**, not when the reading was fetched. Every notification and every read response must be sealed fresh.
- **Rate:** preferably the delta the data source itself shows, so the watch agrees with it (Nightscout bridges: `/api/v2/properties/delta` → `delta.mgdl`, the difference of 5-minute bucket means; for mmol/L users `delta.scaled` × 18.01559, because Nightscout subtracts the rounded mmol/L means, and every 0.1 step survives the watch's conversion; check `delta.times.recent` against the reading); otherwise the change over the last ~5 minutes, scaled to 5 minutes. A longer window lags the CGM's arrow at turns. Send 0 once the reading is older than 15 minutes.
- **Send glucose in mg/dL exactly as the CGM or Nightscout gives it**, without converting or rounding, capped at 1023. mg/dL is what Nightscout, Trio, Loop, xDrip+ and AAPS store internally. The watch converts and rounds once, for display only.
- **Unit bit:** the unit the phone app displays, so the watch shows the same unit as the phone. Nightscout bridges read it from `/api/v1/status.json` → `settings.units` (`"mg/dl"` or `"mmol"`). AID apps use their own units setting.

#### Type 1: History

```
word  bits   field
p0    0-2    type = 1
p0    3-10   offset: the first reading is in block floor(nonce / 300) - offset
p0    11-20  reading in that block, mg/dL; 0 = none
p0    21-30  reading one block earlier
p0    31     reserved
p1    0-9    reading two blocks earlier
p1    10-19  reading three blocks earlier
p1    20-29  reading four blocks earlier
p1    30-31  reserved
```

A block is a 5-minute slot of unix time: block = floor(unix time / 300).

- **What to send:** when the watch subscribes (connects or reconnects), a bridge may send older readings to fill the watch's 3-hour graph: the newest reading of each block the watch's graph holds (the current block and the 35 before it, 36 in all), leaving out the live reading. The watch ignores blocks outside that window. Pack five consecutive blocks per packet, newest first, so a full graph takes 8 packets. A block without a reading is 0. The offset is counted from the packet's own nonce, so compute it when sealing.
- **Pacing:** the live reading goes first, as a notification, then the status (type 2), then the first history packet as a notification. Every further history packet is the answer to a read. The watch reads again 1-2 s after each history packet, so the backfill takes about 16 s and stops by itself when a read returns the live reading. Never send the history as a burst of notifications: 36 at once (v4, one reading each) overran the watch's Bluetooth (the phone link and a heart-rate belt dropped, most readings were lost).
- **On the watch:** a history reading only fills an empty graph block. The live display, alerts and pump line are not affected.

#### Type 2: Status

```
word  bits   field
p0    0-2    type = 2
p0    3-6    code (table below)
p0    7-8    source: 0 Nightscout, 1 LibreLinkUp, 2 Dexcom Share, 3 other
rest         reserved
```

| Code | Meaning | Watch shows |
|---|---|---|
| 0 | all fine | the normal IOB/COB/loop line |
| 1 | the phone has no internet | No internet |
| 2 | the data source is unreachable or returns errors | Source down |
| 3 | the data source refused the login or token (fix it on the phone) | Login failed |
| 4 | no new reading for 10 minutes (CGM or AID app not uploading) | No new data |
| 5 | the newest reading is over 3 hours old (sensor ended, or not sharing) | No sensor |
| 6 | the bridge was stopped on the phone | Bridge off |
| 7-15 | reserved | the normal line |

- **When to send:** whenever the code changes, and right after the live reading on every new subscription, also when it is 0 (the watch may still show an old code).
- **Recommended rule:** send 3 (login failed) at once, as only the user can fix it. Otherwise send 0 while the newest reading is under 10 minutes old, so one failed fetch doesn't flash a message. After that, send why: 1-3 if the last fetch failed, otherwise 5 when the reading is over 3 hours old, else 4.
- **Bridge off** is a diagnostic: send it just before the bridge stops serving the watch. It can be lost; the watch shows *No phone* on its own 2 minutes later.
- **On the watch:** the text replaces the IOB/COB/loop line, in orange; an AID alert takes priority. *Login failed* buzzes once (if the watch's alerts are on), because only the phone can fix it. A code stays until the next status message or a disconnect; bridges send it again on every new subscription (above).

#### Types 3-7: reserved

For later messages, such as pump extras (reservoir, pump battery, temp basal), a prediction, or sensor and phone status. A watch that does not know a type ignores it.

### 4.2 Cipher: AES-CCM

The message is sealed with **AES-CCM** as defined in RFC 3610 and NIST SP 800-38C:

| Parameter | Value |
|---|---|
| Block cipher | AES-128 (FIPS-197). The key is the 16 key bytes (section 6) in the order shown to the user |
| Tag length `M` | 4 bytes |
| Length field `L` | 2 bytes |
| CCM nonce | 13 bytes: the packet's 4 nonce bytes (little-endian unix time, as sent), then 9 zero bytes. Only the first 4 are sent |
| Associated data | none |
| Plaintext | the 8-byte message (4.1) |

Any CCM implementation with these parameters gives the packet: `nonce (4 bytes) || ciphertext (8) || tag (4)`. Spelled out, with `E` = AES-128 encryption of one 16-byte block and `N` = the 13-byte CCM nonce:

```
B0 = 09 || N || 00 08              // flags: M = 4, L = 2, no associated data; message length 8
X1 = E(B0)
T  = first 4 bytes of E(X1 XOR (message || 8 zero bytes))
A0 = 01 || N || 00 00              // counter blocks: flags L - 1 = 1, counter 0 and 1
A1 = 01 || N || 00 01
ciphertext = message XOR first 8 bytes of E(A1)
tag        = T XOR first 4 bytes of E(A0)
```

The watch decodes with the same four AES encryptions and rejects the packet unless the tag matches. Only AES encryption is needed on either side, never decryption.

### 4.5 Nonce

- `nonce = max(current unix time in seconds, previous nonce + 1)`: strictly increasing even when two packets are built in the same second.
- A nonce must never repeat under the same key. Reusing one exposes the XOR of two messages.
- A saved nonce can be ahead of the clock after the phone's clock is set back. Counting on from it keeps nonces unique, but the watch rejects packets more than 10 minutes ahead of its own clock. The reference bridge counts on while it is at most 8 minutes ahead, and otherwise restarts at the current time, which can repeat nonces from that window. After setting the phone's clock back by more than 8 minutes, make a new key to rule that out.

## 5. Watch behaviour

Units:

- The watch shows glucose and rate in the unit of the latest packet's unit bit: whole mg/dL, or mmol/L to one decimal (mg/dL ÷ 18.01559, rounded to the nearest 0.1).
- All internal values are in mg/dL, whatever the display unit.
- The **Low** and **High** settings take either unit: a value below 30 is read as mmol/L, otherwise mg/dL. A reading counts as low or high by the value the user would see in that threshold's unit, so a reading shown as 5.0 is never "below 5.0".
- The glucose curve in the post-workout analysis is logged as either *Blood glucose (mmol/L)* (one decimal) or *Blood glucose (mg/dL)* (whole numbers), in the display unit; the summary uses the same unit.

Packet checks:

The watch opens a packet only if **all** of these hold, in this order:

1. The key setting holds exactly 32 hex digits. Spaces and other non-hex characters are ignored; case does not matter. Otherwise it shows **"Set key"**.
2. The packet is exactly 16 bytes and the tag matches. Otherwise it shows **"Key/phone?"**: the key doesn't match, or the watch connected to another bridge nearby (it filters on the service UUID only, so it can't tell them apart).
3. `nonce > last accepted nonce` and `|nonce - watch time| <= 600 s`. Otherwise it shows **"Clock error"**. This blocks replays and needs the phone and watch clocks within 10 minutes of each other. The nonce is UTC, so time zones and travel do not matter.

A rejected packet never replaces the last good reading.

Timing:

- The watch subscribes to notifications and **reads the characteristic only after 90 s without a notification**, to re-sync the age. Bridges must notify whenever a new CGM reading arrives; there is no need to notify more often. With 1-minute sensors the watch then rarely reads at all.
- From 4.5 min after the current reading was taken until the next one arrives (and the reading is under 10 min old), the watch reads **every 20 s** instead. A bridge whose timers stop in the background (iOS) can fetch from its data source when a read comes in, and notify the new reading when it has it; the watch then has it within about 45 s of the sensor taking it, if the data source has it on time.
- During a workout the watch buzzes once when the newest reading is 10 minutes old, and once when readings return. In quiet sports (yoga, walking, ...) it instead buzzes again every 10 minutes while no reading arrives, and stays silent when readings return.
- During a workout the watch buzzes *No phone* once when nothing has come from the bridge for 2 minutes, quiet sports included. If the last reading was low or falling fast (by the alert limits in use), it repeats that buzz every 2 minutes until a packet arrives, as it cannot see a low develop meanwhile.
- The watch shows the packet's age field plus the packet's own delay (watch time − nonce, when positive), so a packet that arrives late never looks fresh. Between packets it counts the age up locally, once per second.
- The watch reconnects by itself after a disconnect, re-enabling notifications without re-registering.

### 5.1 Pause message (watch to bridge)

- When the workout is paused, the watch writes the single byte `01` to the characteristic.
- It is **not sealed** and carries no data. It is a hint only.
- On a Suunto watch a workout must be paused before it can be ended, and the app is unloaded a moment later. A bridge may use the message to stay quiet about a disconnect that follows within 5 minutes, since the workout most likely just ended.
- A bridge must not rely on it: the watch sends it once, and an old watch never sends it. A bridge must ignore any other value.
- A bridge without Write loses nothing. The watch's write then fails and is only logged.

## 6. Key

- 16 random bytes from a cryptographically secure generator, created by the bridge.
- Shown to the user as 32 uppercase hex digits in groups of four: `0123 4567 89AB CDEF 0123 4567 89AB CDEF` (this example is not a real key).
- On the watch it lives in the app setting **Bridge key** (`settings.bridgeKey`):
  - **Builds sideloaded from the SuuntoPlus Editor** read settings only from the bundled `data.json`. Edits in the Suunto mobile app do not reach them.
  - **Store installs** read it from the Suunto app's settings screen.
- Store the key in the platform's secure storage (iOS Keychain, Android Keystore-backed storage), device-only and not in cloud backups.
- Regenerating the key immediately invalidates the watch until the new key is entered there.

## 7. Test vectors

### 7.1 AES-128 core (FIPS-197, Appendix C.1)

```
key        000102030405060708090A0B0C0D0E0F
plaintext  00112233445566778899AABBCCDDEEFF
cipher     69C4E0D86A7B0430D8CDB78070B4C55A
```

### 7.2 Sealed packets

Key bytes `00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F` (hex string `000102030405060708090A0B0C0D0E0F`).

| Message (hex) | Meaning | Nonce | Packet (hex) |
|---|---|---|---|
| `10 84 C8 03 03 98 81 83` | Live: 130 mg/dL (7.2 mmol/L), Flat, phone in mmol/L, rate -14 mg/dL, 3 min, COB 24 g, looped 3 min ago, IOB 1.35 -> 1.4 U | 1792000000 | `00 C0 CF 6A 33 F5 E3 89 FF 77 64 90 02 4E 96 80` |
| `28 C2 95 03 0C 7F 06 7F` | Live: 69 mg/dL, SingleDown, phone in mg/dL, rate -27 mg/dL, 12 min, COB unknown, 12 min, IOB -0.42 -> -0.4 U | 1792000001 | `01 C0 CF 6A 72 8D B0 F6 6D 67 57 B0 5E 1C BA 42` |
| `00 00 00 00 FF FF FF FF` | Live: no data, no AID, phone in mmol/L | 1792000002 | `02 C0 CF 6A 46 36 27 EC 2B F3 CD 87 14 05 A6 C6` |
| `31 B0 84 12 00 34 B2 08` | History: 150, 148, none, 141, 139 mg/dL in blocks 6-10 before the nonce's | 1792000003 | `03 C0 CF 6A E2 AC A3 A0 EA 14 7E B4 32 F6 47 C6` |
| `9A 00 00 00 00 00 00 00` | Status: login failed, LibreLinkUp | 1792000004 | `04 C0 CF 6A A7 67 CC 00 51 8D 16 C6 34 5C 92 D1` |

These were generated by the Swift reference, checked against an independent AES-CCM implementation (Node.js / OpenSSL, `aes-128-ccm` with a 4-byte tag), and accepted by the watch reference. Flipping any single bit of a packet must make the watch reject it.

## 8. Security notes

- **Protects against:** nearby devices reading glucose over the air, spoofed or tampered readings, and replayed old packets.
- **Does not protect against:**
  - Anyone holding the key. With store installs the key passes through Suunto's settings sync.
  - Traffic analysis: an observer can see that *some* device notifies roughly every 5 minutes.
  - Delay within the 10-minute clock window: a device that relays packets can hold them back for up to 10 minutes, and after the watch app reloads it can replay packets from the last 10 minutes. The watch adds a packet's delay to the age it shows, so a held-back reading shows as old, not fresh.
  - Another bridge nearby: the watch connects to the first phone it finds that advertises the service UUID, and it cannot drop that phone to try another. With two users close together, a watch may connect to the other person's phone. It then shows *Key/phone?* and gets no data until the workout is started again away from that phone.
- The pause byte (section 5.1) is not authenticated: a nearby device that connects could send it. The worst case is one missing "watch disconnected" notice on the phone.
- The tag is 32 bits, to fit the 16-byte packet. Forging a packet without the key means guessing it: about 2^31 tries on average, each one a separate BLE packet, which is years at BLE speeds. A wrong guess never changes the reading; while such packets keep arriving the watch shows *Key/phone?* and counts them as contact with the phone. Nothing doses insulin from this data; a link that controls dosing would need a longer tag.
- AES-CCM is a standard authenticated-encryption mode (RFC 3610, NIST SP 800-38C). Version 5 used XTEA, which no standards body has adopted; version 6 moved to AES so the iPhone bridge uses a standard algorithm only. If a future version changes the cipher, change the characteristic UUID so old and new peers do not talk past each other.

## 9. Versioning

This is protocol version 6. Any incompatible change (packet layout, cipher, UUIDs) gets a new characteristic or service UUID, so a watch and bridge on different versions fail to connect instead of misreading data.

| Version | Characteristic | Change |
|---|---|---|
| 1 | `4DEC23BA-6021-4CCE-A4F8-E7EFC2E01CA9` | 5-byte reading, 13-byte packet |
| 2 | `2670495C-EC30-4317-BF55-886E6B738BB1` | adds IOB and loop age: 8-byte reading, 16-byte packet |
| 3 | `BA183373-72AD-42D2-AF2A-7B21BCA2CB1C` | glucose and rate in mg/dL, display-unit bit; same packet size |
| 4 | `56CF4FA9-3923-40CB-9BA7-A7FFC2F948CB` | glucose, trend and unit share bytes 0-1; byte 2 carries COB; same packet size |
| 5 | `9EF12279-A492-49BF-B7F2-5371E9EAF2CB` | message types: live (with IOB, COB, loop), history with five readings per packet, status; same packet size |
| 6 | `7FF01101-9D5B-4569-950A-63A16B8B6B56` | cipher AES-CCM (AES-128, 4-byte tag) instead of XTEA; same packet layout, messages, key and nonce |

Version 5 gained the optional pause write (section 5.1) on 2026-11-12. The characteristic and packet stay the same, and it is compatible both ways: an older bridge or watch simply does without it.
