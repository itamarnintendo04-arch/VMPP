// Regenerate: node tool/render_icons.js assets/icons   (needs Playwright + Chromium)
// Renders the VMPP app icons (full-bleed + Android adaptive foreground) to PNG.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const out = process.argv[2];

const defs = `
<defs>
  <linearGradient id="orange" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#FFB000"/><stop offset="1" stop-color="#FF4D00"/>
  </linearGradient>
  <linearGradient id="bgOrange" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#FF9A1F"/><stop offset="1" stop-color="#E8410C"/>
  </linearGradient>
  <linearGradient id="bgIndigo" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#2B2370"/><stop offset="1" stop-color="#0E1230"/>
  </linearGradient>
  <linearGradient id="bgBlue" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#1F4FBF"/><stop offset="1" stop-color="#0B1736"/>
  </linearGradient>
  <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">
    <feDropShadow dx="0" dy="18" stdDeviation="22" flood-color="#000" flood-opacity="0.35"/>
  </filter>
</defs>`;

// Glyphs are drawn on a 1024 canvas, centred.
const glyphs = {
  // Play button inside a ring + small music note: video & music.
  vmpp: `
    <g filter="url(#shadow)">
      <circle cx="512" cy="512" r="300" fill="none" stroke="#fff" stroke-width="56"/>
      <path d="M440 360 Q440 330 466 345 L690 487 Q716 512 690 537 L466 679 Q440 694 440 664 Z" fill="#fff"/>
    </g>`,
  // TV with an orange play triangle and a stand.
  tv: `
    <g filter="url(#shadow)">
      <rect x="212" y="262" width="600" height="420" rx="56" fill="none" stroke="#fff" stroke-width="52"/>
      <path d="M455 380 Q455 356 476 368 L620 452 Q640 472 620 492 L476 576 Q455 588 455 564 Z" fill="url(#orange)"/>
      <rect x="400" y="740" width="224" height="44" rx="22" fill="#fff"/>
      <rect x="490" y="682" width="44" height="70" fill="#fff"/>
    </g>`,
  // Download tray with a lightning bolt as the arrow.
  torrents: `
    <g filter="url(#shadow)">
      <path d="M560 170 L340 540 L486 540 L440 800 L690 400 L540 400 Z" fill="url(#orange)" stroke="#fff" stroke-width="10" stroke-linejoin="round"/>
      <path d="M232 640 L232 790 Q232 838 280 838 L744 838 Q792 838 792 790 L792 640"
            fill="none" stroke="#fff" stroke-width="56" stroke-linecap="round" stroke-linejoin="round"/>
    </g>`,
};

const backgrounds = { vmpp: 'url(#bgOrange)', tv: 'url(#bgBlue)', torrents: 'url(#bgIndigo)' };

function svg(name, { foreground, rounded }) {
  const bg = foreground
    ? ''
    : `<rect width="1024" height="1024" rx="${rounded ? 230 : 0}" fill="${backgrounds[name]}"/>`;
  // Adaptive-icon foregrounds must fit the central safe zone (~66%).
  const scale = foreground ? 0.72 : 1;
  const t = `translate(${512 - 512 * scale} ${512 - 512 * scale}) scale(${scale})`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">${defs}${bg}<g transform="${t}">${glyphs[name]}</g></svg>`;
}

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 });
  const jobs = [];
  for (const name of Object.keys(glyphs)) {
    jobs.push([`${name}.png`, svg(name, { foreground: false }), false]);
    jobs.push([`${name}_fg.png`, svg(name, { foreground: true }), true]);
    jobs.push([`${name}_preview.png`, svg(name, { foreground: false, rounded: true }), true]);
  }
  for (const [file, markup, transparent] of jobs) {
    await page.setContent(`<html><body style="margin:0;background:transparent">${markup}</body></html>`);
    await page.locator('svg').screenshot({ path: path.join(out, file), omitBackground: transparent });
  }
  await browser.close();
})();
