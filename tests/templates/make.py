#!/usr/bin/env python3
# Writes q.html (Sport) and daily.html (Daily) for NS Glucose from one source,
# so the code both layouts share (glucose row, age, IOB/COB line, arrow) can't
# drift apart. Run after editing: python3 tests/templates/make.py
# Positions are % of the 466 px round screen (Suunto/Mockups/v4-daily.png,
# v5-sport-hr-arc-top.png); no double quotes inside the scripts (they end
# the attribute on the watch).
import os
import re
APP = os.path.join(os.path.dirname(__file__), '..', '..', 'watch')

SHARED = r"""
    // Glucose colour by main.js colour 0-3: gray (no data / stale), green
    // (in range), orange (high), red (low).
    var COLOURS = ['#888888', '#26f45e', '#ffa500', '#ff0000'];
    // unitMg 1 = the phone shows mg/dL. trend and colour feed the arrow,
    // ageV (the last ageRate) and status the age line; ageKey, rate and
    // arrowKey hold what was last drawn (ageRate changes every second). GV is Daily's graph
    // (mg/dL by block age), gNow asks for its redraw (made by onGraph). Lines
    // marked [daily] ... [/daily] are left out of Sport's copy by page().
    // aid 1 = the phone reports an AID alert (from ageRate) and bc the
    // bridge's status (from glState), both shown in the pump line, so onAge
    // and onGl redraw that from pumpV, the last pumpState.
    var unitMg = 0, status = 2, ageV = 9999 + 16384 * 128, trend = 0, colour = 0, ageKey, rate, arrowKey, GV, gNow;
    var aid = 0, bc = 0, pumpV = 16777215;

    // On the watch, a subscription past the sport mode's limit (~15 shared)
    // throws and would abort the rest of onActivate; values can also arrive
    // as undefined, which the simulator never does.
    var sub = function(path, fn) {
      try { $.subscribe(path, fn); } catch (e) { systemEvent('NSG sub! ' + path); }
    };

    // glState = trend + 8 * colour + 32 * status + 256 * unit + 512 * glucose
    // (mmol/L x 10 or mg/dL, 0 = no data) + 2^19 * bridge status; see main.js.
    var onGl = function(v) {
      var g, col;
      if (!isFinite(v)) return;
      g = Math.floor(v / 524288);
      if (g !== bc) { bc = g; onPump(pumpV); }
      v %= 524288;
      g = Math.floor(v / 512);
      if (Math.floor(v / 256) % 2 != unitMg) { // redraw the rate and labels too
        unitMg = 1 - unitMg;
        rate = null;
        //[daily] axis ticks: 3.0-13.9 mmol/L = 54-250 mg/dL
        setText('#y0', unitMg ? '250' : '13.9');
        setText('#y1', unitMg ? '180' : '10');
        setText('#y2', unitMg ? '70' : '3.9');
        //[/daily]
      }
      status = Math.floor(v / 32) % 8;
      trend = v % 8;
      colour = Math.floor(v / 8) % 4;
      //[daily] the graph's newest dot follows the reading (not when gray)
      if (g && colour) {
        col = unitMg ? g : Math.round(g * 1.8016);
        if (GV[0] !== col) { GV[0] = col; gNow = true; }
      }
      //[/daily]
      setText('#glucose-val', !g ? (unitMg ? '---' : '--.-') : unitMg ? '' + g : Math.floor(g / 10) + '.' + g % 10);
      col = COLOURS[colour];
      setStyle('#glucose-val', 'color', col);
      setStyle('#rate-val', 'color', col);
      if (trend * 4 + colour !== arrowKey) {
        arrowKey = trend * 4 + colour;
        control('#arrow', 'REFRESH');
      }
      onAge(ageV); // the age line shows the status too
    };

    // ageRate = age in s (9999 = no data) + 16384 * (rate + 128) + 2^22 *
    // AID alert, the rate per 5 min in mmol/L x 10 or mg/dL. Also draws the age line: minutes
    // since the reading (grey, red from 10 min: the signal-lost buzz), or a
    // key / clock / phone message for status 3-6; onGl calls it with the
    // last value when the status changes.
    var onAge = function(v) {
      var r, a, txt, col;
      if (!isFinite(v)) return;
      ageV = v;
      a = v >= 4194304 ? 1 : 0;
      if (a !== aid) { aid = a; onPump(pumpV); }
      v %= 4194304;
      r = Math.floor(v / 16384) - 128;
      if (r !== rate) {
        rate = r;
        a = r < 0 ? -r : r;
        setText('#rate-val', (r < 0 ? '-' : '+') + (unitMg ? '' + a : Math.floor(a / 10) + '.' + a % 10));
      }
      v %= 16384;
      txt = status == 3 ? 'Set key' : status == 4 ? 'Key/phone?' : status == 5 ? 'Clock error' : status == 6 ? 'No phone' : v >= 9999 ? '--' : Math.floor(v / 60) + ' min';
      col = status >= 3 ? '#ffa500' : v >= 9999 ? '#888888' : v >= 600 ? '#ff0000' : '#cccccc'; // light grey, readable in sunlight; stale too
      if (txt + col === ageKey) return;
      ageKey = txt + col;
      setText('#age-val', txt);
      setStyle('#age-val', 'color', col);
    };

    // Trend arrow, drawn: a shaft with an open 90-degree chevron, as CGM apps
    // show it: up, 45 up, flat, 45 down, down by the trend's direction (u, v)
    // (canvas y points down), two parallel arrows for DoubleUp / DoubleDown,
    // nothing when the trend is unknown. One stroke of at most 10 points (a
    // Race S drops strokes over ~24).
    var drawArrow = function(c) {
      var u = [0, 0, 0, 0.7, 1, 0.7, 0, 0][trend], v = [0, -1, -1, -0.7, 0, 0.7, 1, 1][trend];
      var L = c.width / 3, s = L / 2, x, y, i;
      if (!trend) return;
      c.lineWidth = L / 4;
      c.lineCap = 'round';
      c.strokeStyle = COLOURS[colour];
      c.beginPath();
      for (i = (trend == 1 || trend == 7) ? -1 : 0; i < 2; i += 2) {
        x = c.width / 2 + u * L - v * i * L * 0.6; // tip, moved sideways for double arrows
        y = c.height / 2 + v * L + u * i * L * 0.6;
        c.moveTo(x - 2 * u * L, y - 2 * v * L);
        c.lineTo(x, y);
        c.moveTo(x - s * (u - v), y - s * (v + u));
        c.lineTo(x, y);
        c.lineTo(x - s * (u + v), y - s * (v - u));
      }
      c.stroke();
    };

    // IOB / COB / loop line: 'IOB 1.4 U  COB 24 g  Loop 3 m'. IOB and COB are
    // shown ('--' when unknown), the loop age only when known (AID, not MDI).
    // All three unknown (CGM-only data) hides the line. Loop age turns orange at 10 min,
    // red at 20. pumpState = (IOB x10 + 512) * 16384 + 128 * loop + COB, with
    // 1023 / 127 / 127 = unknown (see main.js). An AID alert replaces the
    // line with 'AID alert' in red; otherwise a bridge status replaces it with
    // the reason there is no (new) data, in orange. The watch needs visibility set on the
    // element and its contents (docs/suuntoplus-limits.md).
    var onPump = function(v) {
      var iob, loop, cob, a, txt = '';
      if (!isFinite(v)) return;
      pumpV = v;
      iob = Math.floor(v / 16384) - 512;
      loop = Math.floor(v / 128) % 128;
      cob = v % 128;
      a = iob < 0 ? -iob : iob;
      // main.js caps IOB at 51 U and COB at 126 g: shown as 51+ and 126+.
      txt = 'IOB ' + (iob == 511 ? '--' : (iob > 509 ? '51+' : (iob < 0 ? '-' : '') + Math.floor(a / 10) + '.' + a % 10) + ' U')
          + '  COB ' + (cob == 127 ? '--' : cob + (cob > 125 ? '+' : '') + ' g');
      if (loop != 127) { txt += '  Loop ' + (loop > 125 ? '2 h+' : loop + ' m'); } // main.js caps it at 126
      if (bc) { txt = '|No internet|Source down|Login failed|No new data|No sensor|Bridge off'.split('|')[bc]; }
      if (aid) { txt = 'AID alert'; }
      a = (aid || bc || iob != 511 || cob != 127 || loop != 127) ? 'VISIBLE' : 'HIDDEN'; // upper case, as Suunto's own setVis
      setStyle('#pump-val', 'visibility', a);
      setStyle('#pump-val *', 'visibility', a);
      setText('#pump-val', txt);
      setStyle('#pump-val', 'color', (aid || !bc && loop >= 20 && loop != 127) ? '#ff0000' : bc || loop >= 10 && loop != 127 ? '#ffa500' : '#bbbbbb'); // light grey unless the loop is late
    };
"""

