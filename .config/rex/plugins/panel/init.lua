-- Files and Changes side panel for Rex:
--   - Panel: Toggle Files (folder tree with Git marks)
--   - Panel: Toggle Changes (uncommitted files, line counts, and diffs)
--
-- Needs Rex Server 1.1 (Lua blocks). Loaded from ~/.config/rex/init.lua:
--   dofile(os.getenv("HOME") .. "/.config/rex/plugins/panel/init.lua").setup()

local M = {}

local CREATOR = "dotfiles.panel"
local FLAVOR = CREATOR .. ".side"

function M.setup(opts)
  opts = opts or {}
  if rex.plugin == nil then return end

  local home = os.getenv("HOME") or ""
  rex.plugin{
    name = "panel",
    module = opts.module or "plugins.panel.block",
    settings = {
      but = opts.but or (home .. "/.local/bin/but"),
      glow = opts.glow or "glow",
      terminal_browser = opts.terminal_browser or (home .. "/.local/bin/terminal-browser"),
    },
  }

  -- The window that holds the focused block, its tiled layout, and its panel.
  local function find(ctx)
    local view, err = rex.session.view{ session_id = ctx.session_id }
    if view == nil then error("panel: " .. tostring(err), 0) end
    local active
    for _, window in ipairs(view.windows or {}) do
      if window.window_id == view.active_window_id then active = window end
      for _, layer in ipairs(window.layers or {}) do
        for _, block in ipairs(layer.blocks or {}) do
          if ctx.block_id ~= nil and block.block_id == ctx.block_id then active = window end
        end
      end
    end
    if active == nil then return nil end
    local layout, panel
    for _, layer in ipairs(active.layers or {}) do
      if layer.kind == "tiled" then layout = layer.layout end
      for _, block in ipairs(layer.blocks or {}) do
        if block.flavor == FLAVOR then panel = block.block_id end
      end
    end
    return layout, panel
  end

  local function toggle(ctx, mode)
    local layout, panel = find(ctx)
    if panel ~= nil then
      local now = rex.block.call(CREATOR, "status", { session_id = ctx.session_id, block_id = panel })
      if type(now) == "table" and now.mode == mode then
        rex.call("block.close", { session_id = ctx.session_id, block_id = panel })
        return
      end
      rex.block.call(CREATOR, "show", { session_id = ctx.session_id, block_id = panel, mode = mode })
      rex.session.focus_block{ session_id = ctx.session_id, block_id = panel }
      return
    end
    if layout == nil then error("panel: no tab to open in", 0) end
    -- Splitting the outermost split puts the panel beside every pane.
    local anchor = type(layout.split) == "table" and layout.split.split_id or layout.block_id
    local _, err = rex.session.new_split{
      session_id = ctx.session_id,
      anchor_id = anchor,
      direction = "horizontal",
      side = "after",
      ratio = opts.ratio or 0.7,
      focus = true,
      layout = rex.layout.block{ flavor = FLAVOR, options = { mode = mode, anchor = ctx.block_id } },
    }
    if err ~= nil then error("panel: couldn't open: " .. tostring(err), 0) end
  end

  rex.action{
    name = "panel_files",
    title = "Panel: Toggle Files",
    description = "Show or hide the folder tree beside this tab's panes.",
    category = "Panel",
    keywords = "files tree explorer sidebar folder browse glow markdown",
    run = function(ctx) toggle(ctx, "files") end,
  }

  rex.action{
    name = "panel_changes",
    title = "Panel: Toggle Changes",
    description = "Show or hide uncommitted changes and their diffs beside this tab's panes.",
    category = "Panel",
    keywords = "git changes diff status commit gitbutler sidebar",
    run = function(ctx) toggle(ctx, "changes") end,
  }

  local keys = opts.keys or { files = "alt+cmd+e", changes = "alt+cmd+g" }
  for mode, key in pairs(keys) do
    if key then rex.bind(key, "panel_" .. mode) end
  end
end

return M
