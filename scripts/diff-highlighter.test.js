import assert from 'node:assert/strict'
import { test } from 'node:test'

test('highlights code tokens and preserves added and removed diff rows', async () => {
  const element = { innerHTML: '' }
  const oldWindow = globalThis.window
  const oldDocument = globalThis.document
  globalThis.window = {}
  globalThis.document = {
    body: { dataset: {} },
    getElementById: () => element,
  }

  try {
    await import('../RBWM/Resources/diff-highlighter.js')
    await globalThis.window.rbwmRenderDiff(
      [
        'diff --git a/Example.swift b/Example.swift',
        '@@ -1 +1 @@',
        '-func oldValue() { return 1 }',
        '+func newValue() { return 2 }',
      ].join('\n'),
      'Example.swift',
      'dark',
    )

    assert.match(element.innerHTML, /class="line remove"/)
    assert.match(element.innerHTML, /class="line add"/)
    const tokenColors = [
      ...element.innerHTML.matchAll(/style="color:(#[\da-f]{3,8})/gi),
    ].map(match => match[1].toLowerCase())
    assert.ok(tokenColors.some(color => color !== '#e6edf3'), 'Swift tokens should use Shiki colors')
    assert.equal(globalThis.document.body.dataset.theme, 'dark')
  } finally {
    if (oldWindow === undefined) delete globalThis.window
    else globalThis.window = oldWindow
    if (oldDocument === undefined) delete globalThis.document
    else globalThis.document = oldDocument
  }
})
