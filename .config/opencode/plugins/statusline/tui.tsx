// Session status line, shown at the left of the prompt footer:
//   ctx 62% │ 5h 4% wk 15% │ dotfiles main* │ 12m
// "5h" and "wk" are the subscription limits of the session's provider, shown
// for Claude Agent, ChatGPT, and OpenCode Go.
// The model, effort, and session title are left out because OpenCode already
// shows them in the prompt box and the tab bar.
//
// Narrow terminals drop the session age first, then the directory and branch,
// then the weekly limit, then the 5-hour limit.
//
// State lives in setup, not in a component: opencode-native 0.1.0-preview.10
// doesn't redraw for signals created while rendering.

import type { UsageLimitsMeter } from "@opencode/client"
import { Plugin } from "@opencode/plugin/tui"
import { useTerminalDimensions } from "@opentui/solid"
import { createEffect, createSignal, Show } from "solid-js"
import { type Limits, StatuslineRpc } from "./rpc"

const REFRESH_MS = 30_000
const GO_CHECK_MS = 5 * 60_000
const DEBOUNCE_MS = 300
// Columns kept free for OpenCode's own footer: token count, cost, and hints.
const RESERVED_COLUMNS = 40

// Go usage depends on the directory's Console workspace. Share in-flight reads too.
type GoEntry = { nextCheckAt: number; limits: Promise<Limits> }
const goCache = new Map<string, GoEntry>()

function goWindow({ limited, percent, resetsAt }: UsageLimitsMeter) {
  if (resetsAt <= Date.now()) return undefined
  return { percent: limited ? 100 : Math.round(percent), resetsAt }
}

type State = {
  sessionID?: string
  percent?: number
  providerID?: string
  limits?: Limits
  directory?: string
  branch?: string
  dirty?: boolean
  created?: number
  now: number
}

function formatAge(ms: number) {
  const minutes = Math.floor(Math.max(0, ms) / 60_000)
  if (minutes < 1) return "<1m"
  if (minutes < 60) return `${minutes}m`
  const hours = Math.floor(minutes / 60)
  if (hours < 24) return `${hours}h${minutes % 60}m`
  return `${Math.floor(hours / 24)}d${hours % 24}h`
}

