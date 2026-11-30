#!/usr/bin/env node
'use strict';

// Playwright UI smoke test for docker-release-test8.sh.
//
// The python harness (release_test6.py / build_all8.py) only exercises the API, so it never notices a
// broken template, a 404'd asset, or a JS error -- the class of regression that has actually hit the
// squashed and client structures when the UI changes. This drives a real headless browser against each
// already-running structure instead: logs in through the real form, then crawls every page reachable from
// the real #header/#sidebar links (not a hand-picked list -- a bare filename like "artists.php" looks like
// a page but is never actually linked anywhere, and a guessed list goes stale the moment the sidebar
// changes). The top-level sidebar tabs (home/preferences/admin) are AJAX-only buttons with no href, so
// they are clicked for real to reveal their content before harvesting, matching how a user reaches them.
//
// Each visited page is checked for a truncated response (ApplicationRunner swallows render-time exceptions
// and still answers 200, so a missing closing </html> is the only sign), literal PHP fatal/parse error
// text, failed same-origin asset loads, JS console/page errors, and that #header/#sidebar still rendered.
//
// A link needing confirmation (data-confirm) or an exact delete/remove action is skipped rather than
// followed, since this crawl drives real GET navigation, not just reads markup. Everything else is fair
// game because the containers this runs against are rebuilt from a fresh release zip on every run anyway.
//
// usage: node release-smoke.js <baseUrl> <label> <username> <password>
//   baseUrl must already include any structure-specific path prefix (e.g. ".../client" for the client
//   structure), since that is where its user-facing pages live.

const { chromium } = require('playwright');

const ERROR_MARKERS = [
  'Fatal error',
  'Parse error',
  'Uncaught Error',
  'Uncaught TypeError',
  'Uncaught Exception',
];

const SKIPPED_ACTIONS = new Set(['delete', 'confirm_delete', 'remove']);
const MAX_PAGES = 150;
const MIN_PAGES = parseInt(process.env.MIN_PAGES ?? '60', 10);

