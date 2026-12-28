// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later
// Usage: node run.js SCRIPT BASE-URL. Signs in as alice in a new browser and runs one script. See browser() in lib.sh.
const { chromium } = require('/playwright/package');
(async () => {
 const [script, base] = process.argv.slice(2);
 const browser = await chromium.launch();
 const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, locale: 'en-US' });
 await page.goto(base + '/index.php/login');
 await page.fill('input[name=user]', 'alice');
 await page.fill('input[name=password]', 'Nc-Synth-alice-Pw!7x');
 await page.keyboard.press('Enter');
 await page.waitForURL(u => !u.pathname.includes('login'), { timeout: 30000 });
 await page.waitForLoadState();
 const lines = await require('/browser/' + script)(page, base);
 console.log(lines);
 await browser.close();
 process.exit(/^FAIL /m.test(lines) ? 1 : 0);
})().catch(e => { console.log('FAIL browser: ' + String(e).split('\n')[0]); process.exit(1); });
