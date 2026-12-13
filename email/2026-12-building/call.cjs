// Photographs the home page's "Start a call" card for draw.cjs (call.png), from the live site, before any call is started:
//   PW=<a node_modules folder>/playwright node email/2026-12-building/call.cjs
const path = require('path');
const { chromium } = require(process.env.PW || 'playwright');
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 3, colorScheme: 'dark' });
  await page.goto('https://uplinkmessenger.com/');
  await page.evaluate(() => document.getElementById('call').scrollIntoView({ block: 'center' }));
  await page.waitForTimeout(3000);
  await page.locator('#call .cl-card').screenshot({ path: path.join(__dirname, 'call.png') });
  await browser.close();
})();