# Elements both layouts share, positioned on the same grid: glucose (right
# edge at 61%), the arrow above the rate to its right, the pump line under it,
# the age at the bottom. Arrow and rate: the positions before 13 Nov 2026
# (gy-5.1, gy+5.2) moved up 1 % and the rate back down 0.5 % after the owner
# looked at the watch (15 Nov);
# the alignment computed from Suunto UI Next font metrics (13 Nov) was off there.
# gy = the glucose row's centre, % of the screen: 39.9 on Daily (under the
# clock); 70.8 on Sport, where pace and heart rate take the wide middle row.
def shared_elements(gy):
    return """
    <!-- Glucose, with the arrow above the rate to its right -->
    <div id="glucose-val" class="f-d-xl f-num"
         style="top:calc(GY% - 50%e); left:calc(61.4% - 100%e); text-align:right;">--.-</div>
    <div style="top:calc(AY% - 50%e); left:calc(73% - 50%e); width:14%; height:14%;">
      <object id="arrow" type="canvas" build="ctx => drawArrow(ctx)" style="width:100%; height:100%;" />
    </div>
    <div id="rate-val" class="sp-b-m p-hc"
         style="top:calc(RY% - 50%e); left:calc(73% - 50%e); font-weight:bold;">+0.0</div>

    <!-- IOB, COB and loop age from the AID app; '--' without data -->
    <div id="pump-val" class="sp-t-s p-hc"
         style="top:calc(54.5% - 50%e); left:calc(50% - 50%e); visibility:hidden;">IOB --</div>

    <!-- Age of the reading, or a key / clock message -->
    <div id="age-val" class="sp-b-m p-hc"
         style="top:calc(91.9% - 50%e); left:calc(50% - 50%e);">--</div>
""".replace('GY%', '%g%%' % gy).replace('AY%', '%g%%' % round(gy - 6.1, 1)).replace('RY%', '%g%%' % round(gy + 4.7, 1))

