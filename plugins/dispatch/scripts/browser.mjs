#!/usr/bin/env node
// A headless browser for Dispatch's tester, built on playwright-core and the
// Chrome or Edge already on the machine. Every run starts its own browser, so
// testers in different worktrees never share one.
//
//   node browser.mjs check                   say whether a browser starts, and the fix if not
//   node browser.mjs install                 install playwright-core under ~/.dispatch/browser
//   node browser.mjs scratch                 make a folder for check scripts and print its path
//   node browser.mjs run <script> [--headed] run a check script and report what it saw
//
// A check script is an .mjs file whose default export is an async function.
// It's called with:
//   person(name)      a new page with its own cookies, so each person signs in on their own
//   url(path)         the path resolved against DISPATCH_URL, the app isolate.sh started
//   shot(page, name)  saves a full-page screenshot beside the script as <name>.png
//   log(...values)    prints a line in the report
// Pages are Playwright pages. run then lists, for each person, console errors,
// uncaught page errors, content security policy violations, failed requests,
// and responses of 400 or more, and ends with RESULT: done, or RESULT: error
// and what the script threw. DISPATCH_STATE_DIR moves ~/.dispatch, and
// DISPATCH_BROWSER names a Chromium-based browser to use instead.
import { spawnSync } from 'node:child_process';
import { mkdtempSync } from 'node:fs';
import { createRequire } from 'node:module';
import { homedir, tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const VERSION = '1.66';
const self = fileURLToPath(import.meta.url);
const home = join(process.env.DISPATCH_STATE_DIR || join(homedir(), '.dispatch'), 'browser');

const firstLine = (text) => String(text ?? '').split('\n')[0].trim();

function usage() {
  console.error('usage: node browser.mjs check | install | scratch | run <script> [--headed]');
  process.exit(2);
}

function loadPlaywright() {
  const require = createRequire(join(home, 'package.json'));
  try {
    const pw = require('playwright-core');
    let version = 'unknown';
    try {
      version = require('playwright-core/package.json').version;
    } catch {}
    return { pw, version };
  } catch {
    return null;
  }
}

const installHint = () => `FIX: node "${self}" install`;

// Chrome, then Edge, then a Chromium that `playwright-core install chromium` downloaded.
async function launch(pw, headed) {
  const tries = process.env.DISPATCH_BROWSER
    ? [{ name: process.env.DISPATCH_BROWSER, executablePath: process.env.DISPATCH_BROWSER }]
    : [
        { name: 'Chrome', channel: 'chrome' },
        { name: 'Edge', channel: 'msedge' },
        { name: "Playwright's Chromium" },
      ];
  const failures = [];
  for (const { name, ...how } of tries) {
    try {
      return { browser: await pw.chromium.launch({ ...how, headless: !headed }), name };
    } catch (error) {
      failures.push(`  ${name}: ${firstLine(error.message)}`);
    }
  }
  throw new Error(`no browser would start:\n${failures.join('\n')}`);
}

async function check() {
  const loaded = loadPlaywright();
  if (!loaded) {
    console.log(`BROWSER: missing playwright-core in ${home}`);
    console.log(installHint());
    return 1;
  }
  try {
    const { browser, name } = await launch(loaded.pw, false);
    const page = await browser.newPage();
    await page.goto('about:blank');
    await browser.close();
    console.log(`BROWSER: ready (${name}, playwright-core ${loaded.version})`);
    return 0;
  } catch (error) {
    console.log('BROWSER: none starts');
    console.log(error.message);
    console.log(
      `FIX: install Google Chrome or Microsoft Edge, or set DISPATCH_BROWSER to a Chromium-based browser, or run "npx playwright-core install chromium" in ${home}`,
    );
    return 1;
  }
}

function install() {
  // One quoted command string: npm is npm.cmd on Windows, which only runs through a shell.
  const result = spawnSync(
    `npm install --prefix "${home}" playwright-core@${VERSION} --no-audit --no-fund --loglevel=error`,
    { shell: true, stdio: 'inherit' },
  );
  if (result.status !== 0) return result.status ?? 1;
  return check();
}

async function run(scriptPath, headed) {
  const loaded = loadPlaywright();
  if (!loaded) {
    console.log(`RESULT: error: playwright-core isn't installed in ${home}`);
    console.log(installHint());
    return 1;
  }
  const script = resolve(scriptPath);
  const where = dirname(script);
  let body;
  try {
    body = (await import(pathToFileURL(script).href)).default;
  } catch (error) {
    console.log(`RESULT: error: couldn't load ${script}: ${firstLine(error.message)}`);
    return 1;
  }
  if (typeof body !== 'function') {
    console.log(`RESULT: error: ${script} has no default export function`);
    return 1;
  }

  const problems = [];
  const watched = new WeakSet();
  const watch = (page, who) => {
    if (watched.has(page)) return;
    watched.add(page);
    page.on('console', (message) => {
      if (message.type() !== 'error') return;
      const source = message.location()?.url;
      problems.push(`[${who}] console error: ${firstLine(message.text())}${source ? ` (${source})` : ''}`);
    });
    page.on('pageerror', (error) => problems.push(`[${who}] page error: ${firstLine(error.message)}`));
    page.on('requestfailed', (request) =>
      problems.push(`[${who}] request failed: ${request.method()} ${request.url()} ${request.failure()?.errorText ?? ''}`.trim()),
    );
    page.on('response', (response) => {
      if (response.status() >= 400)
        problems.push(`[${who}] HTTP ${response.status()}: ${response.request().method()} ${response.url()}`);
    });
  };

  let browser;
  let outcome = 'done';
  try {
    browser = (await launch(loaded.pw, headed)).browser;
    const person = async (name) => {
      const who = String(name);
      const context = await browser.newContext({ ignoreHTTPSErrors: true, viewport: { width: 1280, height: 800 } });
      context.setDefaultTimeout(15_000);
      // Chromium reports content security policy violations as console errors.
      context.on('page', (page) => watch(page, who));
      const page = await context.newPage();
      watch(page, who);
      return page;
    };
    const url = (path = '/') => {
      if (!process.env.DISPATCH_URL)
        throw new Error("DISPATCH_URL isn't set: start the app with isolate.sh start and run this through isolate.sh run");
      return new URL(path, process.env.DISPATCH_URL).href;
    };
    const shot = async (page, name) => {
      const file = join(where, `${name}.png`);
      await page.screenshot({ path: file, fullPage: true });
      console.log(`SHOT ${name}: ${file}`);
      return file;
    };
    const log = (...values) => console.log(`LOG ${values.map((value) => (typeof value === 'string' ? value : JSON.stringify(value))).join(' ')}`);
    await body({ person, url, shot, log });
  } catch (error) {
    outcome = `error: ${firstLine(error.message)}`;
  } finally {
    await browser?.close().catch(() => {});
  }

  console.log(problems.length === 0 ? 'PROBLEMS: none' : 'PROBLEMS:');
  for (const problem of problems) console.log(`- ${problem}`);
  console.log(`RESULT: ${outcome}`);
  return outcome === 'done' ? 0 : 1;
}

const [action, ...rest] = process.argv.slice(2);
let code;
if (action === 'check') code = await check();
else if (action === 'install') code = await install();
else if (action === 'scratch') {
  console.log(mkdtempSync(join(tmpdir(), 'dispatch-browser-')));
  code = 0;
} else if (action === 'run' && rest.length >= 1) {
  code = await run(rest.find((arg) => arg !== '--headed'), rest.includes('--headed'));
} else usage();
process.exit(code);
