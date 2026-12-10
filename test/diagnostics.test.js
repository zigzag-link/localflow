'use strict';
// The firewall verdict shown in the app, from what Windows reports (Action 2 = allow, 4 = block).
const assert = require('assert');
const { analyze } = require('../src/diagnostics');

const verdict = (NetworkCategory, ...rules) => analyze({ rules: rules.map(([Action, Profile]) => ({ Enabled: 1, Direction: 1, Action, Profile })), nets: [{ InterfaceAlias: 'Wi-Fi', NetworkCategory }] }, 'Wi-Fi').firewall;
const [PUBLIC, PRIVATE] = [0, 1];

assert.strictEqual(verdict(PUBLIC, [2, 3]), 'missing', 'a rule for domain and private does not cover public');
assert.strictEqual(verdict(PRIVATE, [2, 3]), 'ok');
assert.strictEqual(verdict(PUBLIC, [2, 0]), 'ok', 'Windows reports a rule for all networks (the Store package has these) as 0');
assert.strictEqual(verdict(PUBLIC, [2, 0], [4, 4]), 'blocked');
console.log('ALL OK');
