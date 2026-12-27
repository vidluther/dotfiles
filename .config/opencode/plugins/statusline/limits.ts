// Subscription usage for Claude Agent and OpenAI (ChatGPT) logins.
// Adapted from @slkiser/opencode-quota (MIT): https://github.com/slkiser/opencode-quota
//
// Both endpoints are the ones the vendors' own CLIs use, and neither is
// documented. Tokens are only read, never refreshed, stored, or logged.

import { execFile } from "node:child_process"
import { createHash } from "node:crypto"
import { readFile } from "node:fs/promises"
import { homedir } from "node:os"
import { join } from "node:path"
import type { Plugin } from "@opencode/plugin"
import type { Limits, LimitWindow } from "./rpc"

const CLAUDE_USAGE_URL = "https://api.anthropic.com/api/oauth/usage"
const CHATGPT_USAGE_URL = "https://chatgpt.com/backend-api/wham/usage"
const REQUEST_TIMEOUT_MS = 5_000
// The usage endpoints have their own rate limits, so ask rarely.
const CHECK_EVERY_MS = 5 * 60_000
const MAX_BACKOFF_MS = 60 * 60_000
// Without a usable login nothing is requested, so look again soon.
const NO_LOGIN_RETRY_MS = 30_000
// How long the last numbers stay up while checks fail.
const KEEP_MS = 30 * 60_000

type Integration = Plugin.Context["integration"]
type Json = Record<string, unknown>

class NoLogin extends Error {}
class RateLimited extends Error {
  constructor(readonly retryAfterMs: number) {
    super("HTTP 429")
  }
}

const record = (value: unknown): Json =>
  value !== null && typeof value === "object" && !Array.isArray(value) ? (value as Json) : {}
const text = (value: unknown) => (typeof value === "string" && value.trim() ? value.trim() : undefined)
const number = (value: unknown) => (typeof value === "number" && Number.isFinite(value) ? value : undefined)

async function getJson(url: string, headers: Record<string, string>): Promise<Json> {
  const response = await fetch(url, {
    headers,
    redirect: "error",
    signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
  })
  if (response.status === 429) {
    const retryAfter = Number(response.headers.get("retry-after"))
    throw new RateLimited(Number.isFinite(retryAfter) ? retryAfter * 1000 : 0)
  }
  if (!response.ok) throw new Error(`HTTP ${response.status}`)
  return record(await response.json())
}

function limitWindow(percent: unknown, resetsAt: number | undefined): LimitWindow | undefined {
  const used = number(percent)
  if (used === undefined) return undefined
  return { percent: Math.max(0, Math.round(used)), ...(resetsAt ? { resetsAt } : {}) }
}

// --- Claude Agent: Claude Code's own login ---

function readKeychain(service: string) {
  return new Promise<string | undefined>((resolve) => {
    if (process.platform !== "darwin") return resolve(undefined)
    execFile("security", ["find-generic-password", "-s", service, "-w"], { timeout: 3_000 }, (error, stdout) =>
      resolve(error ? undefined : stdout),
    )
  })
}

// Uses CLAUDE_CONFIG_DIR or ~/.claude. A `configDir` set on the claude-agent
// provider in opencode.json isn't looked at.
async function claudeToken() {
  const configDir = process.env.CLAUDE_CONFIG_DIR?.normalize("NFC")
  const suffix = configDir ? `-${createHash("sha256").update(configDir).digest("hex").slice(0, 8)}` : ""
  const sources = [
    () => readKeychain(`Claude Code-credentials${suffix}`),
    () => readFile(join(configDir || join(homedir(), ".claude"), ".credentials.json"), "utf8"),
  ]
  for (const read of sources) {
    try {
      const login = record(record(JSON.parse((await read()) ?? "")).claudeAiOauth)
      const token = text(login.accessToken)
      if (token && (number(login.expiresAt) ?? Infinity) > Date.now()) return token
    } catch {
      // Try the next place.
    }
  }
  throw new NoLogin("no current Claude Code login")
}

async function claudeLimits(): Promise<Limits> {
  const usage = await getJson(CLAUDE_USAGE_URL, {
    Authorization: `Bearer ${await claudeToken()}`,
    "anthropic-beta": "oauth-2025-04-20",
  })
  const read = (value: unknown) => {
    const { utilization, resets_at } = record(value)
    return limitWindow(utilization, Date.parse(text(resets_at) ?? "") || undefined)
  }
  return { fiveHour: read(usage.five_hour), weekly: read(usage.seven_day) }
}

// --- OpenAI: the ChatGPT login OpenCode uses, or the Codex CLI's ---

function tokenClaims(token: string): Json {
  try {
    return record(JSON.parse(Buffer.from(token.split(".")[1] ?? "", "base64url").toString("utf8")))
  } catch {
    return {}
  }
}

const accountOf = (token: string, stored: unknown) => {
  const claims = tokenClaims(token)
  return (
    text(record(claims["https://api.openai.com/auth"]).chatgpt_account_id) ??
    text(claims.chatgpt_account_id) ??
    text(stored)
  )
}

