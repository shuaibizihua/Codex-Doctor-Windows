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
    report: { mode, rows, tool: '0.2.0', from: '0.166.0', to: '0.167.0', skipped: 1 },
    markdown: 'Issue draft'
  });
  vm.runInNewContext(source, { document, navigator: { language: 'en-US' } });
  return elements;
}
function testFailureWithUnknownBaseline() {
  const report = renderReport('compare', [
    { id: 'mcp.config', before: 'unknown', status: 'fail', change: 'unknown' },
    { id: 'system.disk', before: 'missing', status: 'ok', change: 'added' }
  ]);
  const visibleIds = () => report.rows.children.slice(1).map(row => row.children[0].children[1].textContent);
  assert.deepEqual(report.stats.children.map(metric => metric.children[1].textContent),
    ['02', '00', '00', '02'], 'An unknown baseline cannot establish a regression');
  report.filters.children[1].onclick();
  assert.deepEqual(visibleIds(), ['mcp.config'], 'The current failure still needs attention');
  report.filters.children[2].onclick();
  assert.deepEqual(visibleIds(), ['system.disk'], 'Only the newly added check has a known change');
}
async function test() {
  testFailureWithUnknownBaseline();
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
  const env = renderReport('local',[
    {id:'mcp.server.12.node_path',status:'fail',summary:'Runtime file missing. Check the configured path after updates.'},
    {id:'mcp.server.3.cli_path',status:'ok',summary:'Runtime file exists. Version and launch not verified.'},
    {id:'windows.cli_override.user',status:'unknown',summary:'CLI override not verified. Only absolute local files are checked.'}
  ]);
  assert.match(env.rows.children[1].children[0].children[0].textContent,/12 · NODE_REPL_NODE_PATH/);
  env.lang.onclick();
  assert.match(env.rows.children[1].children[0].children[2].textContent,/未找到依赖/);
  assert.match(env.rows.children[2].children[0].children[0].textContent,/3 · CODEX_CLI_PATH/);
  assert.match(env.rows.children[3].children[0].children[0].textContent,/当前用户/);
  console.log('Report rendering, filters, language, modal and clipboard fallback passed.');
}
test().catch(err => { console.error(err); process.exitCode = 1; });
