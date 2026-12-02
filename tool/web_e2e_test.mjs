#!/usr/bin/env node
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.frag': 'text/plain; charset=utf-8',
};

function detectBaseHref(indexHtml) {
  const match = indexHtml.match(/<base\s+href="([^"]+)"/i);
  if (!match) return '/';
  let base = match[1].trim();
  if (!base.startsWith('/')) base = `/${base}`;
  if (!base.endsWith('/')) base = `${base}/`;
  return base;
}

function resolveSafeFile(webRoot, baseHref, rawUrl) {
  let pathname = '/';
  try {
    const parsed = new URL(rawUrl, 'http://127.0.0.1');
    pathname = decodeURIComponent(parsed.pathname);
  } catch {
    return null;
  }

  let rel = pathname;
  if (baseHref !== '/') {
    if (pathname === baseHref.slice(0, -1)) {
      rel = '/';
    } else if (pathname.startsWith(baseHref)) {
      rel = pathname.slice(baseHref.length - 1);
    } else {
      return { notMounted: true };
    }
  }

  rel = rel.replace(/^\/+/, '');
  if (!rel) rel = 'index.html';

  const candidate = path.resolve(webRoot, rel);
  if (candidate !== webRoot && !candidate.startsWith(webRoot + path.sep)) {
    return null;
  }

  if (fs.existsSync(candidate) && fs.statSync(candidate).isFile()) {
    return { filePath: candidate };
  }
  return { missing: true };
}

function startStaticServer(webRoot, baseHref) {
  return new Promise((resolve, reject) => {
    const server = http.createServer((req, res) => {
      if (req.method !== 'GET' && req.method !== 'HEAD') {
        res.writeHead(405, { 'Content-Type': 'text/plain; charset=utf-8' });
        res.end('Method Not Allowed');
        return;
      }

      if (baseHref !== '/' && (req.url === '/' || req.url === '')) {
        res.writeHead(302, { Location: baseHref });
        res.end();
        return;
      }

      const resolved = resolveSafeFile(webRoot, baseHref, req.url || '/');
      if (!resolved) {
        res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
        res.end('Forbidden');
        return;
      }
      if (resolved.notMounted || resolved.missing) {
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
        res.end('Not Found');
        return;
      }

      const ext = path.extname(resolved.filePath).toLowerCase();
      const mime = MIME_TYPES[ext] || 'application/octet-stream';
      const body = fs.readFileSync(resolved.filePath);
      res.writeHead(200, {
        'Content-Type': mime,
        'Content-Length': String(body.length),
        'Cache-Control': 'no-store',
      });
      if (req.method === 'HEAD') {
        res.end();
        return;
      }
      res.end(body);
    });

    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      assert(addr && typeof addr === 'object', 'Expected TCP server address');
      resolve({ server, port: addr.port });
    });
  });
}

async function loadPlaywright() {
  try {
    return await import('playwright');
  } catch {
    return await import('playwright-core');
  }
}

function findBrowserExecutable() {
  const envPath = process.env.PLAYWRIGHT_EXECUTABLE_PATH?.trim();
  if (envPath && fs.existsSync(envPath)) return envPath;
  const candidates = [
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
  ];
  return candidates.find((p) => fs.existsSync(p));
}

async function readSemanticsLabels(page) {
  try {
    return await page.evaluate(() =>
      Array.from(document.querySelectorAll('flt-semantics'))
        .map((el) => (el.getAttribute('aria-label') || el.textContent || '').trim())
        .filter(Boolean),
    );
  } catch {
    return [];
  }
}

async function waitForSemanticsAndLabel(page, substrings, timeoutMs = 30000) {
  const deadline = Date.now() + timeoutMs;
  let lastLabels = [];

  while (Date.now() < deadline) {
    const placeholder = page.locator('flt-semantics-placeholder').first();
    if ((await placeholder.count()) > 0 && (await page.locator('flt-semantics').count()) === 0) {
      try {
        await placeholder.dispatchEvent('click');
        await page.waitForTimeout(400);
      } catch {
        // Retry if semantics host is still hydrating
      }
    }

    lastLabels = await readSemanticsLabels(page);
    const joined = lastLabels.join(' | ');
    if (substrings.some((s) => joined.includes(s))) {
      return lastLabels;
    }
    await page.waitForTimeout(250);
  }

  throw new Error(
    `Timed out waiting for semantics matching [${substrings.join(', ')}]. Seen (${lastLabels.length} nodes): ${lastLabels.slice(0, 15).join(' | ')}`,
  );
}