BUTTON = """  <!-- Hold up for 1 s: switch to the {other} layout (main.js onEvent).
       Short presses keep their usual job. -->
  <userInput>
    <pushButton name="up" longPressDuration="1" onLongPress="$.put('/Zapp/{{zapp_index}}/Event', 1, null, 'int32');" />
  </userInput>
"""

# Heart-rate zone arc on Sport: None (removed, 2026-10-24: Suunto's gauge
# kept a stray pointer the app can neither move nor hide), 'suunto' (the
# firmware's #zone-g view: 270 degrees, five zones, the current one lit) or
# 'own' (our canvas arc along the top).
ARC = None

OWN_ARC_SCRIPT = r"""
    // Heart-rate zone arc along the top edge, like the watch's own gauge:
    // zones 1-5 from left to right, the current one lit and the others dim,
    // a white tick for how far into it. The zone comes from the watch's own
    // /Activity/Zones/HeartRate/CurrentZone (supported, not documented): read
    // as zone 1-5 with the fraction into it after the point (3.4 = 40 % into
    // zone 3); 0 or less = below zone 1. Redrawn only when the zone or the tick moves (12 steps
    // per zone), not every beat. Each change is logged too, to learn what the
    // watch reports (a few lines per workout).
    var ZONE_ON  = ['#A0B4C8', '#2F80ED', '#34C759', '#FFB020', '#FF3B30'];
    var ZONE_DIM = ['#303A44', '#10294A', '#11401C', '#4D350A', '#4D1210'];
    var zone = 0, zoneKey;
    var onZone = function(v) {
      v = +v;
      if (!isFinite(v)) return;
      zone = Math.min(v, 5.99);
      if (Math.floor(zone * 12) !== zoneKey) {
        zoneKey = Math.floor(zone * 12);
        systemEvent('NSG z ' + v);
        control('#zones', 'REFRESH');
      }
    };
    // The canvas spans the screen width from the top, so the screen centre is
    // (w/2, w/2). Each zone is a 4-segment polyline (one stroke of 5 points).
    var drawZones = function(c) {
      var w = c.width, r = w / 2 - 10, zq = Math.floor(zone) - 1, z, i, a;
      try {
        c.lineWidth = 12;
        c.lineCap = 'butt';
        for (z = 0; z < 5; z++) {
          c.strokeStyle = z == zq ? ZONE_ON[z] : ZONE_DIM[z];
          c.beginPath();
          for (i = 0; i <= 4; i++) {
            a = (218.8 + z * 20.8 + i * 4.8) * Math.PI / 180;
            if (i) { c.lineTo(w / 2 + r * Math.cos(a), w / 2 + r * Math.sin(a)); }
            else { c.moveTo(w / 2 + r * Math.cos(a), w / 2 + r * Math.sin(a)); }
          }
          c.stroke();
        }
        if (zq < 0) return;
        a = (218 + (zone - 1) * 20.8) * Math.PI / 180;
        c.strokeStyle = '#FFFFFF';
        c.lineWidth = 4;
        c.beginPath();
        c.moveTo(w / 2 + (r - 10) * Math.cos(a), w / 2 + (r - 10) * Math.sin(a));
        c.lineTo(w / 2 + (r + 9) * Math.cos(a), w / 2 + (r + 9) * Math.sin(a));
        c.stroke();
      } catch (e) { systemEvent('NSG zones draw! ' + e); }
    };

"""

