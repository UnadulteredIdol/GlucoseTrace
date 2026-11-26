# Tests

All tools run on a Mac. Clone [GlucoseTrace-bridge](https://github.com/UnadulteredIdol/GlucoseTrace-bridge) next to this repo: the harness checks the watch against the bridge's own packet code, so both sides can't drift apart.

```
parent/
  GlucoseTrace/           this repo
  GlucoseTrace-bridge/    the iPhone bridge
```

## Watch harness (`v5test`)

Runs the watch's `main.js`, its `ext*.js` files and both templates in JavaScriptCore, with stand-ins for the SuuntoPlus APIs. Packets are sealed with the bridge's `BridgeSecurity.swift`.

```
cd tests
swiftc -O -o v5test/v5test v5test/main.swift "../../GlucoseTrace-bridge/Glucose Trace/BridgeSecurity.swift"
v5test/v5test
```

It ends with `ALL PASSED` or the number of failures. The `VECTOR` lines it prints are the test vectors in PROTOCOL.md section 7.

## Templates (`templates/make.py`)

`watch/q.html` (Sport) and `watch/daily.html` (Daily) share most of their code. Edit `make.py`, never the HTML, then regenerate:

```
cd tests
python3 templates/make.py
```

## Memory (`sp-mem/`)

Scenarios for the `sp-mem` tool from [suuntoplus-agentic-dev-env](https://github.com/aabbeell/suuntoplus-agentic-dev-env), which runs the app in the watch's own JavaScript engine (Duktape) and estimates its memory on the watch. Each scenario feeds one sealed packet per minute (test key `000102...0F`):

| Scenario | What it runs |
|---|---|
| `nsg-60min.js` | Sport layout, 60 min |
| `nsg-daily.js` | Daily layout, 60 min |
| `nsg-switch.js` | 60 min, switching layouts every 5 min |
| `nsg-yoga.js` | a quiet sport (quiet alert limits) |
| `nsg-10h.js` | 10 hours, to catch slow growth |

```
node <dev-env>/tools/sp-mem/sp-mem.js ../watch --scenario sp-mem/nsg-daily.js --display q
```

Read the `est32 watch-fit` column. As a reference, a pre-release build (2.6, November 2026) measured about 24.5 KB steady and 28.7 KB peak on Daily, the heavier layout; Sport is about 3 KB lighter.

`sp-mem/gen/main.swift` writes new scenarios: build it together with `BridgeSecurity.swift` like the harness, then `gen <minutes> <out.js>`.