function isSkippableHref(href) {
  return href === '' || /^(javascript:|#|mailto:|tel:)/i.test(href);
}

async function harvestLinks(page, origin) {
  const raw = await page.locator('#header a[href], #sidebar a[href]').evaluateAll((els) =>
    els.map((a) => ({ href: a.getAttribute('href'), confirm: a.hasAttribute('data-confirm') }))
  );

  const out = [];
  for (const { href, confirm } of raw) {
    if (!href || confirm || isSkippableHref(href)) {
      continue;
    }

    let abs;
    try {
      abs = new URL(href, page.url());
    } catch {
      continue;
    }

    if (abs.origin !== origin || abs.pathname.endsWith('/logout.php')) {
      continue;
    }
    if (SKIPPED_ACTIONS.has(abs.searchParams.get('action') ?? '')) {
      continue;
    }

    out.push(abs.toString());
  }

  return out;
}

async function sidebarSignature(page) {
  return page
    .locator('#sidebar a[href]')
    .evaluateAll((els) => els.map((a) => a.getAttribute('href')).join('|'));
}

async function checkRenderedPage(label, url, page, findings) {
  const html = await page.content();
  if (!html.trim().endsWith('</html>')) {
    findings.push(`[${label}] ${url}: response truncated (no closing </html>)`);
  }
  for (const marker of ERROR_MARKERS) {
    if (html.includes(marker)) {
      findings.push(`[${label}] ${url}: found "${marker}" in page content`);
    }
  }
  if (!(await page.locator('#header').count()) || !(await page.locator('#sidebar').count())) {
    findings.push(`[${label}] ${url}: #header/#sidebar missing (layout did not render)`);
  }
}

async function run(label, baseUrl, username, password) {
  const findings = [];
  const origin = new URL(baseUrl).origin;
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ ignoreHTTPSErrors: true })).newPage();
  page.setDefaultTimeout(20000);

  page.on('console', (msg) => {
    if (msg.type() === 'error') {
      findings.push(`[${label}] console error: ${msg.text()}`);
    }
  });
  page.on('pageerror', (err) => {
    findings.push(`[${label}] page error: ${err.message}`);
  });
  page.on('response', (response) => {
    if (response.status() >= 400 && new URL(response.url()).origin === origin) {
      findings.push(`[${label}] HTTP ${response.status()} loading ${response.url()}`);
    }
  });

  const visited = new Set();

  try {
    await page.goto(`${baseUrl}/login.php`, { waitUntil: 'load' });

    const hasLoginForm =
      (await page.locator('#username').count()) &&
      (await page.locator('#password').count()) &&
      (await page.locator('#loginbutton').count());
    if (!hasLoginForm) {
      findings.push(`[${label}] login form not found at ${baseUrl}/login.php`);
      return { findings, visitedCount: 0 };
    }

    await page.fill('#username', username);
    await page.fill('#password', password);
    await Promise.all([page.waitForNavigation({ waitUntil: 'load' }), page.click('#loginbutton')]);
    await page.waitForTimeout(300);

    if (!(await page.locator('body#main-page').count())) {
      findings.push(`[${label}] login did not reach a logged-in page (stuck on ${page.url()})`);
      return { findings, visitedCount: 0 };
    }

    await page.goto(`${baseUrl}/index.php`, { waitUntil: 'load' });
    await page.waitForTimeout(300);
    visited.add(page.url());
    await checkRenderedPage(label, page.url(), page, findings);

    const queue = await harvestLinks(page, origin);

    // The sidebar's top-level tabs (home/preferences/admin) are AJAX buttons with no href of their own --
    // only the active tab's content exists in the DOM -- so click through each to reveal its real links.
    const tabButtonIds = await page
      .locator('#sidebar-tabs li.sb1 a[id^="sidebar_"]')
      .evaluateAll((els) => els.map((a) => a.id));
    for (const tabButtonId of tabButtonIds) {
      if (tabButtonId === 'sidebar_logout') {
        continue;
      }
      const before = await sidebarSignature(page);
      await page.click('#' + tabButtonId);
      await page
        .waitForFunction(
          (prev) => Array.from(document.querySelectorAll('#sidebar a[href]')).map((a) => a.getAttribute('href')).join('|') !== prev,
          before,
          { timeout: 3000 }
        )
        .catch(() => {});
      await page.waitForLoadState('networkidle').catch(() => {});
      for (const link of await harvestLinks(page, origin)) {
        if (!queue.includes(link)) {
          queue.push(link);
        }
      }
    }

    while (queue.length > 0 && visited.size < MAX_PAGES) {
      const url = queue.shift();
      if (visited.has(url)) {
        continue;
      }
      visited.add(url);

      let response;
      try {
        response = await page.goto(url, { waitUntil: 'load' });
      } catch (err) {
        if (!err.message.includes('ERR_ABORTED')) {
          findings.push(`[${label}] ${url}: navigation failed (${err.message})`);
        }
        continue;
      }
      await page.waitForTimeout(250);

      const contentType = response ? response.headers()['content-type'] ?? '' : '';
      if (!contentType.includes('text/html')) {
        continue;
      }

      await checkRenderedPage(label, url, page, findings);
      for (const link of await harvestLinks(page, origin)) {
        if (!visited.has(link) && !queue.includes(link)) {
          queue.push(link);
        }
      }
    }

    if (queue.length > 0) {
      findings.push(`[${label}] nav crawl stopped at the ${MAX_PAGES}-page cap with ${queue.length} link(s) still unvisited`);
    }
    if (visited.size < MIN_PAGES) {
      findings.push(`[${label}] only ${visited.size} pages crawled, expected at least ${MIN_PAGES} (sidebar tabs likely did not load)`);
    }
  } catch (err) {
    findings.push(`[${label}] exception during run: ${err.message}`);
  } finally {
    await browser.close();
  }

  return { findings, visitedCount: visited.size };
}

async function main() {
  const [baseUrlArg, label, username, password] = process.argv.slice(2);
  if (!baseUrlArg || !label || !username || !password) {
    console.error('usage: node release-smoke.js <baseUrl> <label> <username> <password>');
    process.exit(2);
  }

  const baseUrl = baseUrlArg.replace(/\/$/, '');
  const { findings, visitedCount } = await run(label, baseUrl, username, password);

  if (findings.length === 0) {
    console.log(`PASS [${label}] ${baseUrl} (${visitedCount} pages crawled)`);
    process.exit(0);
  }
  console.log(`FAIL [${label}] ${baseUrl} (${visitedCount} pages crawled)`);
  for (const f of findings) {
    console.log('  ' + f);
  }
  process.exit(1);
}

main();