SPORT_SCRIPT = r"""
    // Pace or speed for the sport, formatted by the watch itself (units and
    // standing still included): field 0 pace per km / mi, 1 speed, 2 swim pace,
    // 3 rowing pace. The sport comes from a hidden eval of
    // /Settings/Activity/Current/ActivityID (a plain number; the documented
    // $.get of /Activity/SportMode/ActivityId never switched the field on the
    // watch, 2026-10-24) and is logged as 'NSG sp <id>'.
    var PACE_SPORTS = [3, 11, 12, 43, 44, 58, 61, 74, 75, 82, 84, 85, 93, 96]; // running, walking, hiking, trail...
    var setSport = function(id) {
      var i, v;
      var m = (id == 6 || id == 83) ? 2 : (id == 15 || id == 71) ? 3 : PACE_SPORTS.indexOf(id) >= 0 ? 0 : 1;
      for (i = 0; i < 4; i++) {
        v = i == m ? 'VISIBLE' : 'HIDDEN';
        setStyle('#spd' + i, 'visibility', v);
        setStyle('#spd' + i + ' *', 'visibility', v);
      }
      systemEvent('NSG sp ' + id);
    };

""" + (OWN_ARC_SCRIPT if ARC == 'own' else '') + r"""
    systemEvent('NSG v+'); // diagnosis: logs if the watch reloads the view
"""

SPORT_ACTIVATE = """
    ageKey = rate = arrowKey = null;""" + ("""
    // The gauge's pointer: outside Suunto's own screens the watch doesn't
    // move it (it sat at the bottom), and turning it here didn't hold, so
    // it is hidden (upper case: lower-case values are ignored on the watch).
    setStyle('#z-ind', 'visibility', 'HIDDEN');
    setStyle('#z-ind *', 'visibility', 'HIDDEN');""" if ARC == 'suunto' else ' zoneKey = null;' if ARC == 'own' else '') + """
    systemEvent('NSG a+');
    sub('/Zapp/{zapp_index}/Output/glState', onGl);
    sub('/Zapp/{zapp_index}/Output/ageRate', onAge);
    sub('/Zapp/{zapp_index}/Output/pumpState', onPump);
"""

