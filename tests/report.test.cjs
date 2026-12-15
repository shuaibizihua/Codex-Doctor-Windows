// Run the report's inline view code with a minimal DOM. No packages or network.
'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const assert = require('node:assert/strict');
const html = fs.readFileSync(path.join(__dirname, '..', 'src', 'report.html'), 'utf8');
const source = html.match(/<script>([\s\S]*?)<\/script>/)[1];
class Element {
  constructor() { this.textContent = ''; this.children = []; }
  append(...items) { this.children.push(...items); }
  replaceChildren(...items) { this.children = items; }
  setAttribute(key, v) { this[key] = v; }
  querySelector() { return this.children.find(x => x['aria-pressed'] === 'true'); }
  focus() { this.focused = true; }
  select() { this.selected = true; }
  showModal() { this.open = true; }
  close() { this.open = false; }
}
function renderReport(mode, rows) {
  const elements = Object.fromEntries([...html.matchAll(/ id="([\w-]+)"/g)].map(m => [m[1], new Element()]));
  const document = {
    documentElement: new Element(),
    getElementById: id => elements[id],
    createElement: () => new Element(),
    createTextNode: text => ({ textContent: text })
  };
  elements.payload.textContent = JSON.stringify({
    report: { mode, rows, tool: '0.1.0', from: '0.166.0', to: '0.167.0', skipped: 1 },
    markdown: 'Issue draft'
  });
  vm.runInNewContext(source, { document, navigator: { language: 'en-US' } });
  return elements;
}
async function test() {
  const comparison = renderReport('compare', [
    { id: 'mcp.config', status: 'ok', before: 'warning', change: 'improved' },
    { id: 'network.websocket_reachability', status: 'fail', before: 'ok', change: 'regressed' },
    { id: 'runtime.search', status: 'missing', before: 'ok', change: 'removed' },
    { id: 'installation', status: 'ok', before: 'ok', change: 'unchanged' }
  ]);
  assert.equal(comparison.rows.children.length, 5);
  assert.equal(comparison.rows.children[1].children[0].children[1].textContent, 'network.websocket_reachability');
  assert.deepEqual(comparison.stats.children.map(x => x.children[1].textContent), ['04','01','01','01']);
  comparison.filters.children[1].onclick();
  assert.equal(comparison.rows.children.length, 2);
  comparison.filters.children[2].onclick();
  assert.equal(comparison.rows.children.length, 4);
  comparison.lang.onclick();
  assert.equal(comparison.headline.textContent, '诊断报告对比');
  comparison.preview.onclick();
  assert.equal(comparison.dialog.open, true);
  await comparison.copy.onclick();
  assert.equal(comparison.md.selected, true);
  assert.equal(comparison.md.value, 'Issue draft');
  comparison.close.onclick();
  assert.equal(comparison.dialog.open, false);
  for (const mode of ['local','inspect']) {
    const doc = renderReport(mode,[{ id:'mcp.server.1', status:'unknown', summary:'Disabled server. Check skipped.' }]);
    doc.lang.onclick();
    doc.filters.children[1].onclick();
    assert.equal(doc.empty.hidden, false);
    doc.filters.children[2].onclick();
    assert.equal(doc.rows.children.length, 2);
    assert.equal(doc.empty.hidden, true);
  }
  console.log('Report rendering, filters, language, modal and clipboard fallback passed.');
}
test().catch(err => { console.error(err); process.exitCode = 1; });
