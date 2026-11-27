// ---------------------------------------------------------------------------
// Glucose Trace -- ext1.js
// BLE connection steps, by main.js state:
//   0  connect to the Glucose Trace bridge peripheral (returns the connection)
//   1  register the notification characteristic
//   4  enable its notifications
// Each step answers with a BLE event (100 / 107 / 109, or a failure) that
// main.js's bleEventHandler turns into the next state.
//
// Loaded from main.js via loadExt(1) for each step, then freed (main.js sets
// ext = undefined): these run once per connection, so none of it needs to
// stay in memory during the workout.
//
// Service:        F17F3300-386E-46B5-A72A-C2FC31F7A639  (little-endian)
// Characteristic: 7FF01101-9D5B-4569-950A-63A16B8B6B56  (little-endian;
//                 protocol v6, see PROTOCOL.md)
// charId == 0 (framework convention for notification characteristics)
// ---------------------------------------------------------------------------
function(step, connection, evHandler) {
  var svc = [0x39,0xA6,0xF7,0x31,0xFC,0xC2,0x2A,0xA7,0xB5,0x46,0x6E,0x38,0x00,0x33,0x7F,0xF1];
  if (step == 0) {
    // Search from both partial (6) and complete (7) lists of 128-bit UUIDs
    return appConn.connect(enabledZappId, evHandler, [6].concat(svc), [7].concat(svc));
  }
  if (step == 1) {
    appConn.regUuid(connection, 0, svc,
      [0x56,0x6B,0x8B,0x6B,0xA1,0x63,0x0A,0x95,0x69,0x45,0x5B,0x9D,0x01,0x11,0xF0,0x7F]);
  } else {
    appConn.enaCharNotf(connection, 0);
  }
  return connection;
}