PACE_FIELDS = ''.join(f"""      <div id="spd{i}" class="p-hc" style="top:calc(39.9% - 50%e); left:calc(32.2% - 50%e); text-align:center;{'' if i == 0 else ' visibility:hidden;'}">
        <span class="f-d-m f-num"><eval input="/Activity/Current/Speed" outputFormat="{fmt}" default="--" /></span><span optional class="postfix-m sp-t-s cm-mid"><postfix /></span>
      </div>
""" for i, fmt in enumerate(['Pace_Fivedigits', 'Speed_Fivedigits', 'SwimPace_Fivedigits', 'RowingPace_Fivedigits']))

SPORT_BODY = """
  <div>

""" + ('' if ARC != 'own' else """
    <!-- Heart-rate zone arc; first, so the text is drawn over it -->
    <div style="top:0; left:0; width:100%; height:23%;">
      <object id="zones" type="canvas" build="ctx => drawZones(ctx)" style="width:100%; height:100%;" />
    </div>
""") + """
    <!-- Clock, heart rate and pace are <eval> elements: the watch formats
         them itself, with no JavaScript (each function costs heap). -->
    <div class="sp-title-text sp-t-m f-num p-hc"
         style="top:calc(18% - 50%e); left:calc(50% - 50%e);"><eval input="/Dev/Time/LocalTime/Min" outputFormat="time HH:mm" default="--:--" /></div>
""" + shared_elements(70.8) + """
""" + ('' if ARC != 'own' else """
    <!-- The watch's current heart-rate zone, for the arc (not shown) -->
    <eval hidden input="/Activity/Zones/HeartRate/CurrentZone" onValueChanged="onZone(targetData)" />
""") + """
    <!-- The sport, for the pace field (setSport) -->
    <eval hidden input="/Settings/Activity/Current/ActivityID" onValueChanged="setSport(+targetData)" />

    <!-- Pace or speed for the sport, left: four fields in the watch's own
         formats, each with its unit right after the value (postfix, as in
         Suunto's examples); setSport shows one. Pace until it knows. -->
""" + PACE_FIELDS + """
    <!-- Heart rate, right (73.5%: clear of a rowing pace's /500m), with
         Suunto's heart icon above it as on the watch's own sport screens -->
    <div class="f-ico p-hc cm-mid" style="top:calc(28.5% - 50%e); left:calc(73.5% - 50%e);">&#xF101;</div>
    <div class="p-hc" style="top:calc(39.9% - 50%e); left:calc(73.5% - 50%e); text-align:center;">
      <span class="f-d-m f-num"><eval input="/Activity/Move/-1/HeartRate/Current" outputFormat="HeartRate_Fourdigits" default="--" /></span>
    </div>
""" + ("""
    <!-- Suunto's heart-rate zone gauge along the edge (the watch lights the
         current zone itself) -->
    <import src="#zone-g" />
""" if ARC == 'suunto' else '') + """
  </div>
</uiView>
"""

