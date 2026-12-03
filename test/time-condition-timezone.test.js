/**
 * A time condition is evaluated by Asterisk, so "09:00-17:00 mon-fri" means
 * nothing until something says 09:00 where. The generated line used to carry no
 * zone at all: the switch's own clock decided, which is why pbx_timezone could
 * read UTC for weeks with no visible effect — and would have become a five-hour
 * error the day the engine stopped running America/New_York.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

process.env.DATA_DIR = mkdtempSync(join(tmpdir(), 'ac-tctz-'));
const { ensureSchema, getDb, setSetting } = await import('../server/db.js');
const { generateConfigs } = await import('../server/asterisk.js');

ensureSchema();
const db = getDb();

const RANGES = JSON.stringify([{ days: 'mon-fri', start: '09:00', end: '17:00' }]);

/** A time condition on its own group, so each test reads one line. */
function addCondition(number, timezone) {
  const group = db
    .prepare('INSERT INTO time_groups (name, ranges, timezone) VALUES (?, ?, ?)')
    .run(`Group ${number}`, RANGES, timezone);
  db.prepare(
    `INSERT INTO time_conditions
       (number, name, time_group, match_type, true_destination_type, true_destination,
        false_destination_type, false_destination, enabled)
     VALUES (?, ?, ?, 'all', 'ivr', '7000', 'announcement', '9000', 1)`
  ).run(number, `Condition ${number}`, String(group.lastInsertRowid));
}

function extensions() {
  return generateConfigs().files.find((f) => f.name === 'extensions.conf').content;
}

function contextFor(number) {
  const ext = extensions();
  const start = ext.indexOf(`[timecondition-${number}]`);
  assert.notEqual(start, -1, `context for ${number} should be generated`);
  return ext.slice(start, ext.indexOf('\n\n', start));
}

test("a time group's own zone is written into GotoIfTime", () => {
  addCondition(8101, 'America/New_York');
  assert.match(
    contextFor(8101),
    /GotoIfTime\(09:00-17:00,mon-fri,\*,\*,America\/New_York\?tc-match\)/
  );
});

test('a group set to "system" inherits pbx_timezone', () => {
  setSetting('pbx_timezone', 'America/Chicago');
  addCondition(8102, 'system');
  assert.match(contextFor(8102), /,\*,America\/Chicago\?tc-match\)/);
});

test('a group with no zone at all still gets the setting', () => {
  setSetting('pbx_timezone', 'America/Denver');
  addCondition(8103, '');
  assert.match(contextFor(8103), /,\*,America\/Denver\?tc-match\)/);
});

test('two groups in different zones produce different lines', () => {
  addCondition(8104, 'Europe/London');
  assert.match(contextFor(8104), /,\*,Europe\/London\?tc-match\)/);
  assert.doesNotMatch(contextFor(8101), /Europe\/London/);
});

test('a zone Asterisk cannot resolve is dropped and reported, not written through', () => {
  setSetting('pbx_timezone', 'Not/AZone');
  addCondition(8105, 'system');

  const config = generateConfigs();
  const ext = config.files.find((f) => f.name === 'extensions.conf').content;
  // Four arguments: without a zone Asterisk uses the switch's clock, which is
  // the old behaviour and still valid dialplan.
  assert.match(ext, /GotoIfTime\(09:00-17:00,mon-fri,\*,\*\?tc-match\)/);
  assert.ok(
    config.warnings.some((w) => /timezone/i.test(w)),
    `expected a warning, got: ${config.warnings.join(' | ')}`
  );
});

test('UTC is a real zone, so it is kept rather than treated as unset', () => {
  setSetting('pbx_timezone', 'UTC');
  addCondition(8106, 'system');
  assert.match(contextFor(8106), /,\*,UTC\?tc-match\)/);
});
