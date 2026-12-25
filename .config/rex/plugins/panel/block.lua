-- The panel block. Rex runs this file in its own process (see init.lua).

local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
local VIEWER = "com.superlogical.viewer"

local POLL = 3 -- seconds between looks at the disk while the panel's tab is in front
local DWELL = 1 -- seconds a terminal must keep focus before the panel follows it
local MAX_FILES = 1000
local MAX_ROWS = 5000
local MAX_PER_FOLDER = 500
local MAX_DIFF_LINES = 5000
local MAX_LINE = 1000
local MAX_BYTES = 400000
local HEADER = 3 -- rows above the list

local settings = rex.settings or {}
local BUT = settings.but or "but"
local GLOW = settings.glow or "glow"
local TERMINAL_BROWSER = settings.terminal_browser or "terminal-browser"

-- Reads must not write under .git (index refresh, fsmonitor cookie).
local READ = { "git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "diff.autoRefreshIndex=false" }

local style = rex.tui.style
local dim = style{ dim = true }
local bold = style{ bold = true }
local green = style{ fg = "green" }
local red = style{ fg = "red" }
local yellow = style{ fg = "yellow" }
local blue = style{ fg = "blue" }
local cyan = style{ fg = "cyan" }
local tab_on = style{ bold = true, reverse = true }
local menu_style = style{ bg = { light = 252, dark = 239 } }
local menu_selected = style{ reverse = true, bold = true }
local selected_style = style{ bg = { light = 254, dark = 237 }, bold = true }
local MARK = { A = green, M = yellow, D = red, U = red }

local live = setmetatable({}, { __mode = "v" })

local function is_html(path) return path:lower():match("%.html?$") ~= nil end

local function clean(text)
  return (text:gsub("\t", "    "):gsub("%c", ""))
end

local function basename(path) return path:match("([^/]+)/*$") or path end

local function clamp(n, low, high)
  if n > high then n = high end
  if n < low then n = low end
  return n
end

local function each_nul(text, fn)
  local from = 1
  while true do
    local to = text:find("\0", from, true)
    if to == nil then return end
    if to > from and fn(text:sub(from, to - 1)) == false then return end
    from = to + 1
  end
end

local function count_lines(text)
  if text == "" then return 0 end
  local _, n = text:gsub("\n", "")
  if text:sub(-1) ~= "\n" then n = n + 1 end
  return n
end

local function git(root, args)
  local argv = {}
  for _, arg in ipairs(READ) do argv[#argv + 1] = arg end
  for _, arg in ipairs(args) do argv[#argv + 1] = arg end
  local r, err = rex.exec(argv, { cwd = root, timeout = 10 })
  if r == nil then return nil, tostring(err) end
  if not r.ok then return nil, r.timed_out and "git timed out" or clean(r.stderr) end
  return r.stdout
end

-- Where the panel looks ------------------------------------------------------

-- The panel's window, whether it is in front, and its tiled blocks by ID.
local function place(self)
  local view = rex.session.view{}
  if type(view) ~= "table" then return nil end
  self.cache.session = view.session_id
  for _, window in ipairs(view.windows or {}) do
    local blocks, here = {}, false
    for _, layer in ipairs(window.layers or {}) do
      for _, block in ipairs(layer.blocks or {}) do
        if block.block_id == self.id then here = true end
        if layer.kind == "tiled" then blocks[#blocks + 1] = block; blocks[block.block_id] = block end
      end
    end
    if here then
      return { front = window.window_id == view.active_window_id, focused = window.focused_block_id, blocks = blocks }
    end
  end
  return nil
end

local function is_terminal(block)
  return block ~= nil and block.creator_name == TERMINAL
end

-- Follows the focused terminal once it has kept focus for DWELL seconds. With
-- focus following the mouse, the pointer crosses other panes on its way here.
local function follow(self, spot)
  local blocks, c = spot.blocks, self.cache
  local function opened_here(id) return id == self.state.preview or id == self.state.browser end
  local anchor = self.state.anchor or self.options.anchor
  if not is_terminal(blocks[anchor or ""]) then anchor = nil end
  local focused = spot.focused
  if opened_here(focused) or not is_terminal(blocks[focused or ""]) then focused = nil end

  if anchor == nil then
    anchor = focused
    for _, block in ipairs(blocks) do
      if anchor then break end
      if is_terminal(block) and not opened_here(block.block_id) then anchor = block.block_id end
    end
  elseif focused == nil or focused == anchor then
    c.next_anchor = nil
  elseif c.next_anchor ~= focused then
    c.next_anchor, c.next_since = focused, rex.time.monotonic()
    self:after(DWELL + 0.05, function() self.cache.wake() end)
  elseif rex.time.monotonic() - c.next_since >= DWELL then
    anchor, c.next_anchor = focused, nil
  end
  self.state.anchor = anchor
  if anchor == nil then return self.state.cwd end
  local info = rex.block.call(TERMINAL, "process", { block_id = anchor })
  local front = type(info) == "table" and info.foreground
  local cwd = type(front) == "table" and front.cwd
  if type(cwd) == "string" and cwd ~= "" then return cwd end
  return self.state.cwd
end

-- Git ------------------------------------------------------------------------

local function read_status(root)
  local out, err = git(root, { "status", "--porcelain=v2", "--branch", "-z", "--no-renames", "--untracked-files=all" })
  if out == nil then return nil, err end
  local info = { files = {}, ahead = 0, behind = 0, raw = out }
  each_nul(out, function(entry)
    local kind = entry:sub(1, 1)
    if kind == "#" then
      local key, value = entry:match("^# branch%.(%S+) (.*)$")
      if key == "oid" then info.oid = value
      elseif key == "head" then info.head = value
      elseif key == "ab" then
        local a, b = value:match("%+(%d+) %-(%d+)")
        info.ahead, info.behind = tonumber(a) or 0, tonumber(b) or 0
      end
      return
    end
    if #info.files >= MAX_FILES then info.limited = true return false end
    local file
    if kind == "1" then
      local xy, path = entry:match("^1 (%S+) %S+ %S+ %S+ %S+ %S+ %S+ (.*)$")
      if path then
        file = { path = path, status = xy:find("D", 1, true) and "D" or xy:find("A", 1, true) and "A" or "M" }
      end
    elseif kind == "u" then
      local path = entry:match("^u %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ %S+ (.*)$")
      if path then file = { path = path, status = "U" } end
    elseif kind == "?" then
      file = { path = entry:sub(3), status = "A", fresh = true }
    end
    if file then file.add, file.del = 0, 0; info.files[#info.files + 1] = file end
  end)
  info.initial = info.oid == "(initial)"
  return info
end

local function read_text(path)
  local stat = rex.fs.stat(path)
  if type(stat) ~= "table" then return nil, "This file is no longer available" end
  if stat.kind ~= "file" then return nil, "Not a regular file" end
  if (stat.size or 0) > MAX_BYTES then return nil, "Too large to preview" end
  local text = rex.fs.read(path)
  if type(text) ~= "string" then return nil, "Cannot read this file" end
  if text:find("\0", 1, true) then return nil, "Binary file" end
  return text
end

local function read_counts(root, info)
  local out = git(root, { "diff", info.initial and "--cached" or "HEAD", "--numstat", "-z", "--no-renames" })
  local stats = {}
  if out then
    each_nul(out, function(entry)
      local add, del, path = entry:match("^(%S+)\t(%S+)\t(.*)$")
      if path then stats[path] = { tonumber(add) or 0, tonumber(del) or 0, add == "-" } end
    end)
  end
  info.raw = info.raw .. (out or "")
  for _, file in ipairs(info.files) do
    local stat = stats[file.path]
    if stat then file.add, file.del, file.binary = stat[1], stat[2], stat[3] end
  end
end

local function count_new_files(root, files)
  local left = 100
  for _, file in ipairs(files) do
    if file.fresh and left > 0 then
      left = left - 1
      local text = read_text(root .. "/" .. file.path)
      if text then file.add = count_lines(text) end
    end
  end
end

local function read_branches(root)
  local r = rex.exec({ BUT, "-C", root, "status", "--json" }, { cwd = root, timeout = 10 })
  if r == nil or not r.ok then return nil end
  local ok, status = pcall(rex.json.decode, r.stdout)
  if not ok or type(status) ~= "table" or type(status.stacks) ~= "table" then return nil end
  local names = {}
  for _, stack in ipairs(status.stacks) do
    for _, branch in ipairs(type(stack.branches) == "table" and stack.branches or {}) do
      if type(branch.name) == "string" then names[#names + 1] = branch.name end
    end
  end
  return names
end

-- Numbers each diff line once, so a draw only prints the rows on screen.
local function diff_rows(text)
  local rows, old, new, started = {}, 0, 0, false
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local a, b = line:match("^@@ %-(%d+),?%d* %+(%d+)")
    if a then
      started = true
      old, new = tonumber(a), tonumber(b)
      rows[#rows + 1] = { "@", nil, clean(line) }
    elseif started then
      local kind = line:sub(1, 1)
      local body = clean(line:sub(2, MAX_LINE))
      if kind == "-" then rows[#rows + 1] = { "-", old, body }; old = old + 1
      elseif kind == "+" then rows[#rows + 1] = { "+", new, body }; new = new + 1
      elseif kind == " " then rows[#rows + 1] = { " ", new, body }; old, new = old + 1, new + 1
      elseif kind == "\\" then rows[#rows + 1] = { "@", nil, clean(line:sub(3)) } end
    end
    if #rows >= MAX_DIFF_LINES then
      rows[#rows + 1] = { "@", nil, "Diff cut off after " .. MAX_DIFF_LINES .. " lines" }
      break
    end
  end
  return rows
end

local function message(text) return { { "@", nil, text } } end

local function read_diff(root, info, file)
  if file.fresh or (info.initial and file.status == "A") then
    local text, why = read_text(root .. "/" .. file.path)
    if text == nil then return message(why) end
    if text == "" then return message("Empty file") end
    return diff_rows("@@ -0,0 +1," .. count_lines(text) .. " @@\n+" .. text:gsub("\n$", ""):gsub("\n", "\n+"))
  end
  local args = { "diff", "--no-ext-diff", "--no-textconv", "--no-color", "--", file.path }
  if not info.initial then table.insert(args, 2, "HEAD") end
  local out, err = git(root, args)
  if out == nil then return message(err) end
  local rows = diff_rows(out)
  if #rows == 0 then return message(file.binary and "Binary file changed" or "No text diff") end
  return rows
end

-- Files ----------------------------------------------------------------------

local function read_folder(path)
  local listed = rex.fs.list(path)
  if type(listed) ~= "table" then return {}, false end
  local out = {}
  for _, entry in ipairs(listed) do
    if entry.name ~= ".git" then
      local dir = entry.kind == "directory"
      if not dir and entry.kind ~= "file" then
        local target = rex.fs.stat(path .. "/" .. entry.name)
        dir = type(target) == "table" and target.kind == "directory"
      end
      out[#out + 1] = { name = entry.name, dir = dir, sort = entry.name:lower() }
    end
  end
  table.sort(out, function(a, b)
    if a.dir ~= b.dir then return a.dir end
    if a.sort ~= b.sort then return a.sort < b.sort end
    return a.name < b.name
  end)
  local limited = #out > MAX_PER_FOLDER
  while #out > MAX_PER_FOLDER do out[#out] = nil end
  return out, limited
end

local function build_tree(self, cwd)
  local open = self.state.open[cwd] or {}
  local rows, limited = {}, false
  local function add(path, depth)
    local entries, cut = read_folder(path)
    limited = limited or cut
    for _, entry in ipairs(entries) do
      if #rows >= MAX_ROWS then limited = true return end
      local full = (path == "/" and "" or path) .. "/" .. entry.name
      local expanded = entry.dir and open[full] == true
      rows[#rows + 1] = { path = full, name = entry.name, dir = entry.dir, open = expanded, depth = depth }
      if expanded and depth < 40 then add(full, depth + 1) end
    end
  end
  add(cwd, 0)
  return rows, limited
end

-- Status letters by absolute path. A folder gets a dot when something in it changed.
local function build_marks(root, files)
  local marks = {}
  for _, file in ipairs(files) do
    local path = root .. "/" .. file.path
    marks[path] = file.status
    local dir = path:match("^(.*)/[^/]*$")
    while dir and #dir > #root and not marks[dir] do
      marks[dir] = "•"
      dir = dir:match("^(.*)/[^/]*$")
    end
  end
  return marks
end

-- Refreshing -----------------------------------------------------------------

local function index_of(rows, path)
  for i, row in ipairs(rows or {}) do if row.path == path then return i end end
  return nil
end

local function load_diff(self)
  local c = self.cache
  local file = c.info and c.info.files[index_of(c.info.files, self.state.file) or 0]
  if file == nil then c.diff = nil return end
  local path = file.path
  local rows = read_diff(c.root, c.info, file)
  if self.state.file == path then c.diff, c.diff_path = rows, path end
end

local function refresh_git(self, cwd, force)
  local c = self.cache
  local root = not force and c.git_cwd == cwd and c.root or nil
  if root == nil then
    local out = git(cwd, { "rev-parse", "--show-toplevel" })
    root = out and out:gsub("\n$", "") or nil
  end
  if root == nil or root == "" then
    c.root, c.info, c.marks, c.diff, c.git_cwd, c.seen = nil, nil, {}, nil, cwd, nil
    return
  end
  local info, err = read_status(root)
  if info == nil then c.note = err return end
  read_counts(root, info)
  local stat = self.state.file and rex.fs.stat(root .. "/" .. self.state.file)
  local seen = root .. info.raw .. (type(stat) == "table" and (tostring(stat.mtime) .. ":" .. tostring(stat.size)) or "")
  if seen == c.seen and not force then return end

  count_new_files(root, info.files)
  if info.head == "gitbutler/workspace" then
    if force or c.branches == nil or c.branches_oid ~= info.oid or c.root ~= root then
      c.branches, c.branches_oid = read_branches(root), info.oid
    end
    info.butler = true
  end
  c.root, c.git_cwd, c.info, c.marks, c.seen = root, cwd, info, build_marks(root, info.files), seen
  if index_of(info.files, self.state.file) == nil then
    self.state.file = info.files[1] and info.files[1].path or nil
    c.scroll = 0
    c.seen = nil
  end
  load_diff(self)
end

-- One refresh at a time. Asked again meanwhile, it runs once more.
local function refresh(self, force)
  local c = self.cache
  if c.busy then c.again, c.again_force = true, c.again_force or force return end
  c.busy = true
  local ok, err = pcall(function()
    local spot = place(self)
    if spot == nil or not (spot.front or force) then return end
    local cwd = follow(self, spot)
    if cwd == nil then return end
    if cwd ~= self.state.cwd then
      self.state.cwd, self.state.file, self.state.row = cwd, nil, nil
      c.info, c.diff, c.tree, c.scroll, c.note, c.seen = nil, nil, nil, 0, nil, nil
      c.list = nil
    end
    refresh_git(self, cwd, force)
    if self.state.mode == "files" then c.tree, c.tree_limited = build_tree(self, cwd) end
    c.loaded = true
  end)
  c.busy = false
  if not ok then c.note = clean(tostring(err)) end
  self:redraw()
  if c.again then
    local again_force = c.again_force
    c.again, c.again_force = false, false
    self:after(0, function() refresh(self, again_force) end)
  end
end

local function wake(self)
  local c = self.cache
  if c.waking then return end
  c.waking = true
  self:after(0.05, function() c.waking = false; refresh(self) end)
end

local function on_change(ctx)
  for _, self in pairs(live) do
    if self.cache.session == nil or self.cache.session == ctx.session_id then wake(self) end
  end
end
rex.on("session_view_changed", on_change)
rex.on("terminal.pwd_changed", on_change)
rex.on("terminal.process_changed", on_change)

-- Opening things -------------------------------------------------------------

local function split(self, block, focus)
  local spot = place(self)
  if spot == nil then return nil end
  local anchor = spot.blocks[self.state.anchor or ""] and self.state.anchor or nil
  local created, err = rex.session.new_split{
    anchor_id = anchor or self.id,
    direction = "horizontal",
    side = anchor and "after" or "before",
    focus = focus,
    layout = { block = block },
  }
  if created == nil then self.cache.note = clean(tostring(err)) return nil end
  return created.block_ids and created.block_ids[1]
end

-- Shows a file in the preview pane, which later files reuse. Focus stays here.
local function preview(self, path)
  local spot = place(self)
  if spot == nil then return end
  local old = spot.blocks[self.state.preview or ""]
  local markdown = path:lower():match("%.md$") or path:lower():match("%.markdown$")
  if old and not markdown and old.creator_name == VIEWER then
    local shown = rex.block.call(VIEWER, "open", {
      block_id = old.block_id,
      items = { { kind = "file", name = basename(path), path = path } },
      index = 0,
    })
    if type(shown) == "table" and not shown.declined then
      rex.session.set_block_label{ block_id = old.block_id, label = basename(path) }
      return
    end
  end
  local block
  if markdown then
    block = {
      flavor = SHELL,
      label = basename(path),
      options = { command = { GLOW, "--tui", "--width", "80", "--", path }, cwd = path:match("^(.*)/[^/]*$") },
    }
  else
    block = { flavor = VIEWER .. ".file", label = basename(path), options = { path = path } }
  end
  local id = split(self, block, false)
  if id == nil then return end
  self.state.preview = id
  if old then
    local _, err = rex.call("block.close", { session_id = self.cache.session, block_id = old.block_id })
    if err ~= nil then self.cache.note = clean(tostring(err)) end
  end
end

-- The terminal-browser instance running in a pane, matched by its tty.
local function browser_key(id)
  local info = rex.block.call(TERMINAL, "process", { block_id = id })
  local child = type(info) == "table" and info.child
  if type(child) ~= "table" or child.pid == nil then return nil end
  local ps = rex.exec({ "/bin/ps", "-o", "tty=", "-p", tostring(child.pid) }, { timeout = 5 })
  local tty = ps and ps.ok and ps.stdout:match("%S+")
  if not tty then return nil end
  local listed = rex.exec({ TERMINAL_BROWSER, "ls", "--all", "--json" }, { timeout = 10 })
  if listed == nil or not listed.ok then return nil end
  local ok, found = pcall(rex.json.decode, listed.stdout)
  for _, browser in ipairs(ok and type(found) == "table" and found.browsers or {}) do
    if browser.tty == "/dev/" .. tty then return browser.key end
  end
  return nil
end

-- Shows an HTML file in the browser pane, as a new tab if that pane is open.
local function browse(self, path)
  local spot = place(self)
  if spot == nil then return end
  local old = spot.blocks[self.state.browser or ""]
  if old then
    local key = browser_key(old.block_id)
    local r = key and rex.exec({ TERMINAL_BROWSER, "new-tab", "--browser", key, path }, { timeout = 10 })
    if r and r.ok then return end
  end
  local id = split(self, {
    flavor = SHELL,
    label = "browser",
    options = { command = { TERMINAL_BROWSER, "open", path }, cwd = path:match("^(.*)/[^/]*$") },
  }, false)
  if id then self.state.browser = id end
end

local function browse_outside(self, path)
  local r, err = rex.exec({ "/usr/bin/open", path }, { timeout = 10 })
  if r == nil or not r.ok then self.cache.note = clean(r and r.stderr or tostring(err)) end
end

local MENU = {
  { "Terminal browser", browse },
  { "Default browser", browse_outside },
  { "View source", preview },
}
local MENU_WIDTH = 20

local function commit(self)
  local c = self.cache
  local root, info = c.root, c.info
  if info == nil then return end
  if info.butler then
    split(self, { flavor = SHELL, label = "but tui", options = { command = { BUT, "tui" }, cwd = root } }, true)
    return
  end
  if #info.files == 0 then c.note = "Nothing to commit" self:redraw() return end
  local text = self:input{ title = "Commit all changes in " .. basename(root) }
  if text == nil or not text:find("%S") then return end
  c.note = "Committing…"
  self:redraw()
  local env = { PATH = rex.exec.login_path() }
  local failed
  for _, args in ipairs{ { "git", "add", "-A" }, { "git", "commit", "-m", text } } do
    local r, err = rex.exec(args, { cwd = root, env = env, timeout = 120 })
    if r == nil or not r.ok then
      local why = r and (r.stderr ~= "" and r.stderr or r.stdout) or tostring(err)
      failed = "Commit failed: " .. clean((why:gsub("\n", " ")))
      break
    end
  end
  c.note = failed
  refresh(self, true)
end

-- Moving ---------------------------------------------------------------------

local function rows_of(self)
  if self.state.mode == "files" then return self.cache.tree or {}, "row" end
  return self.cache.info and self.cache.info.files or {}, "file"
end

local function select_row(self, i)
  local rows, field = rows_of(self)
  if #rows == 0 then return end
  local path = rows[clamp(i, 1, #rows)].path
  self.cache.note = nil
  if self.state[field] ~= path then
    self.state[field] = path
    if field == "file" then self.cache.scroll = 0; load_diff(self) end
  end
  self:redraw()
end

local function move(self, by)
  local rows, field = rows_of(self)
  select_row(self, (index_of(rows, self.state[field]) or (by > 0 and 0 or 1)) + by)
end

local function scroll_diff(self, by)
  local c = self.cache
  local last = math.max(0, #(c.diff or {}) - (c.diff_height or 1))
  c.scroll = clamp((c.scroll or 0) + by, 0, last)
  self:redraw()
end

local function page(self, direction)
  if self.state.mode == "files" then
    move(self, direction * math.max(1, (self.cache.list and self.cache.list.height or 10) - 1))
  else
    scroll_diff(self, direction * math.max(1, (self.cache.diff_height or 10) - 2))
  end
end

local function set_open(self, path, open)
  local cwd = self.state.cwd
  local folders = self.state.open[cwd] or {}
  folders[path] = open or nil
  self.state.open[cwd] = folders
  self.cache.tree, self.cache.tree_limited = build_tree(self, cwd)
  self:redraw()
end

local function current(self)
  local rows, field = rows_of(self)
  return rows[index_of(rows, self.state[field]) or 0]
end

local function activate(self)
  local row = current(self)
  if row == nil then return end
  if self.state.mode == "changes" then
    if row.status == "D" then self.cache.note = "This file was deleted" self:redraw() return end
    preview(self, self.cache.root .. "/" .. row.path)
  elseif row.dir then set_open(self, row.path, not row.open)
  else preview(self, row.path) end
end

local function fold(self)
  local row = current(self)
  if self.state.mode ~= "files" or row == nil then return end
  if row.open then set_open(self, row.path, false) return end
  local parent = index_of(self.cache.tree, row.path:match("^(.*)/[^/]*$"))
  if parent then select_row(self, parent) end
end

local function unfold(self)
  local row = current(self)
  if self.state.mode ~= "files" or row == nil or not row.dir then return end
  if row.open then move(self, 1) else set_open(self, row.path, true) end
end

local function show(self, mode)
  if self.state.mode == mode then return end
  self.state.mode = mode
  self.cache.list, self.cache.note, self.cache.menu = nil, nil, nil
  self:set_title(mode == "files" and "Files" or "Changes")
  refresh(self)
end

-- The menu for an HTML file ---------------------------------------------------

local function close_menu(self)
  self.cache.menu = nil
  self:redraw()
end

-- x and y are the block's cell to open at. Without them it opens by the row.
local function open_menu(self, x, y)
  local row = current(self)
  if self.state.mode ~= "files" or row == nil or row.dir or not is_html(row.path) then return end
  self.cache.menu = { path = row.path, x = x, y = y, selected = 1 }
  self:redraw()
end

local function choose(self, i)
  local path = self.cache.menu.path
  close_menu(self)
  MENU[i][2](self, path)
  self:redraw()
end

local MENU_KEYS = {
  enter = function(self) choose(self, self.cache.menu.selected) end,
}
for key, by in pairs{ j = 1, down = 1, k = -1, up = -1 } do
  MENU_KEYS[key] = function(self)
    local menu = self.cache.menu
    menu.selected = (menu.selected - 1 + by) % #MENU + 1
    self:redraw()
  end
end

-- The menu item at a cell of the block.
local function menu_at(menu, x, y)
  local i = y - (menu.top or y)
  if menu.left and x >= menu.left and x < menu.left + MENU_WIDTH and MENU[i] then return i end
  return nil
end

-- Drawing --------------------------------------------------------------------

local function draw_menu(self, frame)
  local c, menu = self.cache, self.cache.menu
  if menu.y == nil then
    menu.x, menu.y = 5, HEADER + 1
    local row = index_of(c.tree, menu.path)
    for y = 1, frame.height do
      if row and c.list and c.list:at(1, HEADER + y) == row then menu.y = HEADER + y end
    end
  end
  menu.left = clamp(menu.x, 1, math.max(1, frame.width - MENU_WIDTH + 1))
  -- The row above the first item. The menu goes above the pointer if there's no room below.
  menu.top = menu.y
  if menu.y - HEADER + #MENU > frame.height then menu.top = math.max(HEADER, menu.y - #MENU - 1) end
  for i, item in ipairs(MENU) do
    local label = rex.text.pad(" " .. item[1], MENU_WIDTH)
    frame:print(menu.left, menu.top - HEADER + i, (i == menu.selected and menu_selected or menu_style)(label))
  end
end

local function draw_header(self, frame)
  local c, mode = self.cache, self.state.mode
  local files = c.info and c.info.files or {}
  local left = " Files "
  local right = " Changes" .. (#files > 0 and (" " .. #files) or "") .. " "
  local x = frame:print(1, 1, mode == "files" and tab_on(left) or dim(left))
  c.tab_split = x
  c.tab_end = frame:print(x, 1, mode == "changes" and tab_on(right) or dim(right))
  local add, del = 0, 0
  for _, file in ipairs(files) do add, del = add + file.add, del + file.del end
  if add + del > 0 and frame.width >= 34 then
    frame:print_right(1, green("+" .. add), " ", red("−" .. del), " ")
  end

  local where = self.state.cwd and basename(self.state.cwd) or ""
  if c.info then
    where = basename(c.root) .. " ⎇ "
    if c.info.butler then
      where = where .. (c.branches and (#c.branches > 0 and table.concat(c.branches, ", ") or "no applied branches") or "GitButler")
    else
      where = where .. (c.info.head == "(detached)" and ("detached " .. (c.info.oid or ""):sub(1, 7)) or c.info.head or "")
      if c.info.ahead > 0 then where = where .. " ↑" .. c.info.ahead end
      if c.info.behind > 0 then where = where .. " ↓" .. c.info.behind end
    end
  end
  frame:print(2, 2, dim(rex.text.truncate(clean(where), math.max(1, frame.width - 2))))
end

local function draw_files(self, frame)
  local c = self.cache
  local rows = c.tree or {}
  if #rows == 0 then
    frame:print(2, 1, dim(c.loaded and (self.state.cwd and "No files" or "Focus a terminal to pick a folder") or "Loading…"))
    return
  end
  local items = {}
  for i, row in ipairs(rows) do
    local mark = c.marks and c.marks[row.path]
    local arrow = row.dir and (row.open and "▾ " or "▸ ") or "  "
    local name = clean(row.name)
    items[i] = {
      string.rep("  ", row.depth) .. arrow .. name .. (row.dir and "/" or ""),
      mark and (MARK[mark] or yellow)(mark) or "",
    }
    if row.dir then items[i][1] = blue(items[i][1]) end
  end
  c.list = frame:list{
    items = items,
    columns = { math.max(1, frame.width - 3), 1 },
    selected = index_of(rows, self.state.row),
    selected_style = selected_style,
    last = c.list,
  }
end

local function draw_diff(self, frame)
  local c = self.cache
  local rows = c.diff or {}
  c.diff_height = frame.height
  c.scroll = clamp(c.scroll or 0, 0, math.max(0, #rows - frame.height))
  local width = math.max(1, frame.width - 7)
  for y = 1, frame.height do
    local row = rows[c.scroll + y]
    if row == nil then break end
    local kind, text = row[1], rex.text.truncate(row[3], width)
    if kind == "@" then
      frame:print(1, y, cyan(rex.text.truncate(row[3], frame.width)))
    else
      local number = string.format("%5d ", row[2])
      if kind == "+" then frame:print(1, y, green(number .. "+" .. text))
      elseif kind == "-" then frame:print(1, y, red(number .. "-" .. text))
      else frame:print(1, y, dim(number), " ", text) end
    end
  end
end

local function draw_changes(self, frame)
  local c = self.cache
  local files = c.info and c.info.files or {}
  if #files == 0 then
    frame:print(2, 1, dim(not c.loaded and "Loading…" or c.info and "No uncommitted changes" or "Not a Git repository"))
    return
  end
  local items, longest = {}, 1
  for i, file in ipairs(files) do
    local dir, name = file.path:match("^(.*/)([^/]+/?)$")
    name = clean(name or file.path)
    longest = math.max(longest, rex.text.width(name))
    items[i] = {
      MARK[file.status](file.status),
      name,
      dim(clean(dir or "")),
      file.add > 0 and green("+" .. file.add) or "",
      file.del > 0 and red("−" .. file.del) or "",
    }
  end
  local height = clamp(#files, 1, math.max(3, math.floor(frame.height * 0.35)))
  local top, rest = frame:cut_top(math.min(height, frame.height))
  -- What the letter, the counts, and the gaps between columns leave over.
  local room = math.max(2, frame.width - 16)
  local name_width = math.min(longest, math.max(1, room - 1))
  c.list = top:list{
    items = items,
    columns = {
      1,
      name_width,
      room - name_width,
      { width = 5, align = "right" },
      { width = 5, align = "right" },
    },
    selected = index_of(files, self.state.file),
    selected_style = selected_style,
    last = c.list,
  }
  c.list_rows = top.height
  if rest.height < 2 then c.diff_top = nil return end
  local rule, body = rest:cut_top(1)
  local title = clean(self.state.file or "")
  rule:print(1, 1, dim("── "), bold(rex.text.truncate_left(title, math.max(1, rule.width - 6))), " ", dim(string.rep("─", rule.width)))
  c.diff_top = top.height + 1
  draw_diff(self, body)
end

local function start(self)
  local s, c = self.state, self.cache
  s.mode = s.mode or (self.options.mode == "files" and "files" or "changes")
  s.open = s.open or {}
  c.started = true
  c.wake = function() refresh(self) end
  live[self.id] = self
  self:after(0, function()
    self:set_title(s.mode == "files" and "Files" or "Changes")
    refresh(self, true)
  end)
  self:every(POLL, function() refresh(self) end)
end

local T = {
  name = "dotfiles.panel.side",
  title = "Files and Changes",
  description = "Shows the folder tree or the uncommitted Git changes of the focused terminal's folder.",
  options = { mode = "string?", anchor = "string?" },
}

function T.draw(self, frame)
  if not self.cache.started then start(self) end
  local c = self.cache
  if frame.height < 6 or frame.width < 12 then return end
  local head, rest = frame:cut_top(HEADER)
  local body, foot = rest:cut_bottom(1)
  draw_header(self, head)
  if c.note then
    foot:print(1, 1, yellow(rex.text.truncate(c.note, foot.width)))
  elseif c.menu then
    foot:hints{ { key = "enter", label = "choose" }, { key = "esc", label = "cancel" } }
  elseif self.state.mode == "files" and is_html(self.state.row or "") then
    foot:hints{ { key = "enter", label = "source" }, { key = "o", label = "open in…" }, { key = "tab", label = "changes" } }
  elseif self.state.mode == "files" then
    foot:hints{ { key = "enter", label = "open" }, { key = "tab", label = "changes" }, { key = "q", label = "close" } }
  else
    foot:hints{
      { key = "enter", label = "open" },
      { key = "c", label = c.info and c.info.butler and "GitButler" or "commit" },
      { key = "tab", label = "files" },
    }
  end
  if self.state.mode == "files" then draw_files(self, body) else draw_changes(self, body) end
  if c.menu then draw_menu(self, body) end
end

local function top_row(self) select_row(self, 1) end
local function last_row(self) select_row(self, #(rows_of(self))) end

T.keys = {
  j = function(self) move(self, 1) end,
  k = function(self) move(self, -1) end,
  down = function(self) move(self, 1) end,
  up = function(self) move(self, -1) end,
  g = top_row,
  G = last_row,
  home = top_row,
  ["end"] = last_row,
  space = function(self) page(self, 1) end,
  b = function(self) page(self, -1) end,
  pagedown = function(self) page(self, 1) end,
  pageup = function(self) page(self, -1) end,
  ["ctrl+d"] = function(self) page(self, 1) end,
  ["ctrl+u"] = function(self) page(self, -1) end,
  h = fold,
  left = fold,
  l = unfold,
  right = unfold,
  enter = activate,
  o = function(self) open_menu(self) end,
  escape = function() end,
  c = function(self) if self.state.mode == "changes" then commit(self) end end,
  r = function(self) self.cache.note = nil refresh(self, true) end,
  tab = function(self) show(self, self.state.mode == "files" and "changes" or "files") end,
  q = function(self) self:close() end,
}

-- While the menu is open, keys work the menu, and any other key closes it.
for key, run in pairs(T.keys) do
  T.keys[key] = function(self)
    if self.cache.menu then (MENU_KEYS[key] or close_menu)(self) else run(self) end
  end
end

T.on = {
  mouse = function(self, ev)
    local c = self.cache
    local y = ev.y - HEADER
    local in_diff = self.state.mode == "changes" and c.diff_top and y > c.diff_top
    if c.menu and (ev.kind == "press" or ev.kind == "wheel") then
      local i = ev.kind == "press" and menu_at(c.menu, ev.x, ev.y)
      if i then choose(self, i) return end
      close_menu(self)
      if ev.button ~= "right" then return end
    end
    if ev.kind == "wheel" then
      if in_diff then scroll_diff(self, ev.dy * 3)
      elseif c.list then c.list:scroll(ev.dy * 3) self:redraw() end
      return
    end
    local mods = ev.mods or ""
    local secondary = ev.button == "right" or (ev.button == "left" and mods:find("ctrl", 1, true) ~= nil)
    if ev.kind ~= "press" or not (secondary or ev.button == "left") then return end
    if ev.y == 1 and c.tab_split and ev.x < (c.tab_end or 0) then
      show(self, ev.x < c.tab_split and "files" or "changes")
      return
    end
    if y < 1 or in_diff or c.list == nil then return end
    if self.state.mode == "changes" and y > (c.list_rows or 0) then return end
    local i = c.list:at(ev.x, ev.y)
    if i == nil then return end
    select_row(self, i)
    if self.state.mode ~= "files" then return end
    if secondary then open_menu(self, ev.x, ev.y) return end
    local row = current(self)
    -- Rex doesn't tell blocks about Command, so Option is the shortcut.
    if row and not row.dir and is_html(row.path) and mods:find("alt", 1, true) then browse(self, row.path)
    else activate(self) end
  end,
}

T.methods = {
  show = {
    description = "Switch the panel to a mode: files or changes.",
    args = { mode = "string" },
    run = function(self, args)
      if args.mode ~= "files" and args.mode ~= "changes" then error("mode must be files or changes", 0) end
      show(self, args.mode)
      return { mode = self.state.mode }
    end,
  },
  status = {
    description = "Return the panel's mode, folder, selection, and changed files.",
    args = {},
    run = function(self)
      local files = {}
      for i, file in ipairs(self.cache.info and self.cache.info.files or {}) do
        files[i] = { path = file.path, status = file.status, added = file.add, removed = file.del }
      end
      return {
        mode = self.state.mode or self.options.mode or "changes",
        cwd = self.state.cwd,
        root = self.cache.root,
        selected = self.state.mode == "files" and self.state.row or self.state.file,
        files = rex.json.array(files),
      }
    end,
  },
}

rex.block_type(T)
