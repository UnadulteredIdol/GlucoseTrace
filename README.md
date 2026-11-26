# Glucose Trace

![Glucose Trace](docs/banner.png)

**Your CGM glucose on your Suunto watch, during the workout.**

Glucose Trace is a SuuntoPlus app. It shows your current glucose, its trend and a 3-hour graph on the watch. If you use an AID system, it also shows insulin on board, carbs on board and when the loop last ran. A small app on your phone, the *bridge*, sends the readings to the watch over Bluetooth.

> [!IMPORTANT]
> **Not a medical device.** Experimental software, not approved for treatment decisions. Never rely on it as your only source of glucose information: confirm with your CGM app or a meter. Readings can be delayed or missing. Use it at your own risk.

<img src="docs/app-image.png" alt="The Daily layout on a Suunto Race S" width="300">

## What you see

- Glucose in mmol/L or mg/dL, with a trend arrow, the rate of change and the reading's age
- A 3-hour glucose graph
- IOB and COB from Trio, Loop or AAPS, and the loop age from Trio or AAPS (through Nightscout), only when there is something to show
- Why there is no data when the bridge has a problem: *No internet*, *Source down*, *Login failed*, *No new data*, *No sensor* or *Bridge off*
- Two layouts. Hold the up button for 1 second to switch.
  - **Sport**: glucose next to your workout data.
  - **Daily**: clock, date and battery with glucose and the graph, as a stand-in watch face during an all-day activity.
- Colours for low, in range, high and old readings, using your own limits

**Alerts:** low and high at your own limits (with an optional repeating low alert), falling fast, rising fast, and AID app alerts such as an occlusion, when the bridge sends them (the iPhone bridge does not yet; a Trio build with Suunto support does). Quiet sports (yoga, pilates, stretching, meditation, walking, hunting) have their own, wider limits, so the watch stays quiet in class unless it matters; there a lost signal buzzes every 10 minutes instead of once. Alerts follow the watch's own tone and vibration settings.

**Saved to your workout (optional):** with *Save glucose to workout* on, glucose is recorded with the workout, so it shows next to heart rate and pace afterwards. It then goes wherever your workouts go (Suunto, Strava, Intervals.icu, ...). Off by default.

## What you need

- A Suunto watch with SuuntoPlus. **Built on and used daily with the Race S**; other models may work but are untested.
- A bridge on your phone:
  - **iPhone:** [GlucoseTrace-bridge](https://github.com/UnadulteredIdol/GlucoseTrace-bridge), with Nightscout or LibreLinkUp (FreeStyle Libre 2 and 3) as the source. Dexcom Share support is in the code but parked for now.
  - **Trio users:** Suunto support built into Trio is in progress, in a fork, not yet public.
  - **Android or anything else:** no bridge yet. The protocol is open ([PROTOCOL.md](PROTOCOL.md)), so anyone can write one, for example as a plugin for xDrip+, Juggluco or AAPS.

## Install

Glucose Trace is not in the SuuntoPlus store yet. Until then you install it yourself with the SuuntoPlus Editor:

1. Install [VS Code](https://code.visualstudio.com) and the **SuuntoPlus Editor** extension.
2. Clone this repo and open the `watch` folder in VS Code.
3. In the bridge app, copy the 32-character **watch key**. Paste it into `watch/data.json` as `settings.bridgeKey`.
   - **Keep your key out of git:** run `git update-index --skip-worktree watch/data.json` once. Don't add `data.json` to `.gitignore`: the Editor leaves files listed there out of the build, and the app would lose its settings.
4. Connect the watch and deploy from the SuuntoPlus Editor. Then add **Glucose Trace** to a sport mode on the watch.
5. Open the bridge app, start it, then start the workout. Keep the bridge app on screen until the watch shows a reading (an iOS limit, see the bridge README).

A sideloaded app disappears from the watch at the next full sync with the Suunto app; deploy it again then. Settings for a sideloaded app come only from `data.json`.

## Settings

| Setting | Default | |
|---|---|---|
| Bridge key | (empty) | the 32 hex characters shown in the bridge app |
| Low below / High above | 3.9 / 10.0 | colours and the in-range band; mmol/L or mg/dL (below 30 counts as mmol/L) |
| Stale (grey) after | 6 min | |
| Alerts | on | |
| Alert below / Alert above | 5.0 / 10.0 | an earlier low warning than the colour limit suits exercise |
| Repeat low alert | 15 min | 0 = off |
| Quiet sports: alert below / above / falling fast below | 3.9 / 13.9 / 6.5 | yoga, pilates, stretching, meditation, walking, hunting |
| Save glucose to workout | off | |

## Privacy

Readings are encrypted with your own key before they leave the phone, so nobody nearby can read them over Bluetooth. The key is stored in your watch app settings; with a store install it is entered in the Suunto app and passes through Suunto's settings sync. Glucose Trace has no servers and collects nothing. See [PRIVACY.md](PRIVACY.md).

## For developers

- **[PROTOCOL.md](PROTOCOL.md)**: everything a bridge needs: GATT layout, the 16-byte sealed packet (XTEA, counter mode and CBC-MAC), the message types and their rules, and test vectors.
- **[watch/](watch)**: the SuuntoPlus app. `main.js` is the dispatcher; `ext1.js`–`ext6.js` are loaded on demand to keep the heap small (1 connection steps, 2 layout choice, 3 test-mode readings, 4 packet decoder, 5 settings, 6 post-workout summary); `q.html` and `daily.html` are generated from `tests/templates/make.py`.
- **[tests/](tests)**: a Swift + JavaScriptCore harness that runs the watch code against the bridge's own packet code, the template generator, and `sp-mem` memory scenarios. See [tests/README.md](tests/README.md).
- **[docs/suuntoplus-limits.md](docs/suuntoplus-limits.md)**: SuuntoPlus limits and errors we ran into (memory, Bluetooth, templates). Additions welcome.

The watch's memory is the tight limit: every new on-screen item costs about 1 KB of a budget of roughly 28 KB. Check changes with `sp-mem` before and after.

## Support

Questions, bugs or ideas: open an issue, or mail glucosetrace@protonmail.com.

## Credits

Memory measurements and many of the watch tools come from [suuntoplus-agentic-dev-env](https://github.com/aabbeell/suuntoplus-agentic-dev-env).

## Licence

MIT, see [LICENSE](LICENSE). Glucose Trace is an independent project, not affiliated with or endorsed by Suunto, Abbott, Dexcom or the Nightscout project.