async function clickSemanticNode(page, predicate) {
  const snapshot = await page.evaluate(() =>
    Array.from(document.querySelectorAll('flt-semantics')).map((el, index) => ({
      index,
      label: (el.getAttribute('aria-label') || el.textContent || '').trim(),
      childCount: el.querySelectorAll('flt-semantics').length,
    })),
  );
  let best = null;
  for (const node of snapshot) {
    if (!node.label || !predicate(node.label)) continue;
    if (
      !best ||
      node.childCount < best.childCount ||
      (node.childCount === best.childCount && node.label.length < best.label.length)
    ) {
      best = node;
    }
  }
  if (!best) return null;
  await page
    .locator('flt-semantics')
    .nth(best.index)
    .dispatchEvent('click', { timeout: 5000 });
  return best.label;
}

async function run() {
  const buildDir = path.resolve(process.argv[2] || 'build/web');
  const indexFile = path.join(buildDir, 'index.html');
  assert(
    fs.existsSync(indexFile),
    `Compiled Flutter Web bundle missing at ${indexFile}`,
  );

  const indexHtml = fs.readFileSync(indexFile, 'utf8');
  assert(
    indexHtml.includes('http-equiv="Content-Security-Policy"'),
    'Expected Content-Security-Policy meta tag in index.html',
  );
  assert(
    !indexHtml.includes("'unsafe-eval'"),
    'Strict CSP must not allow unsafe-eval in index.html',
  );

  const baseHref = detectBaseHref(indexHtml);
  const { server, port } = await startStaticServer(buildDir, baseHref);
  const origin = `http://127.0.0.1:${port}`;
  const appUrl = `${origin}${baseHref}`;

  let browser;
  try {
    // 1. Verify PWA bundle & sqlite3.wasm MIME headers over loopback HTTP
    for (const rel of [
      'manifest.json',
      'flutter_bootstrap.js',
      'sqlite3.wasm',
      'drift_worker.js',
    ]) {
      const res = await fetch(`${appUrl}${rel}`);
      assert.equal(res.status, 200, `Expected HTTP 200 for ${rel}`);
      const bytes = await res.arrayBuffer();
      assert(bytes.byteLength > 0, `Expected non-empty payload for ${rel}`);
      if (rel === 'sqlite3.wasm') {
        assert(
          (res.headers.get('content-type') || '').includes('application/wasm'),
          `Expected application/wasm for sqlite3.wasm`,
        );
      }
      if (rel === 'manifest.json') {
        const manifest = JSON.parse(Buffer.from(bytes).toString('utf8'));
        assert(
          String(manifest.name || '').includes('Ministério Pessoal'),
          `Unexpected manifest name: ${manifest.name}`,
        );
      }
    }

    const pw = await loadPlaywright();
    const chromium = pw.chromium;
    const executablePath = findBrowserExecutable();
    const launchOptions = {
      headless: true,
      args: [
        '--no-sandbox',
        '--disable-dev-shm-usage',
        '--use-gl=angle',
        '--use-angle=swiftshader',
        '--enable-unsafe-swiftshader',
      ],
    };
    if (
      process.env.PLAYWRIGHT_EXECUTABLE_PATH ||
      (!process.env.CI && executablePath)
    ) {
      launchOptions.executablePath = executablePath;
    }

    browser = await chromium.launch(launchOptions);
    const context = await browser.newContext({
      viewport: { width: 1280, height: 800 },
    });
    const page = await context.newPage();

    const pageErrors = [];
    const localConsoleErrors = [];
    const localHttpFailures = [];
    const observedResponses = new Set();

    page.on('pageerror', (err) => {
      pageErrors.push(err?.stack || err?.message || String(err));
    });
    page.on('console', (msg) => {
      if (msg.type() !== 'error') return;
      const text = msg.text();
      const locUrl = msg.location()?.url || '';
      if (!locUrl || locUrl.startsWith(origin)) {
        if (
          !text.includes('fonts.gstatic') &&
          !text.includes('fonts.googleapis')
        ) {
          localConsoleErrors.push(`${text} (${locUrl})`);
        }
      }
    });
    page.on('response', (res) => {
      if (res.url().startsWith(origin)) {
        observedResponses.add(`${res.status()} ${new URL(res.url()).pathname}`);
        if (res.status() >= 400) {
          localHttpFailures.push(`${res.status()} ${res.url()}`);
        }
      }
    });
    page.on('requestfailed', (req) => {
      if (req.url().startsWith(origin)) {
        const reason = req.failure()?.errorText || 'unknown';
        // Chromium cancels in-flight worker probes (Drift SharedWorker/DedicatedWorker teardown)
        // and background ServiceWorker precache requests across page.reload() with net::ERR_ABORTED.
        // We assert explicit HTTP 200 delivery of sqlite3.wasm, drift_worker.js and flutter_bootstrap.js
        // via observedResponses before reload, while failing here on any real network error.
        if (reason !== 'net::ERR_ABORTED') {
          localHttpFailures.push(`FAILED ${req.url()}: ${reason}`);
        }
      }
    });

    console.log(`Navigating headless Chromium to ${appUrl} ...`);
    await page.goto(appUrl, { waitUntil: 'domcontentloaded', timeout: 30000 });

    const pageTitle = await page.title();
    assert(
      pageTitle.includes('Ministério Pessoal'),
      `Unexpected page title: ${pageTitle}`,
    );

    await page
      .locator('flutter-view, flt-glass-pane')
      .first()
      .waitFor({ state: 'attached', timeout: 30000 });

    // Wait for AuthSplash offline gate or authenticated main shell
    const bootLabels = await waitForSemanticsAndLabel(page, [
      'Continuar em Modo Offline',
      'Hoje',
      'Estudos',
    ]);
    assert(
      !bootLabels.join(' | ').includes('Erro crítico de armazenamento'),
      `Fatal persistence screen appeared on boot: ${bootLabels.join(' | ')}`,
    );

    if (bootLabels.join(' | ').includes('Continuar em Modo Offline')) {
      const clickedOffline = await clickSemanticNode(page, (label) =>
        label.includes('Continuar em Modo Offline'),
      );
      assert(clickedOffline, 'Expected Offline Mode entry button');
      await waitForSemanticsAndLabel(page, ['Hoje', 'Estudos'], 25000);
    }

    // Exercise navigation across live Flutter Web views (Hoje -> Estudos -> Mais/Ajustes)
    const clickedStudies = await clickSemanticNode(
      page,
      (label) => label === 'Estudos' || label.startsWith('Estudos\n'),
    );
    assert(clickedStudies, 'Expected Estudos tab in NavigationBar/Rail');
    // Wait until Drift WebAssembly DB finishes opening & renders real query state
    const studiesLabels = await waitForSemanticsAndLabel(
      page,
      ['Nenhum estudo bíblico', 'estudo correspondente', 'Novo Estudo'],
      25000,
    );
    assert(
      !studiesLabels.join(' | ').includes('Erro crítico de armazenamento'),
      'Fatal persistence screen appeared after navigating to Estudos',
    );
    await page.waitForLoadState('networkidle', { timeout: 10000 }).catch(() => {});

    // Confirm browser actually fetched flutter_bootstrap.js, sqlite3.wasm and drift_worker.js cleanly (HTTP 200)
    const responseList = Array.from(observedResponses);
    for (const requiredAsset of ['flutter_bootstrap.js', 'sqlite3.wasm', 'drift_worker.js']) {
      assert(
        responseList.some((r) => r.includes('200') && r.includes(requiredAsset)),
        `Expected ${requiredAsset} HTTP 200 in browser responses before reload; got: ${responseList.join(', ')}`,
      );
    }

    // Reload page cleanly and confirm rehydration under strict CSP without errors
    await page.reload({ waitUntil: 'domcontentloaded', timeout: 30000 });
    await page
      .locator('flutter-view, flt-glass-pane')
      .first()
      .waitFor({ state: 'attached', timeout: 30000 });
    const reloadedLabels = await waitForSemanticsAndLabel(page, [
      'Continuar em Modo Offline',
      'Hoje',
      'Estudos',
    ]);
    await page.waitForLoadState('networkidle', { timeout: 10000 }).catch(() => {});
    assert(
      reloadedLabels.length > 0,
      'Expected populated semantics tree after reload',
    );

    assert.deepEqual(
      pageErrors,
      [],
      `Uncaught browser page errors detected: ${pageErrors.join(' ; ')}`,
    );
    assert.deepEqual(
      localConsoleErrors,
      [],
      `Same-origin browser console.error detected: ${localConsoleErrors.join(' ; ')}`,
    );
    assert.deepEqual(
      localHttpFailures,
      [],
      `Same-origin HTTP/asset failures detected: ${localHttpFailures.join(' ; ')}`,
    );

    console.log(
      `PASS: Real Chromium Web E2E verified at ${appUrl} (${reloadedLabels.length} semantic nodes after reload, strict CSP intact, offline boot + Estudos navigation + clean reload, 0 errors).`,
    );
  } finally {
    if (browser) await browser.close();
    await new Promise((resolve) => server.close(resolve));
  }
}

run().catch((err) => {
  console.error('WEB E2E FAILED:', err);
  process.exit(1);
});
