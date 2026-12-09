import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import {fileURLToPath} from 'node:url';
import {build} from 'esbuild';

const {outputFiles} = await build({
  entryPoints: [fileURLToPath(new URL('../../src/background/chrome-helpers.ts', import.meta.url))],
  bundle: true, write: false, format: 'iife', globalName: 'helpers',
});

async function open({error, enabled = true, existing = [], focusAvailable = false}) {
  const opened = [];
  const focused = [];
  const chrome = {
    i18n: {getMessage: key => key},
    action: {openPopup: async () => { if (error) { throw Error(error); } }},
    storage: {local: {get: async () => ({shouldOpenPopupOnSent: enabled})}},
    runtime: {getURL: path => `moz-extension://test/${path.replace(/^\//, '')}`, getManifest: () => ({action: {default_popup: 'popup.html'}})},
    tabs: {query: async () => existing, get: async () => null},
    windows: {WINDOW_ID_NONE: -1, getLastFocused: async () => ({focused: true, incognito: false}),
      create: async options => opened.push(options), update: async id => focused.push(id),
      onFocusChanged: focusAvailable ? {addListener() {}, removeListener() {}} : undefined},
  };
  const ctx = vm.createContext({chrome, self: {setTimeout, clearTimeout}});
  vm.runInContext(outputFiles[0].text, ctx);
  await ctx.helpers.openActionPopup();
  return {opened, focused};
}

const gestureError = 'openPopup requires a user gesture';

test('Firefox opens the extension panel when its toolbar requires a gesture', async () => {
  const {opened} = await open({error: gestureError});
  assert.equal(opened[0]?.type, 'popup');
  assert.equal(opened[0].url, 'moz-extension://test/popup.html');
  const {focused} = await open({error: gestureError, existing: [{windowId: 5, incognito: false}]});
  assert.deepEqual(focused, [5]);
});

test('no fallback on success, focus errors or disabled popups', async () => {
  for (const options of [{}, {error: 'window is not focused'}, {enabled: false, error: gestureError}]) {
    assert.deepEqual(await open(options), {opened: [], focused: []});
  }
});
