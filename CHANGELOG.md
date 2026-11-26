# Changelog

Watch app (Glucose Trace) and protocol. The matching iPhone bridge has the same version numbers in [GlucoseTrace-bridge](https://github.com/UnadulteredIdol/GlucoseTrace-bridge).

## 1.0 (2026-11-26)

First public release. Developed privately since October 2026 (first as "NS Glucose") and used daily on a Suunto Race S since then.

- Glucose in mmol/L or mg/dL with a trend arrow, the rate of change, the reading's age and a 3-hour graph.
- IOB, COB and loop age from an AID app through Nightscout, shown only when there is something to show.
- Two layouts, **Sport** and **Daily**; hold the up button for 1 second to switch.
- Shows why there is no data: *No internet*, *Source down*, *Login failed*, *No new data*, *No sensor*, *Bridge off*, *Key/phone?*, *Clock error*.
- Alerts: low and high at your own limits (optional repeating low), falling fast, rising fast, and AID app alerts when the bridge sends them. Quiet sports (yoga, pilates, stretching, meditation, walking, hunting) have their own, wider limits.
- Losing the phone buzzes *No phone* after 2 minutes in every sport, quiet sports included. If the last reading was low or falling fast, the buzz repeats every 2 minutes until the phone is back, as the watch cannot see a low develop meanwhile.
- *Save glucose to workout*, off by default.
- Protocol v5 ([PROTOCOL.md](PROTOCOL.md)): encrypted and authenticated 16-byte packets, live, history and status messages, and an optional pause message from watch to bridge.
