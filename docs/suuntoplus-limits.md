# SuuntoPlus limits we ran into

Limits and errors found while building Glucose Trace, a CGM glucose app that gets its readings from an iPhone bridge over Bluetooth. Tested on a Suunto Race S with SuuntoPlus Editor 1.42 to 1.45, October and November 2026. Most of this is observed behaviour, not documented, so treat the numbers as estimates and corrections as welcome (open an issue).

Memory figures come from the `sp-mem` tool in [suuntoplus-agentic-dev-env](https://github.com/aabbeell/suuntoplus-agentic-dev-env), which runs an app in the watch's own JavaScript engine.

## Memory
- The usable heap for an app isn't documented. On a Race S our app runs with peaks of about 28 KB (sp-mem estimate), and switching layouts briefly reaches about 35 KB without trouble, so the real limit lies above that. Fragmentation is the more likely failure: see the next point.
- A large compiled function is a risk. Our measuring tool put the largest block the watch can place in one piece at about 4.1 KB. We split our main function from 3.9 KB to 2.6 KB. Nothing failed on the watch, but it was too close.
- Typical costs: about 200–450 B per function, and about 0.4 KB for each try/catch in a template function. Comments in templates cost nothing, because the build strips them.
- Switching template layouts briefly peaks around 35 KB. It worked on the watch, including 15 quick switches.
- The drawing stage tops out around 3.5 KB. Past that, the graph vanished, with `WRN UI_FRAMEWORK : Stage o.flow: size=3520+24`.
- On a canvas, about 24 points per stroke works. We draw in batches of 10.

## Bluetooth (appConn)
- There is no disconnect function: the connection only closes when the app unloads. A second `connect()` to the same phone dropped the whole phone link, and every connect after that threw.
- `regUuid` twice with the same id throws `Duktape BLE API 6`. A new id registers, but notifications keep arriving under the first id, and a third registration throws `Duktape BLE API 9`.
- Calling `enaCharNotf` again on the same connection is safe. It's what recovers the data after the phone's service disappears and comes back.
- DISCONNECTED (101) often never fires, because the Suunto app keeps the phone link up. Detect a lost phone by silence instead: in our app, nothing received for 2 minutes.
- Reads time out after about 10 s (`ERR BLE [AURA]handleGattReadCallback failed (241)`). We also saw ATT errors 1 (invalid handle, service gone) and 14 (refused).
- A bad sequence of BLE calls can break the watch's Bluetooth beyond the app unloading: `Ble:conn id not found` every ~30 s with no app running. Only re-pairing the phone fixed it; restart the watch after a bad test.
- At every app start we see `[AURA]Existing connection in state 0` and `ASSERT bleCore.cpp|589`, and the phone link drops for about 7 s. Harmless so far.
- Practical packet size is 20 bytes; we use 16. `appConn` finds a device only by what it advertises (service UUIDs, local name or manufacturer data), not by address.

## Screen and templates
- `setStyle(..., 'visibility', ...)` needs `VISIBLE` or `HIDDEN` in upper case, set on both the element and its children (`#id *`).
- `setStyle` couldn't hide the zone indicator. `gaugeControl(sel, value, 'portion')` turns it instead.
- `/Activity/Zones/Heartrate/ZoneN/Limit` is in beats per second, and Zone1 is NaN. `CurrentZone` is an integer.
- Double quotes inside template attribute scripts break the build. Use single quotes.
- A long press on the down button is the button lock, so use up for app actions.
- `playIndication` follows the watch's own tone and vibration settings: an app can't ask for vibration only.

## Settings, Editor and simulator
- Settings for store installs come from the Suunto app, so `data.json` edits don't reach the watch. Sideloaded builds vanish on the next phone sync.
- The Editor skips files listed in `.gitignore` when building. It ignores `.git/info/exclude`, so that's the place for a git-only exclusion.
- Manifest limits the Editor enforces: 10 inputs, 20 outputs, 6 logged outputs (the docs say 5), 8 summary outputs, a 60-byte name, a 100-byte description and a 4-character version.
- The simulator allows 1 s per `evaluate` call.
- The Editor auto-updates and changes its install path, so scripts that point at a fixed version break.

## iPhone as the BLE peripheral
- In the background, iOS pauses the app's timers. A read from the watch still wakes the app (`bluetooth-peripheral` background mode), so do the work then. With the phone locked we had readings arriving up to 95 s late until the watch read more often around the time a new reading was due.
- In the background, iOS hides the advertised service from non-Apple devices. The watch stays connected for as long as the link holds, but it can't find the phone again after losing it (out of range, for example) until the app is opened. The first connection also needs the app open.
- *Experimental, not used in Glucose Trace yet:* a backgrounded iPhone can still be found. iOS then drops the service UUID from its advertisement and instead sets one bit for it in a 16-byte mask inside Apple's manufacturer data (AD type 255). Which bit depends on the UUID; we read ours (13 zero bytes, then `01 00 00`) from a Mac's Bluetooth scan. Passing that field to `appConn.connect` as a search filter, `[255, <16 mask bytes>]`, found the backgrounded bridge on failed once out of three time for reasons I don't know. The format is Apple's and undocumented, so it may change with an iOS update.
