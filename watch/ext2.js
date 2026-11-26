// ---------------------------------------------------------------------------
// Glucose Trace -- ext2.js
// Layout choice: returns 1 for the Daily layout, 0 for Sport.
//   toggle 0  which layout to show (getUserInterface)
//   toggle 1  switch to the other one (up button held, main.js onEvent):
//             logs 'NSG daily' / 'NSG sport' and reloads the view
// A workout starts on Daily in a quiet sport (walking, yoga, ...: the IDs in
// quietIds, ' id id ... ', from ext5.js) and on Sport otherwise. A switch is
// kept in localStorage 'layout' ('1' daily, '0' sport); ext5.js clears it at
// load, so it lasts one workout.
//
// Loaded from main.js via loadExt(2) when the view is built or the button is
// held, then freed: rare events, so this stays out of memory.
// ---------------------------------------------------------------------------
function(toggle, sport, quietIds) {
  var l = '', daily;
  try { l = localStorage.getItem('layout'); } catch (e) {}
  daily = l ? l == 1 : quietIds.indexOf(' ' + sport + ' ') >= 0;
  if (toggle) {
    daily = !daily;
    try { localStorage.setItem('layout', daily ? '1' : '0'); } catch (e) { systemEvent('NSG lay!'); }
    systemEvent(daily ? 'NSG daily' : 'NSG sport');
    unload('_cm');
  }
  return daily;
}
