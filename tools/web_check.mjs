// Opens the web build in headless Chromium at iPad size and takes screenshots,
// to check the game really starts in a browser.
//   node tools/web_check.mjs http://localhost:8000/ out_dir
import { chromium } from 'playwright';

const [url, outDir] = process.argv.slice(2);
const browser = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'] });
const page = await browser.newPage({ viewport: { width: 768, height: 1024 }, hasTouch: true, isMobile: true, deviceScaleFactor: 1 });
const problems = [];
page.on('console', (msg) => { if (msg.type() === 'error') problems.push(msg.text()); console.log(`[console.${msg.type()}] ${msg.text()}`); });
page.on('pageerror', (err) => { problems.push(String(err)); console.log(`[pageerror] ${err}`); });
await page.goto(url);
await page.waitForTimeout(25000);
// The web build must be installable (iPhone/iPad "Add to Home Screen", Android/desktop install).
const pwa = await page.evaluate(async () => {
  const out = [];
  const manifestLink = document.querySelector('link[rel="manifest"]');
  if (!manifestLink) { out.push('no <link rel="manifest">'); } else {
    const m = await (await fetch(manifestLink.href)).json();
    if (m.display !== 'standalone' && m.display !== 'fullscreen') out.push(`manifest display is ${m.display}`);
    for (const size of ['144x144', '180x180', '512x512']) {
      const icon = (m.icons || []).find((i) => i.sizes === size);
      if (!icon) { out.push(`manifest has no ${size} icon`); continue; }
      if (!(await fetch(new URL(icon.src, manifestLink.href))).ok) out.push(`icon ${icon.src} does not load`);
    }
  }
  const touchIcon = document.querySelector('link[rel="apple-touch-icon"]');
  if (!touchIcon || !(await fetch(touchIcon.href)).ok) out.push('apple-touch-icon missing');
  if (!document.querySelector('meta[name="apple-mobile-web-app-capable"]')) out.push('apple-mobile-web-app-capable missing');
  // Search engines and link previews read only the HTML (tools/add_site_pages.py).
  for (const sel of ['meta[name="description"]', 'link[rel="canonical"]', 'meta[property="og:image"]', 'script[type="application/ld+json"]']) {
    if (document.querySelectorAll(sel).length !== 1) out.push(`expected one ${sel}`);
  }
  for (const path of ['play-ludo-online/', 'ludo-rules/', 'snakes-and-ladders/', 'about/', 'bn/', 'sitemap.xml', 'robots.txt', 'llms.txt', 'favicon.ico', 'img/share.jpg', 'fredoka.woff2']) {
    if (!(await fetch(path)).ok) out.push(`${path} does not load`);
  }
  const reg = 'serviceWorker' in navigator ? await navigator.serviceWorker.getRegistration() : null;
  if (!reg) out.push('no service worker registered (needed to play offline)');
  return out;
});
for (const p of pwa) problems.push(`PWA: ${p}`);
console.log(pwa.length ? `PWA problems: ${pwa.join('; ')}` : 'PWA: installable (manifest, icons, apple-touch-icon, service worker).');
await page.screenshot({ path: `${outDir}/web_ipad_start.png` });
// Tap "Play as Guest" (the yellow button on the welcome screen), then wait for home.
await page.touchscreen.tap(384, 562);
await page.waitForTimeout(6000);
await page.screenshot({ path: `${outDir}/web_ipad_after_tap.png` });
// Capture responsive home layout at common Android-phone and iPad portrait sizes.
await page.setViewportSize({ width: 390, height: 844 });
await page.waitForTimeout(800);
await page.screenshot({ path: `${outDir}/web_phone_home.png` });
await page.setViewportSize({ width: 1024, height: 1366 });
await page.waitForTimeout(800);
await page.screenshot({ path: `${outDir}/web_ipad_portrait_home.png` });
await browser.close();
console.log(problems.length ? `PROBLEMS:\n${problems.join('\n')}` : 'No browser errors.');
if (pwa.length) process.exitCode = 1;