export default Plugin.define({
  id: "statusline",
  setup(context) {
    const [state, setState] = createSignal<State>({ now: Date.now() })
    const update = (patch: Partial<State>) => setState((previous) => ({ ...previous, ...patch, now: Date.now() }))

    // Percent of the auto-compact threshold, or of the full window when
    // auto-compact is off.
    async function refreshContext() {
      const { sessionID } = state()
      if (!sessionID) return
      let percent: number | undefined
      try {
        const { window } = await context.client.experimental.session.contextUsage({ sessionID })
        const limit = window.compactionTrigger ?? window.limit
        if (limit > 0) percent = Math.floor((window.measured / limit) * 100)
      } catch {
        // Leave the percentage out.
      }
      if (sessionID === state().sessionID) update({ percent })
    }

    function goLimits(directory: string) {
      const now = Date.now()
      const cached = goCache.get(directory)
      if (cached && now < cached.nextCheckAt) return cached.limits

      for (const [key, entry] of goCache) {
        if (now >= entry.nextCheckAt) goCache.delete(key)
      }
      const entry: GoEntry = {
        nextCheckAt: now + GO_CHECK_MS,
        limits: context.client.experimental.usage
          .limits({ location: { directory } })
          .then(({ data }) => {
            if (!data?.go) return {}
            const fiveHour = goWindow(data.go.rolling)
            const weekly = goWindow(data.go.weekly)
            if (fiveHour) entry.nextCheckAt = Math.min(entry.nextCheckAt, fiveHour.resetsAt)
            if (weekly) entry.nextCheckAt = Math.min(entry.nextCheckAt, weekly.resetsAt)
            return { fiveHour, weekly }
          })
          .catch(() => {
            entry.nextCheckAt = Date.now() + REFRESH_MS
            return {}
          }),
      }
      goCache.set(directory, entry)
      return entry.limits
    }

    async function refreshLimits() {
      const { providerID, directory } = state()
      if (!providerID || !directory) return
      let limits: Limits | undefined
      try {
        limits =
          providerID === "opencode-go"
            ? await goLimits(directory)
            : ((await context.client.rpc(StatuslineRpc).limits({ providerID }, { location: { directory } })) as Limits)
      } catch {
        // Leave the limits out.
      }
      if (providerID === state().providerID && directory === state().directory) update({ limits })
    }

    function setProvider(providerID: string | undefined) {
      if (providerID !== state().providerID) update({ providerID, limits: undefined })
      void refreshLimits()
    }

    async function refreshGit() {
      const { directory } = state()
      if (!directory) return
      const location = { directory }
      let branch: string | undefined
      let dirty = false
      try {
        const [info, status] = await Promise.all([
          context.client.vcs.get({ location }),
          context.client.vcs.status({ location }),
        ])
        branch = info.data.branch.current
        dirty = status.data.length > 0
      } catch {
        // Show the directory alone.
      }
      if (directory === state().directory) update({ branch, dirty })
    }

    function setDirectory(directory: string) {
      if (directory === state().directory) return
      update({ directory, branch: undefined, dirty: false, limits: undefined })
      void refreshGit()
    }

    async function refreshSession() {
      const { sessionID } = state()
      if (!sessionID) return
      try {
        const session = await context.client.session.get({ sessionID })
        if (sessionID !== state().sessionID) return
        update({ created: session.time.created })
        setDirectory(session.location.directory)
        setProvider(session.model?.providerID)
      } catch {
        // Keep the last known directory and age.
      }
    }

    // Runs after every redraw, so it must do nothing unless the session changed.
    function showSession(sessionID: string) {
      if (sessionID === state().sessionID) return
      update({ sessionID, percent: undefined, created: undefined, providerID: undefined, limits: undefined })
      void refreshSession()
      void refreshContext()
    }

    let gitTimer: ReturnType<typeof setTimeout> | undefined
    const queueGitRefresh = () => {
      clearTimeout(gitTimer)
      gitTimer = setTimeout(refreshGit, DEBOUNCE_MS)
    }
    const refreshTimer = setInterval(() => {
      update({})
      void refreshGit()
      void refreshLimits()
    }, REFRESH_MS)

    const ifShown = (refresh: () => unknown) => (event: { data: { sessionID: string } }) => {
      if (event.data.sessionID === state().sessionID) void refresh()
    }
    const stops = [
      // A new session is shown before the server has created it.
      context.data.on("session.created", ifShown(refreshSession)),
      context.data.on("session.moved", ifShown(refreshSession)),
      context.data.on("session.step.ended", ifShown(refreshContext)),
      context.data.on("session.compaction.ended", ifShown(refreshContext)),
      context.data.on("session.model.selected", ifShown(refreshContext)),
      context.data.on("session.model.selected", ifShown(refreshSession)),
      context.data.on("session.revert.committed", ifShown(refreshContext)),
      // The context limit is unknown until the model list has loaded.
      context.data.on("model.updated", () => void refreshContext()),
      context.data.on("session.execution.succeeded", ifShown(refreshLimits)),
      context.data.on("session.execution.failed", ifShown(refreshLimits)),
      context.data.on("session.execution.succeeded", queueGitRefresh),
      context.data.on("session.execution.failed", queueGitRefresh),
      context.data.on("session.execution.interrupted", queueGitRefresh),
      context.data.on("session.tool.success", queueGitRefresh),
      context.data.on("filesystem.changed", queueGitRefresh),
      context.data.on("vcs.branch.updated", queueGitRefresh),
    ]

    const usageColor = (percent: number) => {
      const { feedback } = context.theme.text
      if (percent >= 90) return feedback.error.base
      if (percent >= 50) return feedback.warning.base
      return feedback.success.base
    }

    const removeSlot = context.ui.slot({
      prepend: "prompt.footer",
      render: (input) => {
        const dimensions = useTerminalDimensions()
        createEffect(() => {
          const { sessionID } = input
          if (sessionID) queueMicrotask(() => showSession(sessionID))
        })

        const usage = () => (state().percent === undefined ? "" : `${state().percent}%`)
        const limit = (name: keyof Limits) => {
          const percent = state().limits?.[name]?.percent
          return percent === undefined ? "" : `${percent}%`
        }
        // " │ 5h 4%" and " wk 15%"
        const fiveHourWidth = () => (limit("fiveHour") ? limit("fiveHour").length + 6 : 0)
        const weeklyWidth = () => (limit("weekly") ? limit("weekly").length + (fiveHourWidth() ? 4 : 6) : 0)
        const directory = () => state().directory?.split(/[\\/]/).filter(Boolean).at(-1) ?? ""
        const branch = () => (state().branch ? ` ${state().branch}` : "")
        const dirty = () => (branch() && state().dirty ? "*" : "")
        const age = () => {
          const { created, now } = state()
          return created ? formatAge(now - created) : ""
        }

        const afterUsage = () => dimensions().width - RESERVED_COLUMNS - (usage() ? usage().length + 7 : 0)
        const fiveHour = () => (afterUsage() >= fiveHourWidth() ? limit("fiveHour") : "")
        const weekly = () => (afterUsage() >= fiveHourWidth() + weeklyWidth() ? limit("weekly") : "")
        const showLimits = () => fiveHour() !== "" || weekly() !== ""
        const room = () => afterUsage() - (fiveHour() ? fiveHourWidth() : 0) - (weekly() ? weeklyWidth() : 0)
        const placeWidth = () => directory().length + branch().length + 1
        const showPlace = () => directory() !== "" && room() >= placeWidth()
        const showAge = () => showPlace() && age() !== "" && room() >= placeWidth() + age().length + 3

        return (
          <Show when={input.sessionID && input.sessionID === state().sessionID}>
            <text flexShrink={0} wrapMode="none">
              <span style={{ fg: context.theme.text.muted }}>{usage() ? "ctx " : ""}</span>
              <span style={{ fg: usageColor(state().percent ?? 0) }}>{usage()}</span>
              <span style={{ fg: context.theme.text.muted }}>
                {(usage() && showLimits() ? " │ " : "") + (fiveHour() ? "5h " : "")}
              </span>
              <span style={{ fg: usageColor(state().limits?.fiveHour?.percent ?? 0) }}>{fiveHour()}</span>
              <span style={{ fg: context.theme.text.muted }}>
                {(fiveHour() && weekly() ? " " : "") + (weekly() ? "wk " : "")}
              </span>
              <span style={{ fg: usageColor(state().limits?.weekly?.percent ?? 0) }}>{weekly()}</span>
              <span style={{ fg: context.theme.text.muted }}>
                {(usage() || showLimits()) && showPlace() ? " │ " : ""}
              </span>
              <span style={{ fg: context.theme.text.base }}>{showPlace() ? directory() : ""}</span>
              <span style={{ fg: context.theme.text.feedback.success.base }}>{showPlace() ? branch() : ""}</span>
              <span style={{ fg: context.theme.text.feedback.warning.base }}>{showPlace() ? dirty() : ""}</span>
              <span style={{ fg: context.theme.text.muted }}>{showAge() ? ` │ ${age()}` : ""}</span>
            </text>
          </Show>
        )
      },
    })

    return () => {
      clearInterval(refreshTimer)
      clearTimeout(gitTimer)
      for (const stop of stops) stop()
      removeSlot()
    }
  },
})
