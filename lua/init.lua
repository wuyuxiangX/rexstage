-- rexstage: native WebKit multi-tab stage panes for Rex.
--
-- Add this to ~/.config/rex/init.lua:
--
--   require("rexstage").setup{}
--
-- Options, with their defaults:
--
--   require("rexstage").setup{
--     key = "shift+cmd+b",           -- open a stage pane; false for no shortcut
--     open_with_key = "shift+cmd+o", -- Raycast-style Open With picker for terminal links/files; false to disable
--     split = "right",               -- right, left, above, or below
--     ratio = 0.5,                   -- the share of the split the stage pane gets
--     home = "",                     -- the target a new pane opens; empty focuses the address bar
--   }

local M = {}

local TERMINAL = "com.superlogical.terminal"
local SHELL = "com.superlogical.terminal.shell"
local HOME = os.getenv("HOME") or "/"
local APPDIR = "@APPDIR@"
if APPDIR:sub(1, 1) == "@" then APPDIR = HOME .. "/Applications" end
local APP = APPDIR .. "/RexStage.app"
local PANE = APP .. "/Contents/Resources/rexstage-pane"
local CLI = APP .. "/Contents/Resources/rexstage"

local defaults = {
  key = "shift+cmd+b",
  open_with_key = "shift+cmd+o",
  split = "right",
  ratio = 0.5,
  home = "",
}

local placement = {
  right = { direction = "horizontal", side = "after" },
  left = { direction = "horizontal", side = "before" },
  below = { direction = "vertical", side = "after" },
  above = { direction = "vertical", side = "before" },
}

local function pane_block(url)
  return rex.layout.block{
    flavor = SHELL,
    label = "stage",
    options = { command = { "env", "REXSTAGE_FOCUS=true", PANE, url or "" } },
  }
end

local function current_cwd(ctx)
  if ctx and ctx.block_id then
    local ok, proc = pcall(rex.block.call, TERMINAL, "process", { block_id = ctx.block_id })
    if ok and type(proc) == "table" then
      if type(proc.foreground) == "table" and proc.foreground.cwd and proc.foreground.cwd ~= "" then
        return proc.foreground.cwd
      end
      if type(proc.ancestors) == "table" then
        for _, a in ipairs(proc.ancestors) do
          if type(a) == "table" and a.cwd and a.cwd ~= "" then return a.cwd end
        end
      end
      if proc.home and proc.home ~= "" then return proc.home end
    end
    local ok2, pwd = pcall(rex.block.call, TERMINAL, "pwd", { block_id = ctx.block_id })
    if ok2 and type(pwd) == "table" and pwd.path and pwd.path ~= "" then return pwd.path end
  end
  return HOME
end

