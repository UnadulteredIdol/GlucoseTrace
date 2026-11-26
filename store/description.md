**Your CGM glucose on your Suunto, during the workout.**

Glucose Trace shows your current glucose, its trend and a 3-hour graph on the watch. If you use an AID app, it also shows insulin on board, carbs on board and when the loop last ran. A small app on your iPhone sends the readings to the watch over Bluetooth.

**What you see**
- Glucose in mmol/L or mg/dL, with a trend arrow, the rate of change and the reading's age
- A 3-hour glucose graph
- IOB and COB from Trio, Loop or AAPS, and the loop age from Trio or AAPS (through Nightscout). Only shown when there is something to show.
- Two layouts. Hold the up button for 1 second to switch.
  - **Sport**: glucose next to your workout data.
  - **Daily**: clock, date and battery with glucose and the graph. Use it as a stand-in watch face during an all-day activity.
- Colours for low, in range, high and an old reading, using your own limits

**Alerts**
- Low and high alerts at your own limits, with an optional repeating low alert
- Falling-fast and rising-fast warnings
- AID app alerts shown on the watch, when the bridge sends them (the iPhone bridge does not yet; a Trio build with Suunto support does)
- Quiet sports (yoga, pilates, stretching, meditation, walking, hunting) have their own, wider alert limits, so the watch stays quiet in class unless it matters. Alerts use the watch's own tone and vibration settings.

**Saved to your workout**
With "Save glucose to workout" on, your glucose is recorded with the workout, so it shows up next to heart rate and pace afterwards. It's off by default.

**Where the glucose comes from**
Readings come from the free, open-source iPhone bridge app (Glucose Trace). It can read from:
- **Nightscout** (any CGM or AID app that uploads to it)
- **LibreLinkUp** (FreeStyle Libre 2 and 3, through the Libre app)

LibreLinkUp gives glucose and trend only. It is an unofficial connection that Abbott can change without notice. Dexcom Share support is in the bridge's code but not offered yet.

The bridge protocol is open, so anyone can write a bridge for other phones or sources.

**Setup**
1. Install the bridge app on your iPhone (see the link below), choose your data source and log in.
2. Copy the 32-character key from the bridge app into this app's **Bridge key** setting in the Suunto app.
3. Add Glucose Trace to a sport mode.
4. Open the bridge app and tap **Start bridge**, then start your workout. Keep the bridge app open until the watch shows a reading. After that your phone can lock.

**Good to know**
- Built on and used daily with the Suunto Race S. Other watches with SuuntoPlus may work but have not been tried yet.
- Glucose Trace uses most of the memory a SuuntoPlus app is given. Use it as the only SuuntoPlus app in its sport mode.
- iPhone only for now. An Android bridge can be built from the open protocol.
- A new reading usually reaches the watch within a minute of arriving in your data source. If the phone can't reach your data source, the watch keeps the last reading and greys it out as it ages. If the watch loses the phone itself for 2 minutes, it clears the reading and shows *No phone*.
- If someone else nearby also uses Glucose Trace, your watch can connect to their phone by mistake. It then shows *Key/phone?*. Start the workout again away from their phone.

**Privacy**
Readings are encrypted with your own key before they leave the phone, so nobody nearby can read them over Bluetooth. The key is stored in your Suunto app settings, so it passes through Suunto's settings sync to reach the watch. The bridge app talks only to the data source you choose. Glucose Trace has no servers of its own and collects nothing.

With "Save glucose to workout" on, your glucose becomes part of the workout. It goes wherever your workouts go: the Suunto app, and any service you sync them to, such as Strava, TrainingPeaks or Intervals.icu. Turn the setting off if you don't want that.

**Safety**
Glucose Trace is not a medical device. Do not use it for treatment decisions: always confirm with your CGM app or a blood glucose meter. Readings can be delayed or missing.

**Dedication**
Dedicated to Arthur Riggs (1939–2022), who made the first synthetic human insulin in 1978. Every dose many of us take traces back to that work.

**Links**
- Glucose Trace, setup and source: https://github.com/UnadulteredIdol/GlucoseTrace
- iPhone bridge: https://github.com/UnadulteredIdol/GlucoseTrace-bridge
- Bridge protocol, for other phones or apps: https://github.com/UnadulteredIdol/GlucoseTrace/blob/main/PROTOCOL.md

**Support**
Questions, bugs or ideas: glucosetrace@protonmail.com, or open an issue on GitHub.

Glucose Trace is an independent app. It is not affiliated with or endorsed by Suunto, Abbott, Dexcom or the Nightscout project.
