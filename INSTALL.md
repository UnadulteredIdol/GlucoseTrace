# Installing Glucose Trace yourself

Glucose Trace has two parts: an iPhone app (the *bridge*) that fetches your glucose, and a SuuntoPlus app on your watch that shows it. This guide builds both from source. It takes about 30 minutes the first time.

> **Not a medical device.** Experimental software. Never rely on it as your only source of glucose information.

## What you need

- A Mac with **Xcode 26.4** or later, and **VS Code** with the **SuuntoPlus Editor** extension
- An iPhone with **iOS 17** or later
- A Suunto watch with SuuntoPlus (built on the Race S; other models are untested)
- An Apple ID. A free one works, but the app then stops opening after 7 days and must be built again. A paid developer account makes it last a year.
- One data source:
  - **Nightscout:** your site's URL and an access token with only the *readable* role (Admin Tools → Subjects). Never your API_SECRET.
  - **LibreLinkUp** (FreeStyle Libre 2 and 3): the login of a follower account your Libre app shares with (your own works). Accept its terms once in the LibreLinkUp app.

## 1. Get the code

Clone both repositories next to each other:

```sh
git clone https://github.com/UnadulteredIdol/GlucoseTrace.git
git clone https://github.com/UnadulteredIdol/GlucoseTrace-bridge.git
```

## 2. Install the bridge on your iPhone

1. Open `GlucoseTrace-bridge/Glucose Trace.xcodeproj` in Xcode.
2. Select the **Glucose Trace** target → **Signing & Capabilities**:
   - choose your **Team** (add your Apple ID under Xcode → Settings → Accounts first);
   - change the **Bundle Identifier** to one of your own, for example `com.yourname.glucosetrace`.
3. Connect your iPhone, select it as the run destination and press **Run**.
4. The first time: turn on **Developer Mode** on the iPhone (Settings → Privacy & Security), and trust your certificate (Settings → General → VPN & Device Management).
5. In the bridge app, choose your data source and log in. Then tap **Copy** under the watch key.

## 3. Install the watch app

1. In VS Code, open the `GlucoseTrace/watch` folder.
2. Paste the key into `watch/data.json` as the value of `bridgeKey`. Spaces in the key are fine.
3. Keep your key out of git: run this once from the `GlucoseTrace` folder:
   ```sh
   git update-index --skip-worktree watch/data.json
   ```
4. Connect the watch and deploy with the SuuntoPlus Editor.
5. On the watch, add **Glucose Trace** to a sport mode. Make it the only SuuntoPlus app in that sport mode: it uses most of the memory an app gets.

## 4. First run

1. Open the bridge app and tap **Start bridge**.
2. Start a workout with that sport mode on the watch.
3. **Keep the bridge app on screen until the watch shows a reading.** iOS hides the bridge from the watch while the app is in the background, so the first connection needs it open. After that the phone can lock.

Hold the **up** button for 1 second to switch between the Sport and Daily layouts.

## Good to know

- **A full sync in the Suunto app removes sideloaded apps.** If Glucose Trace disappears from the watch, deploy it again from VS Code.
- With a free Apple ID, build the bridge again from Xcode every 7 days.
- **New key** in the bridge makes a new key; the watch stops accepting readings until you paste the new one into `data.json` and deploy again.

## What the watch tells you

| On the watch | Meaning | What to do |
|---|---|---|
| *Set key* | No key in the watch app | Paste the key into `data.json` and deploy |
| *Key/phone?* | Wrong key, or the watch connected to someone else's bridge nearby | Check the key; start the workout again away from the other phone |
| *Clock error* | Phone and watch clocks are more than 10 minutes apart | Set both to automatic time |
| *No phone* | Nothing from the bridge for 2 minutes | Open the bridge app; check Bluetooth and range |
| *No internet*, *Source down*, *Login failed*, *No new data*, *No sensor* | The bridge reached the watch, but not your glucose | Check the phone's connection, your login or token, and your CGM app |

## Help

Open an issue on GitHub (never paste your key, passwords or token), or mail glucosetrace@pm.me. For details on settings and alerts, see the [README](README.md); for the Bluetooth protocol, [PROTOCOL.md](PROTOCOL.md).
