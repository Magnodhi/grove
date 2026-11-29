#!/usr/bin/env node
// Drive a running `wails dev` grove through its browser dev server and take
// screenshots. Every step runs in one page, in order, so UI state (an open
// dialog, the list cursor) carries from one step to the next:
//
//   node drive.mjs 'wait:.sidebar' 'menu:new' 'type:my-branch' 'shot:/tmp/new.png'
//
// Steps:
//   wait:<css selector | ms>   wait for an element, or a number of milliseconds
//   menu:<action>              fire a menu action, as the native menu would
//                              (actions: the `action` column of `shortcuts` in app.go)
//   press:<key>                a key or chord in Playwright form: Enter, Escape,
//                              ArrowDown, y, Meta+Backspace, Alt+ArrowLeft
//   type:<text>                type into whatever has focus
//   click:<selector>           CSS, or Playwright's text=Remove form
//   text:<selector>            print an element's text
//   eval:<js expression>       print the result of evaluating it in the page
//   shot:<path.png>            screenshot the window
//
// Env: GROVE_URL (default http://localhost:34115), SEE_IT_BROWSER=chromium|webkit
// (default chromium, using your installed Chrome when there is one).
import { existsSync } from 'node:fs'
import { chromium, webkit } from 'playwright-core'

const url = process.env.GROVE_URL || 'http://localhost:34115'
const steps = process.argv.slice(2)
if (steps.length === 0) {
  console.error('usage: node drive.mjs <step>... (see the comment at the top)')
  process.exit(2)
}

const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const browser =
  process.env.SEE_IT_BROWSER === 'webkit'
    ? await webkit.launch()
    : await chromium.launch(existsSync(chrome) ? { executablePath: chrome } : {})

let failed = false
try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 })
  page.on('pageerror', (e) => console.error(`page error: ${e.message}`))
  page.on('console', (m) => m.type() === 'error' && console.error(`console: ${m.text()}`))
  await page.goto(url)
  // The Wails runtime arrives with the page; bindings and events need it.
  await page.waitForFunction(() => window.runtime && window.go, null, { timeout: 15000 })

  for (const step of steps) {
    const i = step.indexOf(':')
    const [op, arg] = i < 0 ? [step, ''] : [step.slice(0, i), step.slice(i + 1)]
    switch (op) {
      case 'wait':
        if (/^\d+$/.test(arg)) await page.waitForTimeout(Number(arg))
        else await page.waitForSelector(arg, { timeout: 10000 })
        break
      case 'menu':
        await page.evaluate((a) => window.runtime.EventsEmit('menu', a), arg)
        await page.waitForTimeout(150)
        break
      case 'press':
        await page.keyboard.press(arg)
        await page.waitForTimeout(100)
        break
      case 'type':
        await page.keyboard.type(arg)
        break
      case 'click':
        await page.click(arg, { timeout: 10000 })
        await page.waitForTimeout(100)
        break
      case 'text':
        console.log(await page.innerText(arg, { timeout: 10000 }))
        break
      case 'eval':
        console.log(JSON.stringify(await page.evaluate(arg), null, 2))
        break
      case 'shot':
        await page.screenshot({ path: arg })
        console.log(`screenshot: ${arg}`)
        break
      default:
        throw new Error(`unknown step ${JSON.stringify(step)}`)
    }
  }
} catch (e) {
  console.error(`failed: ${e.message}`)
  failed = true
} finally {
  await browser.close()
}
process.exit(failed ? 1 : 0)
