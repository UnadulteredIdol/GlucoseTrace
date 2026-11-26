# Privacy

This covers the Glucose Trace watch app and the Glucose Trace bridge app for iPhone.

**What we collect: nothing.** Glucose Trace has no servers, no accounts, no analytics and no tracking. The developers never see your data.

**Where your data goes:**

- **Bridge app → your data source.** The bridge fetches your readings from the source you choose (Nightscout or LibreLinkUp; Dexcom Share is in the code but not offered yet), directly, with the login you enter. It talks to no other service.
- **Bridge app → your watch.** Each reading is encrypted with your own key before it leaves the phone (XTEA, see [PROTOCOL.md](PROTOCOL.md)), so nobody nearby can read it over Bluetooth.
- **Watch → your workout (only if you turn it on).** With *Save glucose to workout* on, glucose is recorded with the workout. The workout then goes wherever your workouts go: the Suunto app, and any service you sync it to, such as Strava, TrainingPeaks or Intervals.icu. Off by default.

**What is stored where:**

- On the iPhone: your source login (passwords and the Nightscout token in the iOS Keychain, on this device only: they never sync to iCloud, and a backup restores them only to this same iPhone) and the bridge key.
- On the watch: the bridge key and your limits, in the app's settings. For store installs these settings, the key included, are kept by the Suunto app and pass through Suunto's settings sync to reach the watch.

**Questions:** glucosetrace@protonmail.com
