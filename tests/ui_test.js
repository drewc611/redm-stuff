// Loads the accessibility page in Chromium, drives it the way the Lua client does.
const { chromium } = require('playwright');
const { pathToFileURL } = require('node:url');
const path = require('path');
const assert = require('assert');

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
  const posts = [];
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  await page.route('https://rs_access/**', (route) => {
    posts.push([new URL(route.request().url()).pathname.slice(1), JSON.parse(route.request().postData())]);
    route.fulfill({ body: '{}', headers: { 'access-control-allow-origin': '*' } });
  });
  await page.goto(pathToFileURL(path.resolve(__dirname, '../resources/[rs]/rs_access/html/index.html')).href);
  const send = (data) => page.evaluate((d) => window.postMessage(d, '*'), data);
  const settings = { captions: true, gunfire: true, voice: true, scale: 1, palette: 'standard', background: 0.7, reducedMotion: false };
  const colors = { danger: '#D9483B', info: '#5B9BC8', warning: '#E0A030', text: '#F4EBDC' };

  await page.waitForTimeout(100);
  assert.deepEqual(posts[0], ['ready', {}]);
  await send({ type: 'settings', settings, colors, cueMs: 60000 });

  await send({ type: 'caption', speaker: 'Ada', text: '<img src=x onerror=alert(1)>', ms: 60000 });
  await page.waitForSelector('.caption');
  assert.equal(await page.locator('.caption img').count(), 0, 'markup in captions must stay text');
  for (let i = 0; i < 5; i++) await send({ type: 'caption', text: 'line ' + i, ms: 60000 });
  await page.waitForTimeout(100);
  assert.equal(await page.locator('.caption').count(), 3);

  for (let sector = 0; sector < 8; sector++) await send({ type: 'cue', kind: 'gunfire', sector, label: 'Gunfire ' + sector });
  await send({ type: 'cue', kind: 'gunfire', sector: 2, label: 'Gunfire again' });
  await page.waitForTimeout(100);
  assert.equal(await page.locator('.cue').count(), 8, 'repeat cues reuse their box');
  const right = await page.locator('#gunfire-2').boundingBox();
  const left = await page.locator('#gunfire-6').boundingBox();
  assert(right.x > 1300 && left.x < 620, 'right is right and left is left');

  for (const scale of [1, 2]) {
    await send({ type: 'settings', settings: { ...settings, scale }, colors, cueMs: 60000 });
    await send({ type: 'open' });
    await page.waitForTimeout(150);
    const behind = await page.locator('#gunfire-4').boundingBox();
    const text = await page.locator('#captions').boundingBox();
    assert(behind.y + behind.height <= text.y, 'the behind cue must not cover captions');
    const menu = await page.locator('#menu').boundingBox();
    assert(menu.y >= 0 && menu.y + menu.height <= 1080, 'menu fits the screen');
    if (process.env.SHOTS) await page.screenshot({ path: `${process.env.SHOTS}/ui-${scale}.png` });
  }
  assert.equal(await page.evaluate(() => document.activeElement.name), 'captions');
  await page.selectOption('[name=palette]', 'contrast');
  await page.waitForTimeout(100);
  assert.equal(posts.at(-1)[0], 'save');
  assert.equal(posts.at(-1)[1].palette, 'contrast');
  await page.keyboard.press('Escape');
  await page.waitForTimeout(100);
  assert.equal(posts.at(-1)[0], 'close');
  assert(await page.locator('#menu').isHidden());
  assert.deepEqual(errors, []);
  await browser.close();
  console.log('ui ok');
})().catch((e) => { console.error(e); process.exit(1); });
