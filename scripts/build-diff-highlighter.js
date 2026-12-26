import { createHighlighterCore } from 'shiki/core'
import { createJavaScriptRegexEngine } from 'shiki/engine/javascript'
import swift from '@shikijs/langs/swift'
import javascript from '@shikijs/langs/javascript'
import typescript from '@shikijs/langs/typescript'
import jsx from '@shikijs/langs/jsx'
import tsx from '@shikijs/langs/tsx'
import json from '@shikijs/langs/json'
import python from '@shikijs/langs/python'
import shellscript from '@shikijs/langs/shellscript'
import css from '@shikijs/langs/css'
import html from '@shikijs/langs/html'
import rust from '@shikijs/langs/rust'
import go from '@shikijs/langs/go'
import java from '@shikijs/langs/java'
import ruby from '@shikijs/langs/ruby'
import php from '@shikijs/langs/php'
import sql from '@shikijs/langs/sql'
import yaml from '@shikijs/langs/yaml'
import toml from '@shikijs/langs/toml'
import markdown from '@shikijs/langs/markdown'
import xml from '@shikijs/langs/xml'
import githubDark from '@shikijs/themes/github-dark'
import githubLight from '@shikijs/themes/github-light'

const languages = [
  swift,
  javascript,
  typescript,
  jsx,
  tsx,
  json,
  python,
  shellscript,
  css,
  html,
  rust,
  go,
  java,
  ruby,
  php,
  sql,
  yaml,
  toml,
  markdown,
  xml,
]

const highlighterPromise = createHighlighterCore({
  themes: [githubDark, githubLight],
  langs: languages,
  engine: createJavaScriptRegexEngine(),
})

const languageByExtension = {
  swift: 'swift',
  js: 'javascript',
  jsx: 'jsx',
  mjs: 'javascript',
  cjs: 'javascript',
  ts: 'typescript',
  mts: 'typescript',
  cts: 'typescript',
  tsx: 'tsx',
  json: 'json',
  jsonc: 'json',
  py: 'python',
  sh: 'shellscript',
  bash: 'shellscript',
  zsh: 'shellscript',
  css: 'css',
  html: 'html',
  htm: 'html',
  rs: 'rust',
  go: 'go',
  java: 'java',
  rb: 'ruby',
  php: 'php',
  sql: 'sql',
  yaml: 'yaml',
  yml: 'yaml',
  toml: 'toml',
  md: 'markdown',
  markdown: 'markdown',
  xml: 'xml',
  plist: 'xml',
  svg: 'xml',
}

function languageForPath(path) {
  const fileName = (path || '').replaceAll('\\', '/').split('/').pop() || ''
  const extension = fileName.split('.').pop()?.toLowerCase()
  return languageByExtension[extension] || 'text'
}

function escapeHTML(value) {
  return value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;')
}

function tokenHTML(tokens, sourceLine, fallbackColor) {
  if (!tokens?.length) return escapeHTML(sourceLine) || '&#8203;'
  return tokens.map(token => {
    const color = /^#[\da-f]{3,8}$/i.test(token.color || '') ? token.color : fallbackColor
    const styles = [`color:${color}`]
    if (token.fontStyle & 1) styles.push('font-style:italic')
    if (token.fontStyle & 2) styles.push('font-weight:600')
    if (token.fontStyle & 4) styles.push('text-decoration:underline')
    return `<span style="${styles.join(';')}">${escapeHTML(token.content)}</span>`
  }).join('') || '&#8203;'
}

function codeTokens(sourceLines, language, theme, highlighter) {
  if (!sourceLines.length) return []
  try {
    return highlighter.codeToTokens(sourceLines.join('\n'), { lang: language, theme }).tokens
  } catch {
    return sourceLines.map(line => [{ content: line, color: '' }])
  }
}

function highlightHunk(lines, path, theme, highlighter) {
  const language = languageForPath(path)
  const oldLines = []
  const newLines = []
  const mappedLines = lines.map(line => {
    if (line.startsWith('\\')) return { kind: 'meta', text: line }
    if (!line.length) return { kind: 'meta', text: line }
    const marker = line[0]
    const text = line.slice(1)
    if (marker === ' ') {
      const oldIndex = oldLines.push(text) - 1
      const newIndex = newLines.push(text) - 1
      return { kind: 'context', marker, text, oldIndex, newIndex }
    }
    if (marker === '-') {
      const oldIndex = oldLines.push(text) - 1
      return { kind: 'remove', marker, text, oldIndex }
    }
    if (marker === '+') {
      const newIndex = newLines.push(text) - 1
      return { kind: 'add', marker, text, newIndex }
    }
    return { kind: 'meta', text: line }
  })

  const oldTokens = codeTokens(oldLines, language, theme, highlighter)
  const newTokens = codeTokens(newLines, language, theme, highlighter)
  const fallbackColor = theme === 'github-dark' ? '#e6edf3' : '#1f2328'
  return mappedLines.map(line => {
    if (line.kind === 'meta') {
      return `<div class="line meta"><span class="marker"></span><span>${escapeHTML(line.text) || '&#8203;'}</span></div>`
    }
    const tokens = line.kind === 'remove' ? oldTokens[line.oldIndex]
      : line.kind === 'add' ? newTokens[line.newIndex]
      : newTokens[line.newIndex]
    return `<div class="line ${line.kind}"><span class="marker">${line.marker}</span><span class="code">${tokenHTML(tokens, line.text, fallbackColor)}</span></div>`
  }).join('')
}

function filePathFromHeader(line) {
  const match = line.match(/^diff --git a\/(.+) b\/(.+)$/)
  return match?.[2] || ''
}

function renderDiff(diff, requestedPath, theme, highlighter) {
  const rows = []
  let currentPath = requestedPath || ''
  let hunkLines = null
  const flushHunk = () => {
    if (hunkLines) rows.push(highlightHunk(hunkLines, currentPath, theme, highlighter))
    hunkLines = null
  }

  const lines = diff.replace(/\r\n/g, '\n').split('\n')
  if (lines.at(-1) === '') lines.pop()
  for (const line of lines) {
    if (line.startsWith('diff --git ')) {
      flushHunk()
      if (!requestedPath) currentPath = filePathFromHeader(line)
      rows.push(`<div class="line meta">${escapeHTML(line)}</div>`)
    } else if (line.startsWith('@@ ')) {
      flushHunk()
      rows.push(`<div class="line hunk">${escapeHTML(line)}</div>`)
      hunkLines = []
    } else if (hunkLines) {
      hunkLines.push(line)
    } else {
      rows.push(`<div class="line meta">${escapeHTML(line) || '&#8203;'}</div>`)
      if (!requestedPath && line.startsWith('+++ b/')) currentPath = line.slice(6)
    }
  }
  flushHunk()
  return rows.join('')
}

window.rbwmRenderDiff = async (diff, path, colorScheme) => {
  const theme = colorScheme === 'dark' ? 'github-dark' : 'github-light'
  const body = document.body
  const content = document.getElementById('diff')
  body.dataset.theme = colorScheme === 'dark' ? 'dark' : 'light'
  try {
    const highlighter = await highlighterPromise
    content.innerHTML = renderDiff(diff, path, theme, highlighter)
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    content.innerHTML = `<div class="fallback">Syntax highlighting unavailable: ${escapeHTML(message)}</div><pre>${escapeHTML(diff)}</pre>`
  }
}
