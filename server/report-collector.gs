/**
 * Jukto problem-report collector — a Google Apps Script web app.
 *
 * Jukto's "Report a Problem" window POSTs one JSON report here (only when the person presses Send Report).
 * Each report becomes one row in the "Reports" sheet of the spreadsheet this script is bound to.
 *
 * Setup (once, ~5 minutes):
 *   1. Create a Google Sheet (e.g. "Jukto reports"), then Extensions → Apps Script.
 *   2. Replace Code.gs with this file and save.
 *   3. Deploy → New deployment → type "Web app": Execute as "Me", Who has access "Anyone". Deploy, allow access.
 *   4. Copy the web-app URL (https://script.google.com/macros/s/…/exec) into JuktoConstants.reportEndpoint.
 * After editing this script, use Deploy → Manage deployments → Edit → Version: New version (the URL stays the same).
 */
const SHEET = 'Reports';
const MAX_CELL = 49000;            // a Google Sheets cell holds at most 50,000 characters
const MAX_PER_MINUTE = 30;         // simple flood guard: the URL is public inside the app

const COLUMNS = ['received', 'reportID', 'version', 'build', 'variant', 'macOS', 'model', 'cpu', 'rosetta',
                 'memoryGB', 'locale', 'components', 'comment', 'contact', 'crashName', 'crashSummary',
                 'events', 'crashLog', 'status'];

function doPost(e) {
  try {
    const cache = CacheService.getScriptCache();
    const minute = 'n' + Math.floor(Date.now() / 60000);
    const n = Number(cache.get(minute) || 0);
    if (n >= MAX_PER_MINUTE) return reply({ ok: false, error: 'busy' });
    cache.put(minute, String(n + 1), 120);

    const raw = (e && e.postData && e.postData.contents) || '';
    if (raw.length > 400000) return reply({ ok: false, error: 'too large' });
    const r = JSON.parse(raw);
    if (r.app !== 'Jukto' || !r.reportID) return reply({ ok: false, error: 'not a Jukto report' });

    const sheet = getSheet();
    // The same report sent twice (double click, retry) is stored once.
    const ids = sheet.getRange(1, 2, Math.max(sheet.getLastRow(), 1), 1).getValues().flat();
    if (ids.indexOf(String(r.reportID)) === -1) {
      sheet.appendRow(COLUMNS.map(function (c) {
        if (c === 'received') return new Date();
        if (c === 'status') return 'new';
        // "1.3.0" would otherwise be read as a date: version and build are always text
        if (c === 'version' || c === 'build') return "'" + clean(r[c]).replace(/^'/, '');
        return clean(r[c]);
      }));
    }
    return reply({ ok: true });
  } catch (err) {
    return reply({ ok: false, error: String(err).slice(0, 200) });
  }
}

function doGet() { return reply({ ok: true, service: 'jukto-reports' }); }

function getSheet() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sheet = ss.getSheetByName(SHEET);
  if (!sheet) {
    sheet = ss.insertSheet(SHEET);
    sheet.appendRow(COLUMNS);
    sheet.setFrozenRows(1);
  }
  return sheet;
}

function clean(v) {
  if (v === undefined || v === null) return '';
  let s = typeof v === 'string' ? v : String(v);
  if (/^[=+\-@]/.test(s)) s = "'" + s;          // never let a report be read as a spreadsheet formula
  return s.length > MAX_CELL ? s.slice(0, MAX_CELL) + '\n… (cut)' : s;
}

function reply(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}
