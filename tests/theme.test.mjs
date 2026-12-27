import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

function colors(qualifier) {
  const path = new URL(`../entry/src/main/resources/${qualifier}/element/color.json`, import.meta.url);
  return Object.fromEntries(JSON.parse(readFileSync(path, 'utf8')).color.map(({ name, value }) => [name, value]));
}

function luminance(color) {
  const [red, green, blue] = color.slice(1).match(/../g).map((part) => {
    const channel = parseInt(part, 16) / 255;
    return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  });
  return red * 0.2126 + green * 0.7152 + blue * 0.0722;
}

const light = colors('base');
const dark = colors('dark');

test('Dark and base resources define the same colors', () => {
  assert.deepEqual(Object.keys(light).sort(), Object.keys(dark).sort());
  assert.ok(luminance(dark.theme_canvas) < 0.03);
  for (const palette of [light, dark]) assert.equal(palette.start_window_background, palette.theme_canvas);
});

test('Text meets 4.5:1 against its surface in both color modes', () => {
  const pairs = [
    ['ink', 'canvas'], ['ink', 'panel'], ['ink', 'surface'], ['ink', 'user_bubble'],
    ['muted', 'canvas'], ['muted', 'panel'], ['muted', 'surface'], ['placeholder', 'surface'],
    ['accent', 'canvas'], ['accent', 'surface_hover'], ['accent', 'selected'], ['accent', 'attachment'],
    ['on_primary', 'primary'], ['on_danger', 'danger_primary'], ['warning', 'warning_surface'],
    ['warning', 'warning_inset'], ['warning', 'warning_note'], ['danger', 'canvas'], ['danger', 'surface'],
    ['markdown_ink', 'canvas'],
    ['markdown_ink', 'markdown_header'], ['markdown_ink', 'markdown_code'],
    ['markdown_ink', 'markdown_quote'], ['markdown_muted', 'markdown_header'], ['accent', 'markdown_inline']
  ];
  for (const [mode, palette] of [['light', light], ['dark', dark]]) {
    for (const [text, surface] of pairs) {
      const first = luminance(palette['theme_' + text]);
      const second = luminance(palette['theme_' + surface]);
      const contrast = (Math.max(first, second) + 0.05) / (Math.min(first, second) + 0.05);
      assert.ok(contrast >= 4.5, `${mode} ${text} on ${surface}: ${contrast.toFixed(2)}`);
    }
  }
});
