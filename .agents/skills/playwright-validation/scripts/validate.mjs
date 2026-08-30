#!/usr/bin/env node

import fs from "node:fs/promises"
import path from "node:path"
import process from "node:process"
import {createRequire} from "node:module"

const require = createRequire(import.meta.url)
const {chromium} = require("playwright")

const usage = `Usage: validate.mjs PLAN.json

Plan schema:
  {"url":"http://127.0.0.1:4000/","steps":[
    {"action":"expectVisible","selector":"#message-form"},
    {"action":"fill","selector":"#message_body","value":"hello"},
    {"action":"expectValue","selector":"#message_body","value":"hello"},
    {"action":"click","selector":"#message-form button"},
    {"action":"expectText","selector":"#messages","value":"hello"}
  ]}

Optional plan keys: viewport, storageState, artifactDir, allowConsoleErrors,
headless, timeout, and waitUntil. Supported actions: goto, click, hold, hover, fill, press,
check, uncheck, select, waitFor, expectVisible, expectHidden, expectText,
expectValue, expectURL, expectAttribute, expectCount, wait, capture,
expectExpression, captureNavigationCount, expectNavigationCount, screenshot.
Any selector or expression step can target an iframe with "frame":"#iframe".`

function fail(message) { throw new Error(message) }

async function retryUntil(timeout, callback) {
  const deadline = Date.now() + timeout

  do {
    const result = await callback()
    if (result) return result
    await new Promise(resolve => setTimeout(resolve, 50))
  } while (Date.now() < deadline)

  return null
}

async function targetFrame(page, frameSelector) {
  if (!frameSelector) return page.mainFrame()
  const frame = await page.locator(frameSelector).elementHandle().then(handle => handle?.contentFrame())
  if (!frame) fail(`iframe ${frameSelector} is unavailable`)
  return frame
}

function compare(actual, step, captures) {
  const expected = step.capture ? captures[step.capture] : step.value

  switch (step.operator ?? "truthy") {
    case "truthy": return Boolean(actual)
    case "equals": return actual === expected
    case "notEquals": return actual !== expected
    case "greaterThan": return actual > expected
    case "greaterThanOrEqual": return actual >= expected
    case "matches": return new RegExp(expected).test(String(actual))
    default: fail(`Unsupported comparison operator: ${step.operator}`)
  }
}

async function runStep(page, step, artifactDir, captures, navigationCounts) {
  const frame = await targetFrame(page, step.frame)
  const locator = step.selector ? frame.locator(step.selector) : null
  const timeout = step.timeout ?? 5000

  switch (step.action) {
    case "goto": await page.goto(step.url, {waitUntil: step.waitUntil ?? "domcontentloaded", timeout}); break
    case "click": await locator.click({timeout}); break
    case "hold": {
      await locator.hover({timeout})
      await page.mouse.down()
      await page.waitForTimeout(step.ms ?? 750)
      await page.mouse.up()
      break
    }
    case "hover": await locator.hover({timeout}); break
    case "fill": await locator.fill(step.value ?? "", {timeout}); break
    case "press": await locator.press(step.key, {timeout}); break
    case "check": await locator.check({timeout}); break
    case "uncheck": await locator.uncheck({timeout}); break
    case "select": await locator.selectOption(step.value, {timeout}); break
    case "wait": await page.waitForTimeout(step.ms ?? 0); break
    case "waitFor": await locator.waitFor({state: step.state ?? "visible", timeout}); break
    case "expectVisible":
      if (!await locator.isVisible({timeout})) fail(`${step.selector} is not visible`)
      break
    case "expectHidden":
      if (await locator.isVisible({timeout})) fail(`${step.selector} is visible`)
      break
    case "expectText": {
      const matched = await retryUntil(timeout, async () => (await locator.textContent())?.includes(step.value))
      if (!matched) {
        const text = await locator.textContent()
        fail(`${step.selector} does not contain ${JSON.stringify(step.value)}; received ${JSON.stringify(text)}`)
      }
      break
    }
    case "expectValue": {
      const value = await locator.inputValue({timeout})
      if (value !== step.value) fail(`${step.selector} value is ${JSON.stringify(value)}, expected ${JSON.stringify(step.value)}`)
      break
    }
    case "expectAttribute": {
      const value = await locator.getAttribute(step.name, {timeout})
      if (value !== step.value) fail(`${step.selector} attribute ${step.name} is ${JSON.stringify(value)}, expected ${JSON.stringify(step.value)}`)
      break
    }
    case "expectCount": {
      const count = await locator.count()
      if (count !== step.value) fail(`${step.selector} count is ${count}, expected ${step.value}`)
      break
    }
    case "expectURL":
      if (!new RegExp(step.value).test(page.url())) fail(`URL ${page.url()} does not match ${step.value}`)
      break
    case "capture":
      if (!step.name) fail("capture requires name")
      captures[step.name] = await frame.evaluate(step.expression)
      break
    case "expectExpression": {
      const actual = await frame.evaluate(step.expression)
      if (!compare(actual, step, captures)) fail(`expression returned ${JSON.stringify(actual)} and did not satisfy ${step.operator ?? "truthy"}`)
      break
    }
    case "captureNavigationCount":
      if (!step.name) fail("captureNavigationCount requires name")
      captures[step.name] = navigationCounts.get(frame) ?? 0
      break
    case "expectNavigationCount": {
      const actual = navigationCounts.get(frame) ?? 0
      if (!compare(actual, step, captures)) fail(`navigation count is ${actual} and did not satisfy ${step.operator ?? "truthy"}`)
      break
    }
    case "screenshot":
      await page.screenshot({path: path.join(artifactDir, step.name ?? "screenshot.png"), fullPage: step.fullPage ?? true})
      break
    default: fail(`Unsupported action: ${step.action}`)
  }
}