DAILY_SCRIPT = r"""
    // 3-hour graph: the newest reading of each 5-minute block, 36 dots, now at
    // the right edge, on the fixed 54-250 mg/dL scale, over a dim green band
    // from Low to High (the settings). Dots are white in range, orange above
    // High, red below Low; readings off the scale are triangles at its edge.
    // main.js streams it in the graph output (see there): GV holds mg/dL by
    // age (0 = newest block, 0 = no reading), LIM the Low and High settings.
    // When the output's block bit flips, a new 5-minute block has started:
    // every dot moves one place left at once (otherwise the parts still to
    // come would show the graph half shifted for up to 19 s). The newest dot
    // follows the reading on screen (see onGl) rather than waiting for part 0.
    // The canvas is redrawn at most once per 19 s cycle, when something
    // changed; during the first cycle after the view opens, on every part
    // that changes it, so the graph fills in at once instead of after 19 s
    // (it starts empty each time the view loads). Strokes hold at most 10
    // dots (20 points), triangle paths 5 (15 points, 20 if the watch counts
    // each closePath too): a Race S drops strokes over ~24 points.
    var LIM = [70, 180], gDirty = false, gSeen = 0, gBit;
    GV = [];
    // Redraws come from here only, at most one per second (the output
    // changes every second): two redraws in one display frame overflowed the
    // watch's ~3.5 KB drawing stage and the
    // watch then drops the canvas until the view reloads.
    var onGraph = function(v) {
      var p, a, b;
      if (!isFinite(v)) return;
      gSeen++;
      a = v >= 8388608 ? 1 : 0;
      if (a !== gBit) {
        if (gBit !== undefined) { GV.unshift(0); GV.length = 36; gNow = true; }
        gBit = a;
      }
      v %= 8388608;
      p = v % 32;
      a = Math.floor(v / 32) % 512;
      b = Math.floor(v / 16384);
      if (p == 18) {
        if (a != LIM[0] || b != LIM[1]) { LIM[0] = a; LIM[1] = b; gDirty = true; }
      } else {
        if (!p && Math.abs(a - GV[0]) < 2) { a = GV[0]; } // same reading via onGl, rounded
        if (GV[2 * p] !== a || GV[2 * p + 1] !== b) { GV[2 * p] = a; GV[2 * p + 1] = b; gDirty = true; }
      }
      if (gNow || (gDirty && (p == 18 || gSeen < 19))) {
        gNow = gDirty = false;
        control('#graph', 'REFRESH');
      }
    };
    // No try/catch here: it cost ~0.4 KB of heap while the view is shown.
    var drawGraph = function(c) {
      var x0 = 4, x1 = c.width - 4, y0 = 8, y1 = c.height - 8, sy = (y1 - y0) / 196, sx = (x1 - x0) / 36;
      var k, v, x, y, t, n;
      c.lineCap = 'butt';
      // Low-High band: one stroke as tall as the band, clamped to the scale.
      y = Math.max(54, Math.min(250, LIM[1]));
      v = Math.max(54, Math.min(250, LIM[0]));
      if (y > v) {
        c.strokeStyle = '#1E5A30';
        c.lineWidth = (y - v) * sy;
        y = y1 - ((y + v) / 2 - 54) * sy;
        c.beginPath(); c.moveTo(x0, y); c.lineTo(x1, y); c.stroke();
      }
      // Frame: the top and bottom of the scale, and lines at -3, -2, -1 h and now.
      c.strokeStyle = '#555555';
      c.lineWidth = 2;
      c.beginPath();
      c.moveTo(x0, y0); c.lineTo(x1, y0);
      c.moveTo(x0, y1); c.lineTo(x1, y1);
      for (k = 0; k < 4; k++) { x = x0 + k * (x1 - x0) / 3; c.moveTo(x, y0); c.lineTo(x, y1 + 5); }
      c.stroke();
      // Readings by kind t: square dots (6 px strokes, butt caps) in range,
      // above High, below Low; then triangles for readings off the scale,
      // at its top (orange) and bottom (red). Round caps made a full graph
      // ~3 KB of the watch's ~3.5 KB drawing stage, and a redraw (old and
      // new drawing at once) overflowed it, dropping the canvas.
      c.lineWidth = 6;
      for (t = 0; t < 5; t++) {
        y = t < 3 ? t : t - 2; // colour: white, orange (above), red (below)
        c.strokeStyle = c.fillStyle = !y ? '#FFFFFF' : y == 1 ? '#FFA500' : '#FF0000';
        c.beginPath();
        n = 0;
        for (k = 0; k < 36; k++) {
          v = GV[k];
          if (!v || (v > 250 ? 3 : v < 54 ? 4 : v < LIM[0] ? 2 : v > LIM[1] ? 1 : 0) != t) continue;
          x = x1 - (k + 0.5) * sx;
          if (t < 3) { y = y1 - (v - 54) * sy; c.moveTo(x - 3, y); c.lineTo(x + 3, y); }
          else { y = t == 3 ? y0 + 7 : y1 - 7; c.moveTo(x - 7, y); c.lineTo(x + 7, y); c.lineTo(x, t == 3 ? y - 14 : y + 14); c.closePath(); }
          if (++n == (t < 3 ? 10 : 5)) { if (t < 3) { c.stroke(); } else { c.fill(); } c.beginPath(); n = 0; }
        }
        if (n) { if (t < 3) { c.stroke(); } else { c.fill(); } }
      }
    };

    systemEvent('NSG d+'); // diagnosis: logs if the watch reloads the view
"""

