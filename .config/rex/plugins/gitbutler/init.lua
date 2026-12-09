-- GitButler (but) integration for Rex:
--   - GitButler: Open TUI (split pane, or focuses an existing `but tui` pane)
--   - GitButler: Open TUI (Popover) (floating layer over the window)
--   - GitButler: Workspace Status & Diff… (palette picker over branches, commits, and files → opens in Leaf Diff)
--   - GitButler: Open Desktop GUI (`but gui` in the focused pane's repo)
--
-- Loaded from ~/.config/rex/init.lua:
--   dofile(os.getenv("HOME") .. "/.config/rex/plugins/gitbutler/init.lua").setup()

local M = {}

local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"

local DEFAULT_PATH = table.concat({
  (os.getenv("HOME") or "") .. "/.local/bin",
  (os.getenv("HOME") or "") .. "/.cargo/bin",
  "/opt/homebrew/bin",
  "/usr/local/bin",
  "/usr/bin",
  "/bin",
}, ":")

function M.setup(opts)
  opts = opts or {}
  local but_bin = opts.but or "/Users/vluther/.local/bin/but"
  local leaf_bin = opts.leaf or "/opt/homebrew/bin/leaf"
  local env = { PATH = opts.path or DEFAULT_PATH }

  local function file_path(url)
    if type(url) ~= "string" then return nil end
    local path = url:match("^file://[^/]*(/.*)$")
    if path == nil then return nil end
    return (path:gsub("%%(%x%x)", function(hex)
      return string.char(tonumber(hex, 16))
    end))
  end

  local function cwd(ctx)
    if ctx.block_id == nil then return os.getenv("HOME") end
    local info = rex.block.call(TERMINAL, "process", { block_id = ctx.block_id })
    if type(info) == "table" and type(info.foreground) == "table"
      and type(info.foreground.cwd) == "string" and info.foreground.cwd ~= "" then
      return info.foreground.cwd
    end
    local pwd = rex.block.call(TERMINAL, "pwd", { block_id = ctx.block_id })
    if type(pwd) ~= "table" then return os.getenv("HOME") end
    return file_path(pwd.pwd) or os.getenv("HOME")
  end

  local function open_split(ctx, label, command, dir)
    local options = { command = command }
    if dir ~= nil and dir ~= "" then options.cwd = dir end
    local layout = { block = { flavor = SHELL, label = label, options = options } }
    if ctx.block_id == nil then
      local _, err = rex.session.new_window{ label = label, layout = layout, focus = true }
      if err ~= nil then error("gitbutler: couldn't open a tab: " .. tostring(err), 0) end
      return
    end
    local _, err = rex.session.new_split{
      anchor_id = ctx.block_id,
      direction = "horizontal",
      side = "after",
      focus = true,
      layout = layout,
    }
    if err ~= nil then error("gitbutler: couldn't open a pane: " .. tostring(err), 0) end
  end

  local function open_popover(label, command, dir)
    local options = { command = command }
    if dir ~= nil and dir ~= "" then options.cwd = dir end
    local _, err = rex.session.new_layer{
      bounds = { 0.10, 0.08, 0.80, 0.84 },
      focus = true,
      layout = { block = { flavor = SHELL, label = label, options = options } },
    }
    if err ~= nil then error("gitbutler: couldn't open the popover: " .. tostring(err), 0) end
  end

  local function find_but_tui(ctx)
    local listed = rex.session.list_blocks{ session_id = ctx.session_id }
    if type(listed) ~= "table" or type(listed.blocks) ~= "table" then return nil end
    for _, block in ipairs(listed.blocks) do
      if block.block_id ~= nil then
        local info = rex.block.call(TERMINAL, "process", { block_id = block.block_id })
        local front = type(info) == "table" and info.foreground or nil
        if type(front) == "table" and front.name == "but" then
          return block.block_id
        end
      end
    end
    return nil
  end

  local function first_line(text)
    if type(text) ~= "string" then return "" end
    return (text:match("^([^\r\n]*)") or ""):gsub("^%s+", ""):gsub("%s+$", "")
  end

  local function but_json(dir, ...)
    local cmd = { but_bin }
    if dir ~= nil and dir ~= "" then
      cmd[#cmd + 1] = "-C"
      cmd[#cmd + 1] = dir
    end
    for _, arg in ipairs({ ... }) do cmd[#cmd + 1] = arg end
    cmd[#cmd + 1] = "--json"
    local res, err = rex.exec(cmd, { env = env, cwd = dir, timeout = 10 })
    if res == nil then return nil, tostring(err) end
    if not res.ok then
      local why = (res.stderr or ""):gsub("^%s+", ""):gsub("%s+$", "")
      return nil, why ~= "" and why or "but exited with an error"
    end
    local ok, decoded = pcall(rex.json.decode, res.stdout or "")
    if not ok or type(decoded) ~= "table" then
      return nil, "couldn't parse `but` JSON output"
    end
    return decoded
  end

  -- 1. GitButler: Open TUI (split pane or focus existing)
  rex.action{
    name = "but_tui",
    title = "GitButler: Open TUI",
    description = "Open `but tui` in a pane beside this one, or focus an already-open `but tui` pane.",
    category = "GitButler",
    keywords = "gitbutler but tui branches commits stack diff status workspace",
    run = function(ctx)
      local existing = find_but_tui(ctx)
      if existing ~= nil then
        rex.session.focus_block{ block_id = existing }
        return
      end
      open_split(ctx, "but tui", { but_bin, "tui" }, cwd(ctx))
    end,
  }

  -- 2. GitButler: Open TUI (Popover)
  rex.action{
    name = "but_tui_popover",
    title = "GitButler: Open TUI (Popover)",
    description = "Open `but tui` in a floating popover layer over the current tab.",
    category = "GitButler",
    keywords = "gitbutler but tui popover float layer overlay branches commits stack",
    run = function(ctx)
      open_popover("but tui", { but_bin, "tui" }, cwd(ctx))
    end,
  }

  -- 3. GitButler: Workspace Status & Diff…
  rex.action{
    name = "but_status",
    title = "GitButler: Workspace Status & Diff…",
    description = "Inspect applied GitButler branches, commits, and uncommitted changes in the palette and open any item in Leaf Diff.",
    category = "GitButler",
    keywords = "gitbutler but status branches commits uncommitted diff leaf review stack",
    run = function(ctx)
      if type(rex.ui) ~= "table" or type(rex.ui.pick) ~= "function" then
        open_split(ctx, "but tui", { but_bin, "tui" }, cwd(ctx))
        return
      end
      local dir = cwd(ctx)
      local status, err = but_json(dir, "status")
      if status == nil then
        error("gitbutler: " .. tostring(err), 0)
      end

      local items = {}
      local actions = {}

      local uncommitted = type(status.uncommittedChanges) == "table" and status.uncommittedChanges or {}
      if #uncommitted > 0 then
        local all_id = "uncommitted:all"
        items[#items + 1] = {
          id = all_id,
          title = string.format("All uncommitted changes (%d %s)", #uncommitted, #uncommitted == 1 and "file" or "files"),
          subtitle = "Open working tree diff in Leaf",
          icon = "code",
          detail = "working",
        }
        actions[all_id] = { label = "diff", args = { leaf_bin, "diff" } }
      end

      local base_sha = type(status.mergeBase) == "table" and status.mergeBase.commitId or nil
      local stacks = type(status.stacks) == "table" and status.stacks or {}
      for _, stack in ipairs(stacks) do
        local branches = type(stack.branches) == "table" and stack.branches or {}
        for _, branch in ipairs(branches) do
          local bname = branch.name or "branch"
          local bid = "branch:" .. bname
          local commits = type(branch.commits) == "table" and branch.commits or {}
          items[#items + 1] = {
            id = bid,
            title = bname,
            subtitle = string.format("%d %s · %s", #commits, #commits == 1 and "commit" or "commits", branch.branchStatus or "applied"),
            icon = "branch",
            detail = branch.cliId or "",
          }
          if base_sha ~= nil and base_sha ~= "" then
            actions[bid] = { label = bname, args = { leaf_bin, "diff", "--range", base_sha .. ".." .. bname } }
          else
            actions[bid] = { label = bname, args = { leaf_bin, "diff", "--branch" } }
          end

          for _, commit in ipairs(commits) do
            local sha = commit.commitId or ""
            if sha ~= "" then
              local cid = "commit:" .. sha
              items[#items + 1] = {
                id = cid,
                title = first_line(commit.message) ~= "" and first_line(commit.message) or sha:sub(1, 7),
                subtitle = string.format("%s · %s", bname, sha:sub(1, 7)),
                icon = "code",
                detail = commit.cliId or sha:sub(1, 7),
              }
              actions[cid] = {
                label = sha:sub(1, 7),
                args = { leaf_bin, "diff", "--range", sha .. "~1.." .. sha },
              }
            end
          end
        end
      end

      for _, change in ipairs(uncommitted) do
        local path = change.filePath or ""
        if path ~= "" then
          local fid = "file:" .. path
          items[#items + 1] = {
            id = fid,
            title = path,
            subtitle = "Uncommitted · " .. (change.changeType or "modified"),
            icon = "document",
            detail = change.cliId or "",
          }
          actions[fid] = {
            label = path:match("([^/]+)$") or "diff",
            args = { leaf_bin, "diff", "--", path },
          }
        end
      end

      items[#items + 1] = {
        id = "open:tui",
        title = "Open GitButler TUI",
        subtitle = "Launch `but tui` in a split pane",
        icon = "terminal",
      }

      local picked = rex.ui.pick{
        title = "GitButler Workspace",
        placeholder = "Filter branches, commits, or uncommitted files",
        items = items,
      }
      if picked == nil then return end
      if picked == "open:tui" then
        open_split(ctx, "but tui", { but_bin, "tui" }, dir)
        return
      end
      local target = actions[picked]
      if target ~= nil then
        open_split(ctx, target.label, target.args, dir)
      end
    end,
  }

  -- 4. GitButler: Open Desktop GUI
  rex.action{
    name = "but_gui",
    title = "GitButler: Open Desktop GUI",
    description = "Open the GitButler desktop app for the focused pane's repository.",
    category = "GitButler",
    keywords = "gitbutler but gui app desktop window",
    run = function(ctx)
      local dir = cwd(ctx)
      local res, err = rex.exec({ but_bin, "-C", dir, "gui" }, { env = env, cwd = dir, timeout = 10 })
      if res == nil then error("gitbutler: couldn't launch `but gui`: " .. tostring(err), 0) end
      if not res.ok then
        local why = (res.stderr or ""):gsub("^%s+", ""):gsub("%s+$", "")
        error("gitbutler: `but gui` failed: " .. (why ~= "" and why or "unknown error"), 0)
      end
    end,
  }

  for short, key in pairs(opts.keys or {}) do
    rex.bind(key, "but_" .. short)
  end
end

return M
