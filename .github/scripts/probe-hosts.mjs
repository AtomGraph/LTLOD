// Probe whether the browser-harvested sources are reachable from a GitHub-hosted runner:
// for each URL, a plain HTTP GET and a headless-Chromium page load, reporting the status and
// whether the response is a Cloudflare (or other bot) challenge instead of the page.
// It only looks: it never tries to solve or bypass a challenge.
// Usage: node probe-hosts.mjs  (needs `playwright` + its chromium installed)
import { chromium } from 'playwright';

const TARGETS = [
  ['sodra index', 'https://atvira.sodra.lt/imones/rinkiniai/index.html'],
  ['sodra zip', `https://atvira.sodra.lt/imones/downloads/${new Date().getFullYear()}/monthly-${new Date().getFullYear()}.csv.zip`],
  ['vtek skaidris', 'https://skaidris.vtek.lt/public/home/main'],
  ['vtek pinreg', 'https://pinreg.vtek.lt/app/deklaraciju-paieska'],
  ['vrk', 'https://atviriduomenys.vrk.lt/datasets/gov/vrk/'],
  ['vmi', 'https://www.vmi.lt/evmi/metines-gyventojo-seimos-turto-deklaracijos-duomenu-israsai'],
  ['vmi fr0001', 'https://www.vmi.lt/TPP/fr0001/default.aspx'],
];

const CHALLENGE = /just a moment|attention required|cf-challenge|challenge-platform|cf-turnstile|captcha|access denied|request blocked/i;

function verdict(status, text) {
  if (status === 0) return 'ERROR';
  if (CHALLENGE.test(text)) return 'CHALLENGE';
  if (status >= 400) return 'BLOCKED';
  return 'OK';
}

async function plainGet(url) {
  try {
    const res = await fetch(url, { redirect: 'follow', signal: AbortSignal.timeout(30000) });
    const type = res.headers.get('content-type') || '';
    const text = type.includes('text') ? await res.text() : '';
    return { status: res.status, type, verdict: verdict(res.status, text) };
  } catch (e) {
    return { status: 0, type: String(e.cause?.code || e.message), verdict: 'ERROR' };
  }
}

async function browserGet(context, url) {
  const page = await context.newPage();
  try {
    let status = 0, type = '';
    const download = page.waitForEvent('download', { timeout: 45000 }).catch(() => null);
    try {
      const res = await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 45000 });
      status = res ? res.status() : 0;
      type = res ? (res.headers()['content-type'] || '') : '';
    } catch (e) {
      // a file URL aborts navigation and starts a download instead
      const d = await download;
      if (d) return { status: 200, type: `download ${d.suggestedFilename()}`, title: '', verdict: 'OK' };
      throw e;
    }
    await page.waitForTimeout(8000); // let an interstitial challenge settle or redirect
    const title = await page.title();
    const text = `${title}\n${await page.content()}`;
    return { status, type, title, verdict: verdict(status, text) };
  } catch (e) {
    return { status: 0, type: e.message.split('\n')[0], title: '', verdict: 'ERROR' };
  } finally {
    await page.close();
  }
}

const browser = await chromium.launch({ headless: true });
const context = await browser.newContext({ locale: 'lt-LT', acceptDownloads: true });
const rows = [];
for (const [name, url] of TARGETS) {
  const plain = await plainGet(url);
  const headless = await browserGet(context, url);
  rows.push({ name, url, plain, headless });
  console.log(`${name}: plain ${plain.verdict} (${plain.status}) / headless ${headless.verdict} (${headless.status}) ${headless.title || ''}`);
}
await browser.close();

const summary = [
  '| source | plain GET | headless Chromium | page title |',
  '|---|---|---|---|',
  ...rows.map(r => `| [${r.name}](${r.url}) | ${r.plain.verdict} ${r.plain.status} | ${r.headless.verdict} ${r.headless.status} | ${(r.headless.title || r.headless.type).replace(/\|/g, '/')} |`),
].join('\n');
if (process.env.GITHUB_STEP_SUMMARY) {
  const { appendFileSync } = await import('node:fs');
  appendFileSync(process.env.GITHUB_STEP_SUMMARY, `## Browser-source reachability\n\n${summary}\n`);
}
console.log(`\n${summary}`);