DAILY_ACTIVATE = """
    ageKey = rate = arrowKey = null;
    gSeen = 0;
    systemEvent('NSG a+');
    sub('/Zapp/{zapp_index}/Output/glState', onGl);
    sub('/Zapp/{zapp_index}/Output/ageRate', onAge);
    sub('/Zapp/{zapp_index}/Output/pumpState', onPump);
    sub('/Zapp/{zapp_index}/Output/graph', onGraph);
"""

DAILY_BODY = """
  <div>

    <!-- Battery at the top; clock with day and date to its right: <eval>
         elements, formatted by the watch itself. -->
    <div class="sp-t-s p-hc" style="top:calc(7.7% - 50%e); left:calc(50% - 50%e);"><span><eval input="/Device/Power/BatteryLevel" outputFormat="Percentage_Threedigits" default="--" /></span><span>%</span></div>
    <div class="f-d-m f-num"
         style="top:calc(20.2% - 50%e); left:calc(63.5% - 100%e); text-align:right;"><eval input="/Dev/Time/LocalTime/Min" outputFormat="time HH:mm" default="--:--" /></div>
    <div class="sp-t-s" style="top:calc(15.3% - 50%e); left:67%;"><eval input="/Dev/Time/LocalTime/Min" outputFormat="time ddd" default="" /></div>
    <div class="sp-t-s" style="top:calc(23% - 50%e); left:67%;"><eval input="/Dev/Time/LocalTime/Min" outputFormat="time d MMM" default="" /></div>
""" + shared_elements(39.9) + """
    <!-- 3-hour graph with its axis labels (ticks fixed; the band follows Low / High) -->
    <div style="top:58.8%; left:21.5%; width:66.1%; height:23.6%;">
      <object id="graph" type="canvas" build="ctx => drawGraph(ctx)" style="width:100%; height:100%;" />
    </div>
    <div id="y0" class="sp-t-s" style="top:calc(60.5% - 50%e); left:calc(20.6% - 100%e); text-align:right;">13.9</div>
    <div id="y1" class="sp-t-s" style="top:calc(67.7% - 50%e); left:calc(20.6% - 100%e); text-align:right;">10</div>
    <div id="y2" class="sp-t-s" style="top:calc(79% - 50%e); left:calc(20.6% - 100%e); text-align:right;">3.9</div>
    <div class="sp-t-s p-hc" style="top:calc(85% - 50%e); left:calc(22.3% - 50%e);">-3h</div>
    <div class="sp-t-s p-hc" style="top:calc(85% - 50%e); left:calc(43.8% - 50%e);">-2h</div>
    <div class="sp-t-s p-hc" style="top:calc(85% - 50%e); left:calc(65.2% - 50%e);">-1h</div>

  </div>
</uiView>
"""

def page(intro, script, activate, other, body, daily):
    for part in (script, activate):
        assert '"' not in part, 'double quote inside a template script'
    # Daily-only lines in SHARED: kept (markers dropped) or cut out.
    shared = (re.sub(r' *//\[/?daily\][^\n]*\n', '', SHARED) if daily
              else re.sub(r' *//\[daily\].*?//\[/daily\]\n', '', SHARED, flags=re.S))
    return ('<uiView\n  onLoad="\n' + intro + shared + script + '  "\n  onActivate="' + activate +
            '  "\n  onDeactivate="systemEvent(\'NSG a-\');"\n>\n' + BUTTON.format(other=other) + body)

open(os.path.join(APP, 'q.html'), 'w').write(page("""    // Sport layout: glucose, heart rate, pace or speed.
    // Generated by tests/templates/make.py together with daily.html, which
    // shares the glucose, age and pump code; edit it there. Every function,
    // array and string here stays in memory while the view is shown (comments
    // are free: the build strips them).
""", SPORT_SCRIPT, SPORT_ACTIVATE, 'daily', SPORT_BODY, False))
open(os.path.join(APP, 'daily.html'), 'w').write(page("""    // Daily layout: glucose with the clock, date, battery, IOB/COB and a
    // 3-hour graph, for an all-day exercise until Suunto allows third-party
    // watch faces. Generated by tests/templates/make.py together with
    // q.html; edit it there. Only the template on screen takes up memory.
""", DAILY_SCRIPT, DAILY_ACTIVATE, 'sport', DAILY_BODY, True))
print('wrote q.html and daily.html')