if (process.argv.includes("--help") || process.argv.length !== 3) {
  console.log(usage)
  process.exit(process.argv.includes("--help") ? 0 : 2)
}

const plan = JSON.parse(await fs.readFile(path.resolve(process.argv[2]), "utf8"))
const artifactDir = path.resolve(plan.artifactDir ?? "/tmp/playwright-validation")
await fs.mkdir(artifactDir, {recursive: true})
const browser = await chromium.launch({headless: plan.headless ?? true})
const context = await browser.newContext({
  viewport: plan.viewport ?? {width: 1280, height: 900},
  storageState: plan.storageState,
  reducedMotion: plan.reducedMotion,
})
await context.tracing.start({screenshots: true, snapshots: true, sources: true})
const page = await context.newPage()
const errors = []
const allowed = (plan.allowConsoleErrors ?? []).map(pattern => new RegExp(pattern))
const navigationCounts = new Map()
const captures = {}

page.on("pageerror", error => errors.push(`pageerror: ${error.message}`))
page.on("framenavigated", frame => navigationCounts.set(frame, (navigationCounts.get(frame) ?? 0) + 1))
page.on("console", message => {
  if (message.type() === "error" && !allowed.some(pattern => pattern.test(message.text()))) errors.push(`console: ${message.text()}`)
})

try {
  await page.goto(plan.url, {waitUntil: plan.waitUntil ?? "domcontentloaded", timeout: plan.timeout ?? 10000})
  for (const [index, step] of (plan.steps ?? []).entries()) {
    await runStep(page, step, artifactDir, captures, navigationCounts).catch(error => fail(`step ${index + 1} (${step.action}): ${error.message}`))
  }
  if (errors.length) fail(errors.join("\n"))
  const trace = path.join(artifactDir, "trace.zip")
  await context.tracing.stop({path: trace})
  console.log(JSON.stringify({status: "passed", url: page.url(), steps: plan.steps?.length ?? 0, errors: [], captures, trace}, null, 2))
} catch (error) {
  const screenshot = path.join(artifactDir, "failure.png")
  const trace = path.join(artifactDir, "trace.zip")
  await page.screenshot({path: screenshot, fullPage: true}).catch(() => {})
  await context.tracing.stop({path: trace}).catch(() => {})
  console.error(JSON.stringify({status: "failed", error: error.message, browserErrors: errors, screenshot, trace}, null, 2))
  process.exitCode = 1
} finally {
  await browser.close()
}
