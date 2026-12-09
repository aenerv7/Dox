import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import {fileURLToPath} from 'node:url';
import {build} from 'esbuild';

// Firefox has no downloads.onDeterminingFilename, so the handoff has to happen at the
// response stage. These tests boot the real background script with a stubbed desktop
// bridge to prove the browser download survives every rejected handoff.

const {outputFiles} = await build({
  entryPoints: [fileURLToPath(new URL('../../src/background.ts', import.meta.url))],
  bundle: true, write: false, format: 'iife', plugins: [{name: 'fixtures', setup(build) {
    build.onResolve({filter: /\/desktop-bridge$/}, () => ({path: 'desktop', namespace: 'fixture'}));
    build.onResolve({filter: /\/icon-progress$/}, () => ({path: 'icons', namespace: 'fixture'}));
    build.onLoad({filter: /.*/, namespace: 'fixture'}, ({path}) => ({contents: path === 'desktop'
      ? 'export const createDesktopBridge = () => globalThis.desktop'
      : 'export const loadBaseIcons = () => {}; export const updateIconForTasks = () => {}'}));
  }}],
});

const url = 'https://files.example/export';
const pageUrl = 'https://page.example/';
const response = {url, requestId: 'request', type: 'main_frame', method: 'GET', tabId: 1, statusCode: 200,
  originUrl: pageUrl, responseHeaders: [
    {name: 'Content-Disposition', value: 'attachment; filename="report.pdf"'},
    {name: 'Content-Length', value: '1024'},
  ]};

function start({connected = true, reply = async () => ({ok: true}), settings = {}, isFirefox = true} = {}) {
  const tasks = [];
  const cancelled = [];
  const noop = () => {};
  const event = () => ({addListener(listener, filter, extra) { Object.assign(this, {listener, filter, extra}); },
    removeListener: noop});
  const area = {get: async defaults => ({...defaults, ...settings}), set: async values => Object.assign(settings, values)};
  const runtimeUrl = isFirefox ? 'moz-extension://test/' : 'chrome-extension://test/';
  const chrome = {
    alarms: {onAlarm: event()},
    contextMenus: {create: noop, onClicked: event()},
    i18n: {getMessage: key => key},
    runtime: {getManifest: () => ({version: '1', action: {default_popup: 'popup.html'}}), getURL: path => `${runtimeUrl}${String(path ?? '').replace(/^\//, '')}`,
      onInstalled: event(), onSuspend: event(), onMessage: event(), onConnect: event(), id: 'test'},
    action: {openPopup: async () => {}, setBadgeText: async () => {}},
    downloads: {onCreated: event(), onDeterminingFilename: isFirefox ? undefined : event(),
      cancel(id, done) { cancelled.push(id); done(); }, erase(_query, done) { done(); }},
    tabs: {onActivated: event(), onRemoved: event(), onUpdated: event(), query: async () => [], get: async () => ({id: 1, url: pageUrl}),
      sendMessage: noop},
    windows: {WINDOW_ID_NONE: -1, onFocusChanged: event(), getLastFocused: async () => ({focused: true, incognito: false}),
      create: noop, update: noop},
    scripting: {executeScript: async () => {}},
    webNavigation: {onCommitted: event(), onCompleted: event()},
    webRequest: {onCompleted: event(), onErrorOccurred: event(), onSendHeaders: event(), onHeadersReceived: event(),
      onResponseStarted: event(), onBeforeRedirect: event()},
    storage: {local: area, session: area, onChanged: event()},
  };
  const desktop = {
    isReady: () => connected, setInstallType: noop, setupReconnectAlarm: noop, load: async () => {}, open: noop,
    connect: noop, refresh: async () => ({ok: true}), setAutoSelectPort: noop, setToken: async () => ({ok: true}),
    request(payload) {
      if (!connected) {
        settings.pendingTasks = [...(settings.pendingTasks ?? []), payload];
        return Promise.resolve({ok: true, message: 'taskQueued'});
      }
      tasks.push(payload);
      return reply(payload);
    },
  };
  vm.runInNewContext(outputFiles[0].text,
    {chrome, browser: chrome, desktop, URL, self: {setTimeout, clearTimeout}, setTimeout, clearTimeout});
  return {chrome, tasks, cancelled};
}

