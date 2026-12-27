// Lets the status line (tui.tsx) ask the server part (index.ts) for usage limits.

import type { Rpc } from "@opencode/plugin"

export type LimitWindow = { percent: number; resetsAt?: number }
export type Limits = { fiveHour?: LimitWindow; weekly?: LimitWindow }

export const StatuslineRpc = {
  id: "statusline",
  events: {},
  methods: {
    limits: {
      input: {
        type: "object",
        properties: { providerID: { type: "string" } },
        required: ["providerID"],
      },
      // Limits; empty when the provider has none to show.
      output: { type: "object" },
    },
  },
} satisfies Rpc.PortableDefinition
