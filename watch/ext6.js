// ---------------------------------------------------------------------------
// Glucose Trace -- ext6.js
// Post-workout summary: avg / min / max glucose in the phone's unit and the
// time in range (Low-High), from main.js's stats
// [samples, sum, min, max (mg/dL), samples in range].
//
// Loaded from main.js's getSummaryOutputs via loadExt(6) once, after the
// workout, then freed.
// ---------------------------------------------------------------------------
function(stats, mmol, inUnit) {
  var f = mmol ? 'OneDecimal_Fourdigits' : 'Count_Threedigits';
  var u = mmol ? 'mmol/L' : 'mg/dL';
  return [
    { id: 'gAvg', name: 'Avg glucose',   format: f, value: inUnit(stats[1] / stats[0], mmol), postfix: u },
    { id: 'gMin', name: 'Min glucose',   format: f, value: inUnit(stats[2], mmol), postfix: u },
    { id: 'gMax', name: 'Max glucose',   format: f, value: inUnit(stats[3], mmol), postfix: u },
    { id: 'gTir', name: 'Time in range', format: 'Count_Threedigits', value: Math.round(stats[4] * 100 / stats[0]), postfix: '%' }
  ];
}