const settle = async () => {
  for (let i = 0; i < 5; i += 1) { await new Promise(setImmediate); }
};

test('Firefox intercepts the response before a download item exists, only after desktop acceptance', async () => {
  let accept;
  const {chrome, tasks} = start({reply: () => new Promise(resolve => { accept = resolve; })});
  const {listener, filter, extra} = chrome.webRequest.onHeadersReceived;
  assert.equal(typeof listener, 'function', 'Firefox needs a response-stage listener');
  assert.ok(extra.includes('blocking') && extra.includes('responseHeaders'));
  assert.ok(filter.types.includes('main_frame') && filter.types.includes('sub_frame'));

  chrome.webRequest.onSendHeaders.listener({url, requestId: 'request', type: 'main_frame', method: 'GET',
    tabId: 1, originUrl: pageUrl, requestHeaders: [
      {name: 'Cookie', value: 'session=original'}, {name: 'Range', value: 'bytes=0-'},
    ]});
  await settle();

  let settled = false;
  const decision = Promise.resolve(listener(response)).then(result => { settled = true; return result; });
  await new Promise(setImmediate);
  assert.equal(settled, false);
  assert.equal(tasks.length, 1);
  assert.equal(tasks[0].payload.url, url);
  assert.equal(tasks[0].payload.filename, 'report.pdf');
  assert.equal(tasks[0].payload.size, 1024);
  assert.equal(tasks[0].payload.headers.cookie, 'session=original');
  assert.equal(tasks[0].payload.headers.range, undefined);
  assert.equal(tasks[0].payload.supportsRange, true);
  accept({ok: true});
  assert.equal((await decision).cancel, true);
});

for (const [name, options, changes, expectedTasks = 0] of [
  ['bypass', {settings: {bypassTs: Date.now()}}],
  ['takeover disabled', {settings: {shouldTakeDownloads: false}}],
  ['excluded extension', {settings: {skipExtensions: '.PDF'}}],
  ['excluded page domain', {settings: {skipDomains: ['page.example']}}],
  ['below minimum size', {settings: {minTakeSizeKB: 2}}],
  ['unknown size', {settings: {minTakeSizeKB: 1, shouldTakeUnknownSize: false}}, {responseHeaders: response.responseHeaders.slice(0, 1)}],
  ['POST', {}, {method: 'POST'}], ['redirect', {}, {statusCode: 302}],
  ['renderable document', {}, {responseHeaders: [{name: 'Content-Type', value: 'text/html'}]}],
  ['desktop rejection', {reply: async () => ({ok: false})}, {}, 1],
  ['disconnect during handoff', {reply: async () => { throw Error('disconnected'); }}, {}, 1],
]) {
  test(`Firefox leaves the native download alone: ${name}`, async () => {
    const {chrome, tasks} = start(options);
    const result = await chrome.webRequest.onHeadersReceived.listener({...response, ...changes});
    assert.notEqual(result?.cancel, true);
    assert.equal(tasks.length, expectedTasks);
  });
}

test('Firefox hands off to the offline queue before cancelling', async () => {
  const settings = {};
  const {chrome} = start({connected: false, settings});
  assert.equal((await chrome.webRequest.onHeadersReceived.listener(response)).cancel, true);
  assert.equal(settings.pendingTasks.length, 1);
  assert.equal(settings.pendingTasks[0].payload.url, url);
});

test('Firefox does not install the late onCreated fallback', async () => {
  const {chrome} = start({isFirefox: true});
  assert.equal(chrome.downloads.onDeterminingFilename, undefined);
  assert.equal(chrome.downloads.onCreated.listener, undefined);
});

test('Chromium still uses onDeterminingFilename and cancels before the desktop replies', async () => {
  const {chrome, cancelled, tasks} = start({isFirefox: false, reply: async () => ({ok: false})});
  assert.equal(chrome.webRequest.onHeadersReceived.listener, undefined);
  let suggestions = 0;
  chrome.downloads.onDeterminingFilename.listener({id: 7, url, filename: 'report.pdf', referrer: '', totalBytes: 1024},
    () => { suggestions++; });
  await settle();
  assert.equal(tasks.length, 1);
  assert.deepEqual(cancelled, [7]);
  assert.equal(suggestions, 0);
});
