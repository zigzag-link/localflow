'use strict';
// Windows connection diagnostics: firewall rule + network profile. Parsing is pure so it can be tested anywhere.
const { execFile } = require('child_process');

const BIT = { 0: 4, 1: 2, 2: 1 }; // NetworkCategory (Public, Private, Domain) -> firewall profile bit
const CATEGORY_NAME = { 0: 'public', 1: 'private', 2: 'domain' };

const covers = (profile, bit) => profile === 0 || profile === 2147483647 || (Number(profile) & bit) !== 0;
const asArray = (v) => (Array.isArray(v) ? v : v == null ? [] : [v]);

// data = { rules: [{Enabled,Direction,Action,Profile}], nets: [{InterfaceAlias,NetworkCategory}] }
function analyze(data, iface) {
  if (!data) return { firewall: 'unknown', category: null };
  const nets = asArray(data.nets);
  const rules = asArray(data.rules).filter((r) => r && r.Enabled === 1 && r.Direction === 1);
  const net = nets.find((n) => n.InterfaceAlias === iface);
  if (!net) return { firewall: 'unknown', category: null };
  const bit = BIT[net.NetworkCategory];
  if (!bit) return { firewall: 'unknown', category: null };
  const category = CATEGORY_NAME[net.NetworkCategory];
  if (rules.some((r) => r.Action === 4 && covers(r.Profile, bit))) return { firewall: 'blocked', category };
  if (rules.some((r) => r.Action === 2 && covers(r.Profile, bit))) return { firewall: 'ok', category };
  return { firewall: 'missing', category };
}

function powershell(script, timeout = 15000) {
  return new Promise((resolve) => {
    execFile('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script], { timeout, windowsHide: true }, (err, stdout) => resolve(err ? null : String(stdout).trim()));
  });
}

const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

async function readFirewall(exe) {
  if (process.platform !== 'win32') return null;
  const out = await powershell(`
    $exe = ${q(exe)}
    $rules = @(Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue | Where-Object { $_.Program -eq $exe } | Get-NetFirewallRule -ErrorAction SilentlyContinue | Select-Object Enabled,Direction,Action,Profile)
    $nets = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Select-Object InterfaceAlias,NetworkCategory)
    @{ rules = $rules; nets = $nets } | ConvertTo-Json -Compress -Depth 4`);
  if (!out) return null;
  try { return JSON.parse(out); } catch { return null; }
}

async function health(exe, iface) {
  return { ...analyze(await readFirewall(exe), iface), at: Date.now() };
}

// Asks Windows (UAC prompt) to replace any old rules for this program with one allow rule.
function fixFirewall(exe, category) {
  if (process.platform !== 'win32') return Promise.resolve(false);
  const profile = category === 'public' ? 'Private,Domain,Public' : 'Private,Domain';
  const inner = `
    $exe = ${q(exe)}
    Get-NetFirewallApplicationFilter | Where-Object { $_.Program -eq $exe } | Get-NetFirewallRule | Remove-NetFirewallRule
    New-NetFirewallRule -DisplayName 'LocalFlow' -Direction Inbound -Action Allow -Program $exe -Profile ${profile} | Out-Null`;
  const encoded = Buffer.from(inner, 'utf16le').toString('base64');
  return new Promise((resolve) => {
    execFile('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
      `try { Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile','-EncodedCommand','${encoded}'; exit 0 } catch { exit 1 }`],
    { timeout: 120000, windowsHide: true }, (err) => resolve(!err));
  });
}

module.exports = { analyze, health, fixFirewall, readFirewall };
