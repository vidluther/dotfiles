// Server part of the status line. It fetches usage limits because only the
// server can read OpenCode's logins; tui.tsx draws them.

import { Plugin } from "@opencode/plugin"
import { getLimits } from "./limits"
import { StatuslineRpc } from "./rpc"

export default Plugin.define({
  id: "statusline",
  async setup(context) {
    await context.rpc.register(StatuslineRpc, {
      limits: (input) => getLimits((input as { providerID: string }).providerID, context.integration),
    })
  },
})