function M.setup(opts)
  local cfg = {}
  for k, v in pairs(defaults) do cfg[k] = v end
  if type(opts) == "table" then
    for k, v in pairs(opts) do cfg[k] = v end
  end

  local where = placement[cfg.split]
  if where == nil then
    error("rexstage: split must be right, left, above, or below, not " .. tostring(cfg.split), 0)
  end
  if type(cfg.ratio) ~= "number" or cfg.ratio <= 0 or cfg.ratio >= 1 then
    error("rexstage: ratio must be a number between 0 and 1, not " .. tostring(cfg.ratio), 0)
  end

  rex.action{
    name = "rexstage_open",
    title = "Stage: Open Stage Pane",
    description = "Open a RexStage native WebKit preview pane beside this pane.",
    category = "Stage",
    keywords = "stage browser web webkit safari url page preview html image video pdf localhost",
    args = { url = "string?" },
    run = function(ctx, args)
      local split, err = rex.session.new_split{
        anchor_id = ctx and ctx.block_id or nil,
        direction = where.direction,
        side = where.side,
        ratio = where.side == "after" and (1 - cfg.ratio) or cfg.ratio,
        focus = true,
        layout = pane_block(args and args.url or cfg.home),
      }
      if err ~= nil then error(err, 0) end
      return split
    end,
  }

  rex.action{
    name = "rexstage_open_tab",
    title = "Stage: Open Stage Tab",
    description = "Open a RexStage native WebKit preview pane in a new Rex tab.",
    category = "Stage",
    keywords = "stage browser web webkit safari url page tab window",
    args = { url = "string?" },
    run = function(ctx, args)
      local w, err = rex.session.new_window{ layout = pane_block(args and args.url or cfg.home) }
      if err ~= nil then error(err, 0) end
      return w
    end,
  }

  rex.action{
    name = "rexstage_remote",
    title = "Stage: Open Remote Hub",
    description = "Open RexStage Remote Hub on your iPad, iPhone, or remote Mac (all Stage tabs + Tab deliverables + Inbox).",
    category = "Stage",
    keywords = "stage remote hub mobile ipad iphone preview md markdown html shelf inbox",
    run = function(ctx)
      local res = rex.exec({ CLI, "remote" }, { timeout = 15 })
      if res and res.code ~= 0 and res.stderr and res.stderr ~= "" then
        rex.ui.pick{
          title = "打开 Remote Hub 失败",
          placeholder = "按 Esc 关闭",
          items = { { id = "err", title = res.stderr:match("^[^\n]+") or "rexstage remote failed", subtitle = "检查远端 Rex 设置 → General → Remote Control" } },
        }
      end
    end,
  }

  rex.action{
    name = "rexstage_open_with",
    title = "Stage: Open Link or File With…",
    description = "Raycast-style picker for links & files in this terminal pane (RexStage vs Default App vs Finder).",
    category = "Stage",
    keywords = "stage open with raycast link file url image video pdf html markdown preview",
    run = function(ctx)
      local view = rex.session.view{}
      local sid = (type(view) == "table" and type(view.session_id) == "string") and view.session_id or ""
      local bid = (ctx and type(ctx.block_id) == "string") and ctx.block_id or ""
      local cwd = current_cwd(ctx)

      local argv = { CLI, "capture-targets", "--cwd", cwd }
      if sid ~= "" then table.insert(argv, "-s"); table.insert(argv, sid) end
      if bid ~= "" then table.insert(argv, "-b"); table.insert(argv, bid) end

      local res = rex.exec(argv, { timeout = 8 })
      local targets = nil
      if res and res.code == 0 and res.stdout then
        local ok, decoded = pcall(rex.json.decode, res.stdout)
        if ok then targets = decoded end
      elseif res and res.code ~= 0 and res.stderr and res.stderr ~= "" then
        rex.ui.pick{
          title = "RexStage 扫描终端目标失败",
          placeholder = "按 Esc 关闭",
          items = { { id = "err", title = res.stderr:match("^[^\n]+") or "capture-targets failed", subtitle = cwd } },
        }
        return
      end

      if type(targets) ~= "table" or #targets == 0 then
        rex.ui.pick{
          title = "当前终端未发现可预览的文件或链接",
          placeholder = "按 Esc 关闭",
          items = {
            { id = "none", title = "未检测到 URL 或本地预览文件（HTML/图片/视频/PDF/MD）", subtitle = cwd },
          },
        }
        return
      end

      local pick_items = {}
      local by_id = {}
      for _, it in ipairs(targets) do
        by_id[it.id] = it
        table.insert(pick_items, {
          id = it.id,
          title = it.title,
          subtitle = it.subtitle,
        })
      end

      local chosen = rex.ui.pick{
        title = "Open With — 选择当前终端里的文件或链接",
        placeholder = "输入关键词过滤（回车选打开方式）…",
        items = pick_items,
      }
      if not chosen or chosen == "" then return end
      local item = by_id[chosen] or { id = chosen, title = chosen, subtitle = chosen, is_file = chosen:sub(1, 1) == "/" }

      local actions = {
        {
          id = "stage",
          title = "在 RexStage 右侧分屏打开（回车默认）",
          subtitle = "复用当前 Rex Tab 多 Tab 分屏 · 支持实时热更新",
        },
        {
          id = "remote",
          title = "推送到远端设备预览（iPad / iPhone / Remote Mac）",
          subtitle = "走 Rex 加密端口转发直接打开渲染页（支持 MD / HTML / 图 / 视频 / PDF）",
        },
        {
          id = "stage_new",
          title = "在 RexStage 新开独立分屏打开",
          subtitle = "并排对照预览",
        },
        {
          id = "default",
          title = "用系统默认软件打开",
          subtitle = item.is_file and "预览 / QuickTime / 默认编辑器" or "系统默认浏览器",
        },
      }
      if item.is_file then
        table.insert(actions, {
          id = "finder",
          title = "在 Finder 中显示",
          subtitle = item.subtitle,
        })
      end
      table.insert(actions, {
        id = "copy",
        title = item.is_file and "复制文件路径" or "复制链接地址",
        subtitle = item.subtitle,
      })

      local how = rex.ui.pick{
        title = "Open With: " .. (item.title or chosen),
        placeholder = "选择打开方式（回车直接进右侧 RexStage）…",
        items = actions,
      }
      if not how or how == "" then return end

      if how == "stage" or how == "stage_new" then
        local open_argv = { CLI, "open", "--no-wait" }
        if sid ~= "" then table.insert(open_argv, "-s"); table.insert(open_argv, sid) end
        if bid ~= "" then table.insert(open_argv, "-b"); table.insert(open_argv, bid) end
        if how == "stage_new" then table.insert(open_argv, "--new-pane") end
        table.insert(open_argv, chosen)
        rex.exec(open_argv, { timeout = 15 })
      elseif how == "remote" then
        rex.exec({ CLI, "remote", chosen }, { timeout = 15 })
      elseif how == "default" then
        rex.exec({ CLI, "open-external", chosen }, { timeout = 5 })
      elseif how == "finder" then
        rex.exec({ "/usr/bin/open", "-R", chosen }, { timeout = 5 })
      elseif how == "copy" then
        rex.exec({ "/bin/sh", "-c", 'printf "%s" "$1" | pbcopy', "_", chosen }, { timeout = 5 })
      end
    end,
  }

  if cfg.key then
    rex.bind(cfg.key, "rexstage_open")
  end
  if cfg.open_with_key then
    rex.bind(cfg.open_with_key, "rexstage_open_with")
  end
end

return M