async function codexLogin() {
  const path = join(process.env.CODEX_HOME?.trim() || join(homedir(), ".codex"), "auth.json")
  let tokens: Json
  try {
    tokens = record(record(JSON.parse(await readFile(path, "utf8"))).tokens)
  } catch {
    throw new NoLogin("no Codex CLI login")
  }
  const token = text(tokens.access_token)
  if (!token) throw new NoLogin("no Codex CLI login")
  if ((number(tokenClaims(token).exp) ?? Infinity) * 1000 <= Date.now()) {
    throw new NoLogin("the Codex CLI login has expired; run `codex login`")
  }
  return { token, account: accountOf(token, tokens.account_id) }
}

async function openaiLogin(integration: Integration) {
  const connection = await integration.connection.active("openai")
  if (connection?.type !== "credential") throw new NoLogin("no ChatGPT login")
  const credential = record(await integration.connection.resolve(connection))
  const token = text(credential.access)
  // An API key has no subscription limits.
  if (credential.type !== "oauth" || !token) throw new NoLogin("no ChatGPT login")
  const metadata = record(credential.metadata)
  const account = accountOf(token, metadata.accountId ?? metadata.accountID ?? metadata.account_id)
  if (credential.methodID !== "chatgpt-token-sharing") return { token, account }

  // A "Sign in with ChatGPT" token can't read usage, but the Codex CLI's can.
  const codex = await codexLogin()
  if (account && codex.account && account !== codex.account) {
    throw new NoLogin("the Codex CLI is signed in to a different ChatGPT account")
  }
  return codex
}

async function openaiLimits(integration: Integration): Promise<Limits> {
  const { token, account } = await openaiLogin(integration)
  const usage = await getJson(CHATGPT_USAGE_URL, {
    Authorization: `Bearer ${token}`,
    ...(account ? { "ChatGPT-Account-Id": account } : {}),
  })
  const { primary_window, secondary_window } = record(usage.rate_limit)
  const read = (seconds: number) => {
    const found = [primary_window, secondary_window].map(record).find((w) => w.limit_window_seconds === seconds)
    return limitWindow(found?.used_percent, (number(found?.reset_at) ?? 0) * 1000 || undefined)
  }
  return { fiveHour: read(5 * 60 * 60), weekly: read(7 * 24 * 60 * 60) }
}

// --- Cache ---

type Entry = {
  limits: Limits
  fetchedAt: number
  nextCheckAt: number
  rateLimits: number
  error?: string
  pending?: Promise<void>
}

// OpenCode loads this once per project folder in one server, so share the cache.
const CACHE = Symbol.for("dotfiles/statusline/limits")
const cache = ((globalThis as Record<symbol, unknown>)[CACHE] ??= new Map()) as Map<string, Entry>

const fetchers: Record<string, (integration: Integration) => Promise<Limits>> = {
  "claude-agent": claudeLimits,
  openai: openaiLimits,
}

async function check(providerID: string, entry: Entry, integration: Integration) {
  let error: string | undefined
  try {
    entry.limits = await fetchers[providerID]!(integration)
    entry.fetchedAt = Date.now()
    entry.nextCheckAt = Date.now() + CHECK_EVERY_MS
    entry.rateLimits = 0
  } catch (cause) {
    error = cause instanceof Error ? cause.message : String(cause)
    let wait = cause instanceof NoLogin ? NO_LOGIN_RETRY_MS : CHECK_EVERY_MS
    if (cause instanceof RateLimited) {
      entry.rateLimits += 1
      wait = Math.max(cause.retryAfterMs, Math.min(MAX_BACKOFF_MS, CHECK_EVERY_MS * 2 ** entry.rateLimits))
    }
    entry.nextCheckAt = Date.now() + wait
  }
  if (error && error !== entry.error) console.warn(`[statusline] ${providerID} limits: ${error}`)
  entry.error = error
}

export async function getLimits(providerID: string, integration: Integration): Promise<Limits> {
  if (!Object.hasOwn(fetchers, providerID)) return {}
  let entry = cache.get(providerID)
  if (!entry) cache.set(providerID, (entry = { limits: {}, fetchedAt: 0, nextCheckAt: 0, rateLimits: 0 }))
  if (!entry.pending && Date.now() >= entry.nextCheckAt) {
    const current = entry
    current.pending = check(providerID, current, integration).finally(() => (current.pending = undefined))
  }
  await entry.pending

  const now = Date.now()
  if (now - entry.fetchedAt > KEEP_MS) return {}
  // A window that has reset since the last check no longer has that usage.
  const current = (window?: LimitWindow) => (window?.resetsAt && window.resetsAt <= now ? undefined : window)
  const fiveHour = current(entry.limits.fiveHour)
  const weekly = current(entry.limits.weekly)
  return { ...(fiveHour ? { fiveHour } : {}), ...(weekly ? { weekly } : {}) }
}
