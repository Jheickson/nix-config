-- Review: a git review panel for Neovim (mochi.nvim).
--
-- Shows the working tree against HEAD: changed files on the left, their diff
-- on the right, and the actions that matter before committing: stage/unstage,
-- commit, open the file. Opens as a full-screen float from :Review or
-- <leader>gr.

local m = require("mochi")

local M = {}

local active -- the open instance, so :Review focuses it instead of stacking

local function setup_theme()
	Mochi.util.theme("Review", function(p)
		return {
			-- Keep the screen background transparent, like the rest of Neovim
			Bg = { fg = p.text },
			Border = { fg = p.border },
			PanelTitle = { fg = p.accent, bold = true },
			Branch = { fg = p.accent, bold = true },
			Add = { fg = p.ok },
			Del = { fg = p.err },
			Hunk = { fg = p.info },
			M = { fg = p.warn },
			A = { fg = p.ok },
			D = { fg = p.err },
			R = { fg = p.info },
			Q = { fg = p.muted, bold = true },
			Staged = { fg = p.ok, bold = true },
			Unstaged = { fg = p.warn, bold = true },
			Partial = { fg = p.info, bold = true },
			Untracked = { fg = p.muted, bold = true },
			ToastOk = { fg = p.ok, bg = p.surface },
			ToastWarn = { fg = p.warn, bg = p.surface },
			ToastErr = { fg = p.err, bg = p.surface },
			ToastBorder = { fg = p.border, bg = p.surface },
			EmptyIcon = { fg = p.ok, bold = true },
			EmptyWarn = { fg = p.warn, bold = true },
			Key = { fg = p.accent, bold = true },
			InputBg = { fg = p.text },
		}
	end)
end

-- ---------------------------------------------------------------------------
-- git plumbing

local function trim(s)
	return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function run(cmd, cwd, timeout)
	return vim.system(cmd, { cwd = cwd, text = true }):wait(timeout or 8000)
end

local function git(root, args, timeout)
	local cmd = { "git", "-C", root }
	for _, a in ipairs(args) do
		cmd[#cmd + 1] = a
	end
	return run(cmd, root, timeout)
end

local function first_line(s)
	for line in (s or ""):gmatch("[^\r\n]+") do
		line = trim(line)
		if line ~= "" then
			return line
		end
	end
	return nil
end

local function find_root()
	local res = run({ "git", "rev-parse", "--show-toplevel" }, vim.fn.getcwd(), 3000)
	if res.code ~= 0 then
		return nil
	end
	local root = trim(res.stdout)
	if root == "" then
		return nil
	end
	return vim.fs.normalize(root)
end

local function parse_nul(s)
	local out = {}
	local pos = 1
	while pos <= #s do
		local z = s:find("\0", pos, true)
		if not z then
			break
		end
		out[#out + 1] = s:sub(pos, z - 1)
		pos = z + 1
	end
	return out
end

local function status_style(ch)
	if ch == "A" then
		return "MochiReview.A"
	elseif ch == "D" then
		return "MochiReview.D"
	elseif ch == "R" or ch == "C" then
		return "MochiReview.R"
	elseif ch == "M" or ch == "T" then
		return "MochiReview.M"
	elseif ch == "?" or ch == "U" then
		return "MochiReview.Q"
	end
	return "MochiMuted"
end

local function parse_status(out)
	local fields = parse_nul(out)
	local entries = {}
	local i = 1
	while i <= #fields do
		local entry = fields[i]
		i = i + 1
		if #entry >= 4 then
			local x, y, path = entry:sub(1, 1), entry:sub(2, 2), entry:sub(4)
			local old_path
			if x == "R" or x == "C" or y == "R" or y == "C" then
				old_path = fields[i]
				i = i + 1
			end
			local staged = x ~= " " and x ~= "?"
			local unstaged = y ~= " "
			entries[#entries + 1] = {
				path = path,
				old_path = old_path,
				x = x,
				y = y,
				staged = staged,
				unstaged = unstaged,
				untracked = x == "?" and y == "?",
			}
		end
	end
	return entries
end

local function parse_numstat(out)
	local fields = parse_nul(out)
	local map = {}
	local i = 1
	while i <= #fields do
		local head = fields[i]
		local add, del, at = head:match("^([%d%-]+)\t([%d%-]+)\t()")
		if add then
			local path
			if at > #head then
				-- rename: empty path, then old and new paths
				path = fields[i + 2]
				i = i + 3
			else
				path = head:sub(at)
				i = i + 1
			end
			if path then
				map[path] = {
					add = add ~= "-" and tonumber(add) or nil,
					del = del ~= "-" and tonumber(del) or nil,
					binary = add == "-",
				}
			end
		else
			i = i + 1
		end
	end
	return map
end

local function untracked_stats(root, rel)
	local abs = root .. "/" .. rel
	local st = vim.uv.fs_stat(abs)
	if not st or st.type ~= "file" or st.size > 1024 * 1024 then
		return { binary = true }
	end
	local fd = io.open(abs, "rb")
	if not fd then
		return {}
	end
	local data = fd:read("*a")
	fd:close()
	if not data or data:find("\0", 1, true) then
		return { binary = true }
	end
	local lines = 0
	if #data > 0 then
		lines = select(2, data:gsub("\n", "\n"))
		if data:sub(-1) ~= "\n" then
			lines = lines + 1
		end
	end
	return { add = lines, del = 0 }
end

--- Parse a unified diff into lines with old/new line numbers.
local function parse_diff(out)
	local lines = {}
	local old_ln, new_ln = 0, 0
	local first_line
	for raw in (out or ""):gmatch("[^\n]*\n?") do
		if raw == "" then
			break
		end
		local line = raw:gsub("\n$", ""):gsub("\r$", "")
		local hunk_old, hunk_new = line:match("^@@ %-(%d+)[,%d]* %+(%d+)[,%d]* @@")
		if hunk_old then
			old_ln, new_ln = tonumber(hunk_old), tonumber(hunk_new)
			first_line = first_line or new_ln
			lines[#lines + 1] = { kind = "hunk", text = line }
		elseif
			line:match("^diff %-%-git ")
			or line:match("^index ")
			or line:match("^%-%-%- ")
			or line:match("^%+%+%+ ")
			or line:match("^new file mode")
			or line:match("^deleted file mode")
			or line:match("^old mode")
			or line:match("^new mode")
			or line:match("^similarity index")
			or line:match("^rename from")
			or line:match("^rename to")
		then
			-- handled by the header around the diff
		elseif line:match("^Binary files ") or line == "GIT binary patch" then
			lines[#lines + 1] = { kind = "meta", text = line }
		elseif line:sub(1, 1) == "+" then
			lines[#lines + 1] = { kind = "add", sign = "+", text = line:sub(2), new = new_ln }
			new_ln = new_ln + 1
		elseif line:sub(1, 1) == "-" then
			lines[#lines + 1] = { kind = "del", sign = "-", text = line:sub(2), old = old_ln }
			old_ln = old_ln + 1
		elseif line:sub(1, 1) == " " then
			lines[#lines + 1] = { kind = "ctx", sign = " ", text = line:sub(2), old = old_ln, new = new_ln }
			old_ln = old_ln + 1
			new_ln = new_ln + 1
		elseif line:sub(1, 1) == "\\" then
			lines[#lines + 1] = { kind = "meta", text = line }
		end
	end
	return lines, first_line
end

local function diff_from_text(text)
	local lines = {}
	local n = 0
	for raw in (text or ""):gmatch("[^\n]*\n?") do
		if raw == "" then
			break
		end
		local line = raw:gsub("\n$", ""):gsub("\r$", "")
		n = n + 1
		lines[#lines + 1] = { kind = "add", sign = "+", text = line, new = n }
	end
	return lines, 1
end

-- ---------------------------------------------------------------------------
-- UI pieces

local function MakePanel(title, opts, children)
	opts = opts or {}
	local height = opts.height
	if type(height) == "function" then
		height = function()
			return opts.height() - 2
		end
	elseif type(height) == "number" then
		height = height - 2
	end
	local props = {
		position = "relative",
		border = "single",
		border_style = "MochiReview.Border",
		height = height,
		padding = { 0, 1 },
		grow = opts.grow,
		basis = opts.basis,
		min_width = opts.min_width,
	}
	for _, child in ipairs(children) do
		props[#props + 1] = child
	end
	local title_text = type(title) == "function" and function()
		return " " .. title() .. " "
	end or (" " .. title .. " ")
	props[#props + 1] = m.block({
		position = "absolute",
		top = 0,
		left = 1,
		height = 1,
		m.inline(title_text, "MochiReview.PanelTitle"),
	})
	return m.block(props)
end

local function DiffLine(line, num_w)
	if line.kind == "hunk" then
		return m.block({
			line.text,
			style = "MochiReview.Hunk",
			white_space = "nowrap",
			overflow_x = "hidden",
			text_overflow = "…",
			padding_left = num_w * 2 + 5,
		})
	end
	if line.kind == "meta" then
		return m.block({
			"  " .. line.text,
			style = "MochiMuted",
			white_space = "nowrap",
			overflow_x = "hidden",
			text_overflow = "…",
		})
	end
	local is_add = line.kind == "add"
	local is_del = line.kind == "del"
	local code_style = is_add and "MochiReview.Add" or is_del and "MochiReview.Del" or "MochiText"
	local num_style = is_add and "MochiReview.Add" or is_del and "MochiReview.Del" or "MochiMuted"
	local sign_style = code_style
	return m.flex({
		width = "full",
		white_space = "nowrap",
		m.flex({
			width = num_w,
			justify = "end",
			m.inline(line.old and tostring(line.old) or "", num_style),
		}),
		m.inline(" "),
		m.flex({
			width = num_w,
			justify = "end",
			m.inline(line.new and tostring(line.new) or "", num_style),
		}),
		m.inline(" "),
		m.inline(line.sign, sign_style),
		m.inline(" "),
		m.block({
			line.text,
			grow = 1,
			basis = 0,
			white_space = "nowrap",
			overflow_x = "hidden",
			text_overflow = "…",
			style = code_style,
		}),
	})
end

local function file_status_label(e)
	if e.untracked then
		return "untracked", "MochiReview.Untracked"
	elseif e.staged and e.unstaged then
		return "partially staged", "MochiReview.Partial"
	elseif e.staged then
		return "staged", "MochiReview.Staged"
	end
	return "unstaged", "MochiReview.Unstaged"
end

-- ---------------------------------------------------------------------------
-- open()

function M.open()
	if active and active.valid() then
		active.focus()
		active.refresh()
		return
	end

	local ok_mochi, mochi = pcall(require, "mochi")
	if not ok_mochi then
		vim.notify("mochi.nvim is not available: " .. tostring(mochi), vim.log.levels.ERROR)
		return
	end
	local _ = mochi
	setup_theme()

	local root = find_root()

	local win = Mochi.window({
		position = "float",
		width = 0,
		height = 0,
		border = "none",
		minimal = true,
		enter = true,
		backdrop = false,
		wo = {
			winhighlight = table.concat({
				"Normal:MochiReview.Bg",
				"NormalFloat:MochiReview.Bg",
				"NormalNC:MochiReview.Bg",
				"FloatBorder:MochiReview.Border",
				"FloatTitle:MochiReview.PanelTitle",
			}, ","),
		},
	})
	local view = Mochi.view(win, { hide_cursor = true, press_key = false })

	local dims = m.signal({ rows = view:rows(), cols = view:columns() })
	local files = m.signal({})
	local selected = m.signal(1)
	local diff = m.signal({ path = nil, lines = {}, loading = false, error = nil, first_line = 1 })
	local scroll = m.signal(0)
	local repo = m.signal(nil)
	local toast = m.signal(nil)
	local has_head = false

	local diff_job
	local commit_job
	local diff_token = 0
	local closed = false

	local toast_timer = assert(vim.uv.new_timer())
	local function flash(text, kind)
		if closed then
			return
		end
		toast({ text = text, kind = kind or "ok" })
		toast_timer:stop()
		toast_timer:start(
			2200,
			0,
			vim.schedule_wrap(function()
				if not closed then
					toast(nil)
				end
			end)
		)
	end

	local resize_au = vim.api.nvim_create_autocmd("VimResized", {
		group = vim.api.nvim_create_augroup("review-resize-" .. tostring(win.id or 0), { clear = true }),
		callback = function()
			vim.schedule(function()
				if not closed and view then
					dims({ rows = view:rows(), cols = view:columns() })
				end
			end)
		end,
	})

	local function metrics()
		local d = dims()
		local body_h = math.max(8, d.rows - 2)
		local left_w = math.max(30, math.min(44, math.floor(d.cols * 0.42)))
		local actions_h = 8
		local changes_h = math.max(5, body_h - actions_h - 1)
		return {
			rows = d.rows,
			cols = d.cols,
			body_h = body_h,
			left_w = left_w,
			actions_h = actions_h,
			changes_h = changes_h,
			files_visible = math.max(1, changes_h - 2),
			diff_visible = math.max(1, body_h - 3),
		}
	end

	local function selected_entry()
		return files()[selected()]
	end

	local function load_diff(entry)
		diff_token = diff_token + 1
		local token = diff_token
		if diff_job then
			pcall(function()
				diff_job:kill(15)
			end)
			diff_job = nil
		end
		scroll(0)
		if not entry then
			diff({ path = nil, lines = {}, loading = false, error = nil, first_line = 1 })
			return
		end
		if entry.untracked then
			local abs = root .. "/" .. entry.path
			local st = vim.uv.fs_stat(abs)
			if st and st.size > 1024 * 1024 then
				diff({
					path = entry.path,
					lines = {},
					loading = false,
					error = "File too large to preview",
					first_line = 1,
				})
				return
			end
			local ok, lines = pcall(function()
				local fd = assert(io.open(abs, "rb"))
				local data = fd:read("*a")
				fd:close()
				if not data or data:find("\0", 1, true) then
					return nil
				end
				return data
			end)
			if ok and lines then
				local parsed, first = diff_from_text(lines)
				diff({
					path = entry.path,
					lines = parsed,
					loading = false,
					error = nil,
					first_line = first,
				})
			else
				diff({
					path = entry.path,
					lines = {},
					loading = false,
					error = "Binary or unreadable file",
					first_line = 1,
				})
			end
			return
		end
		diff({ path = entry.path, lines = {}, loading = true, error = nil, first_line = 1 })
		local args = { "diff", "--no-ext-diff", "--no-color", "--unified=3" }
		if has_head then
			args[#args + 1] = "HEAD"
		else
			args[#args + 1] = "--cached"
		end
		args[#args + 1] = "--"
		args[#args + 1] = entry.path
		local cmd = { "git", "-C", root }
		for _, a in ipairs(args) do
			cmd[#cmd + 1] = a
		end
		diff_job = vim.system(cmd, { cwd = root, text = true }, function(res)
			vim.schedule(function()
				if closed or token ~= diff_token then
					return
				end
				diff_job = nil
				if res.code ~= 0 and (res.stdout or "") == "" then
					diff({
						path = entry.path,
						lines = {},
						loading = false,
						error = first_line(res.stderr) or "git diff failed",
						first_line = 1,
					})
				else
					local lines, first = parse_diff(res.stdout)
					diff({
						path = entry.path,
						lines = lines,
						loading = false,
						error = nil,
						first_line = first or 1,
					})
				end
			end)
		end)
	end

	local function refresh(prefer_path)
		if closed or not root then
			return
		end
		local prev_path = prefer_path
		local cur = selected_entry()
		if not prev_path and cur then
			prev_path = cur.path
		end

		local head_res = git(root, { "rev-parse", "--verify", "-q", "HEAD" }, 3000)
		has_head = head_res.code == 0

		local branch_res = git(root, { "symbolic-ref", "--short", "-q", "HEAD" }, 3000)
		local branch = trim(branch_res.stdout)
		if branch_res.code ~= 0 or branch == "" then
			local short = git(root, { "rev-parse", "--short", "HEAD" }, 3000)
			branch = trim(short.stdout)
			if branch == "" then
				branch = "unborn"
			else
				branch = "HEAD " .. branch
			end
		end
		local ahead, behind = 0, 0
		local up = git(root, { "rev-list", "--left-right", "--count", "HEAD...@{upstream}" }, 3000)
		if up.code == 0 then
			local a, b = trim(up.stdout):match("^(%d+)%s+(%d+)$")
			if a then
				ahead, behind = tonumber(a), tonumber(b)
			end
		end
		repo({
			name = vim.fs.basename(root),
			branch = branch,
			ahead = ahead,
			behind = behind,
		})

		local status_res = git(root, { "status", "--porcelain=v1", "-z", "-uall" })
		local list = parse_status(status_res.code == 0 and status_res.stdout or "")
		local stat_args = { "diff", "--numstat", "-z" }
		if has_head then
			stat_args[#stat_args + 1] = "HEAD"
		else
			stat_args[#stat_args + 1] = "--cached"
		end
		local stat_res = git(root, stat_args)
		local stats = parse_numstat(stat_res.code == 0 and stat_res.stdout or "")
		for _, e in ipairs(list) do
			local s = stats[e.path]
			if not s and e.untracked then
				s = untracked_stats(root, e.path)
			end
			if s then
				e.add, e.del, e.binary = s.add, s.del, s.binary
			end
		end
		table.sort(list, function(a, b)
			return a.path < b.path
		end)
		files(list)
		local idx = 1
		if prev_path then
			for i, e in ipairs(list) do
				if e.path == prev_path then
					idx = i
					break
				end
			end
		end
		selected(idx)
		load_diff(list[idx])
	end

	local function run_git_action(args, ok_msg, err_prefix)
		local res = git(root, args)
		if res.code ~= 0 then
			flash(err_prefix or first_line(res.stderr) or "git failed", "err")
			return false
		end
		if ok_msg then
			flash(ok_msg, "ok")
		end
		refresh()
		return true
	end

	local function toggle_stage()
		local e = selected_entry()
		if not e then
			flash("No file selected", "warn")
			return
		end
		if e.unstaged then
			run_git_action({ "add", "-A", "--", e.path }, "Staged " .. e.path)
		else
			local paths = { "--" }
			if e.old_path then
				paths[#paths + 1] = e.old_path
			end
			paths[#paths + 1] = e.path
			local res = git(root, { "restore", "--staged", unpack(paths) })
			if res.code ~= 0 then
				local reset = { "reset", "-q", "HEAD" }
				vim.list_extend(reset, paths)
				res = git(root, reset)
			end
			if res.code ~= 0 then
				local cached = { "rm", "--cached", "-q" }
				vim.list_extend(cached, paths)
				res = git(root, cached)
			end
			if res.code ~= 0 then
				flash(first_line(res.stderr) or "Could not unstage", "err")
				return
			end
			flash("Unstaged " .. e.path, "ok")
			refresh()
		end
	end

	local function stage_all()
		if #files() == 0 then
			flash("Nothing to stage", "warn")
			return
		end
		run_git_action({ "add", "-A" }, "Staged all changes")
	end

	local function unstage_all()
		local res = git(root, { "reset", "-q" })
		if res.code ~= 0 then
			local fallback = git(root, { "rm", "--cached", "-r", "-q", "--", "." })
			if fallback.code ~= 0 then
				flash(first_line(res.stderr) or "Could not unstage", "err")
				return
			end
		end
		flash("Unstaged all changes", "ok")
		refresh()
	end

	local function scroll_by(dir)
		local visible = metrics().diff_visible
		local total = #diff().lines
		local max_scroll = math.max(0, total - visible)
		local step = math.max(1, math.floor(visible / 2))
		local next_scroll = math.max(0, math.min(max_scroll, scroll() + dir * step))
		scroll(next_scroll)
	end

	local function open_selected_file()
		local e = selected_entry()
		if not e then
			flash("No file selected", "warn")
			return
		end
		local abs = root .. "/" .. e.path
		if vim.fn.filereadable(abs) ~= 1 then
			flash(e.path .. " is not on disk", "err")
			return
		end
		local line = diff().path == e.path and diff().first_line or 1
		M.close()
		vim.schedule(function()
			vim.cmd.edit(vim.fn.fnameescape(abs))
			if line and line > 1 then
				pcall(vim.api.nvim_win_set_cursor, 0, { line, 0 })
			end
		end)
	end

	local function commit(message)
		if closed or not root then
			return
		end
		if commit_job then
			pcall(function()
				commit_job:kill(15)
			end)
		end
		commit_job = vim.system({ "git", "-C", root, "commit", "-m", message }, { cwd = root, text = true }, function(res)
			vim.schedule(function()
				if closed then
					return
				end
				commit_job = nil
				if res.code ~= 0 then
					local err = first_line(res.stderr) or first_line(res.stdout) or "commit failed"
					flash(err, "err")
				else
					local hash = (res.stdout or ""):match("%[.- (%x+)%]")
					flash(hash and ("Committed " .. hash) or "Committed", "ok")
				end
				refresh()
			end)
		end)
	end

	local function open_commit_popup()
		local list = files()
		local staged, add, del = 0, 0, 0
		for _, e in ipairs(list) do
			if e.staged then
				staged = staged + 1
				add = add + (e.add or 0)
				del = del + (e.del or 0)
			end
		end
		if staged == 0 then
			flash("Nothing staged — press S to stage all", "warn")
			return
		end
		local pop = Mochi.window({
			width = math.min(64, math.max(40, dims().cols - 16)),
			height = 7,
			border = "single",
			title = " Commit ",
			title_pos = "center",
			enter = true,
			dim = 0.35,
			wo = {
				winhighlight = table.concat({
					"Normal:MochiReview.Bg",
					"NormalFloat:MochiReview.Bg",
					"NormalNC:MochiReview.Bg",
					"FloatBorder:MochiReview.Border",
					"FloatTitle:MochiReview.PanelTitle",
				}, ","),
			},
		})
		local pview = Mochi.view(pop, { press_key = false, hide_cursor = false })
		local msg = m.signal("")
		local err = m.signal(nil)
		local pclosed = false
		local function pcleanup()
			if pclosed then
				return
			end
			pclosed = true
			pview:destroy()
		end
		local function pclose()
			pcleanup()
			if pop:win_valid() then
				pop:close()
			end
		end
		pop:on("WinClosed", pcleanup, { win = true })

		local function submit(value)
			local text = vim.trim(value or "")
			if text == "" then
				err("A commit message is required")
				return
			end
			pclose()
			commit(text)
		end

		pview:render(m.block({
			padding = { 1, 1 },
			m.flex({
				justify = "between",
				white_space = "nowrap",
				m.block({ staged .. (staged == 1 and " file staged" or " files staged") }),
				m.flex({
					m.inline("+" .. add, "MochiReview.Add"),
					m.inline(" "),
					m.inline("-" .. del, "MochiReview.Del"),
				}),
			}),
			m.input({
				value = msg,
				placeholder = "Commit message",
				auto_focus = true,
				esc = "blur",
				border = "single",
				border_style = "MochiReview.Border",
				focus_border_style = "MochiReview.Branch",
				padding = { 0, 1 },
				on_submit = submit,
				on_cancel = pclose,
			}),
			m.block({
				function()
					return err() or " "
				end,
				style = function()
					return err() and "MochiReview.Del" or "MochiMuted"
				end,
				height = 1,
				white_space = "nowrap",
				overflow_x = "hidden",
				text_overflow = "…",
			}),
		}))

		pop:map("n", "<Esc>", pclose)
		pop:map("n", "q", pclose)
	end

	-- -----------------------------------------------------------------------
	-- components and rendering

	local function FileRow(item)
		return m.button({
			width = "full",
			on_press = function()
				selected(item().index)
				load_diff(item().file)
			end,
			style = function()
				return item().index == selected() and "MochiSelected" or nil
			end,
			m.flex({
				width = "full",
				white_space = "nowrap",
				align = "center",
				m.inline({
					function()
						return item().index == selected() and "▎" or " "
					end,
					style = function()
						return item().index == selected() and "MochiSelectedBar" or nil
					end,
				}),
				m.flex({
					width = 2,
					m.block({
						function()
							return item().file.x
						end,
						width = 1,
						style = function()
							return status_style(item().file.x)
						end,
					}),
					m.block({
						function()
							return item().file.y
						end,
						width = 1,
						style = function()
							return status_style(item().file.y)
						end,
					}),
				}),
				m.inline(" "),
				m.block({
					function()
						return item().file.path
					end,
					grow = 1,
					basis = 0,
					white_space = "nowrap",
					overflow_x = "hidden",
					text_overflow = "…",
					style = function()
						return item().index == selected() and "MochiStrong" or "MochiText"
					end,
				}),
				m.inline(" "),
				m.flex({
					width = 5,
					justify = "end",
					m.inline({
						function()
							local f = item().file
							if f.binary then
								return "bin"
							end
							if f.add and f.add > 0 then
								return "+" .. f.add
							end
							return ""
						end,
						style = function()
							return item().file.binary and "MochiMuted" or "MochiReview.Add"
						end,
					}),
				}),
				m.inline(" "),
				m.flex({
					width = 5,
					justify = "end",
					m.inline({
						function()
							local f = item().file
							if f.del and f.del > 0 then
								return "-" .. f.del
							end
							return ""
						end,
						style = "MochiReview.Del",
					}),
				}),
				m.inline(" "),
			}),
		})
	end

	local visible_files = m.memo(function()
		local all = files()
		if #all == 0 then
			return {}
		end
		local vis = metrics().files_visible
		local sel = math.max(1, math.min(selected(), #all))
		local start = 1
		if #all > vis then
			start = math.max(1, math.min(sel - math.floor(vis / 2), #all - vis + 1))
		end
		local out = {}
		for i = start, math.min(#all, start + vis - 1) do
			out[#out + 1] = { file = all[i], index = i }
		end
		return out
	end)

	local function ActionRow(keys, label, run)
		local hovered = m.signal(false)
		return m.button({
			width = "full",
			on_press = run,
			on_hover = hovered,
			style = function()
				return hovered() and "MochiSelected" or nil
			end,
			m.flex({
				justify = "between",
				padding_left = 1,
				padding_right = 1,
				white_space = "nowrap",
				m.inline({
					function()
						return type(label) == "function" and label() or label
					end,
				}),
				m.inline({
					" " .. keys .. " ",
					style = function()
						return hovered() and "MochiKey" or "MochiReview.Key"
					end,
				}),
			}),
		})
	end

	local function EmptyState()
		return m.flex({
			direction = "column",
			justify = "center",
			align = "center",
			height = function()
				return metrics().body_h - 3
			end,
			m.inline("✓", "MochiReview.EmptyIcon"),
			m.block({ height = 1 }),
			m.inline("Working tree clean", "MochiStrong"),
			m.inline("nothing to review", "MochiMuted"),
		})
	end

	local function NoRepoState()
		return m.flex({
			direction = "column",
			justify = "center",
			align = "center",
			height = function()
				return view:rows()
			end,
			m.inline(" ! ", "MochiWarnBadge"),
			m.block({ height = 1 }),
			m.inline("Not a git repository", "MochiStrong"),
			m.inline("Open Review from a project under git", "MochiMuted"),
		})
	end

	local function Header()
		return m.block(function()
			local r = repo()
			if not r then
				return m.flex({
					height = 1,
					padding = { 0, 1 },
					align = "center",
					white_space = "nowrap",
					m.inline("Review", "MochiTitle"),
				})
			end
			local left = {
				m.inline(r.name, "MochiStrong"),
				m.inline("  "),
				m.inline(r.branch, "MochiReview.Branch"),
			}
			if r.ahead and r.ahead > 0 then
				left[#left + 1] = m.inline("  ↑" .. r.ahead, "MochiMuted")
			end
			if r.behind and r.behind > 0 then
				left[#left + 1] = m.inline("  ↓" .. r.behind, "MochiMuted")
			end
			local right = m.block(function()
				local list = files()
				if #list == 0 then
					return m.inline("✓ clean", "MochiReview.EmptyIcon")
				end
				local add, del, staged = 0, 0, 0
				for _, e in ipairs(list) do
					add = add + (e.add or 0)
					del = del + (e.del or 0)
					if e.staged then
						staged = staged + 1
					end
				end
				local items = {
					m.inline(#list .. (#list == 1 and " change" or " changes"), "MochiMuted"),
					m.inline("  "),
					m.inline("+" .. add, "MochiReview.Add"),
					m.inline(" "),
					m.inline("-" .. del, "MochiReview.Del"),
				}
				if staged > 0 then
					items[#items + 1] = m.inline("  " .. staged .. " staged", "MochiReview.Staged")
				end
				return m.flex({ justify = "end", white_space = "nowrap", align = "center", items })
			end)
			return m.flex({
				justify = "between",
				height = 1,
				padding = { 0, 1 },
				white_space = "nowrap",
				align = "center",
				m.flex({ white_space = "nowrap", align = "center", left }),
				right,
			})
		end)
	end

	local function ChangesPanel()
		return MakePanel(function()
			local n = #files()
			return n > 0 and (" Changes  " .. n .. " ") or " Changes "
		end, { height = function()
			return metrics().changes_h
		end }, {
			m.show(
				function()
					return #files() == 0
				end,
				m.flex({
					direction = "column",
					justify = "center",
					align = "center",
					height = function()
						return metrics().changes_h - 2
					end,
					m.inline("✓", "MochiReview.EmptyIcon"),
					m.inline("clean", "MochiMuted"),
				}),
				m.each(visible_files, function(item)
					return FileRow(item)
				end, {
					key = function(v)
						return v.file.path
					end,
				})
			),
		})
	end

	local function ActionsPanel()
		return MakePanel(" Actions ", { height = function()
			return metrics().actions_h
		end }, {
			ActionRow("s", function()
				local e = selected_entry()
				if e and not e.unstaged then
					return "Unstage file"
				end
				return "Stage file"
			end, toggle_stage),
			ActionRow("S", "Stage all", stage_all),
			ActionRow("u", "Unstage all", unstage_all),
			ActionRow("c", "Commit", open_commit_popup),
			ActionRow("↵", "Open file", open_selected_file),
			ActionRow("r", "Refresh", function()
				refresh()
				flash("Refreshed", "ok")
			end),
		})
	end

	local function DiffHeader()
		return m.block(function()
			local e = selected_entry()
			if not e then
				return m.block({ height = 1 })
			end
			local label, label_style = file_status_label(e)
			local d = diff()
			local visible = metrics().diff_visible
			local total = #d.lines
			local top = math.min(scroll(), math.max(0, total - visible))
			local info = ""
			if total > visible and not d.loading then
				local last = math.min(total, top + visible)
				info = ("%d–%d/%d"):format(top + 1, last, total)
			end
			local right = {
				m.inline(label, label_style),
			}
			if e.add and e.add > 0 then
				right[#right + 1] = m.inline("  +" .. e.add, "MochiReview.Add")
			end
			if e.del and e.del > 0 then
				right[#right + 1] = m.inline(" -" .. e.del, "MochiReview.Del")
			end
			if info ~= "" then
				right[#right + 1] = m.inline("  " .. info, "MochiMuted")
				right[#right + 1] = m.inline("  ^d/^u", "MochiFaint")
			end
			return m.flex({
				justify = "between",
				white_space = "nowrap",
				height = 1,
				gap = 1,
				m.block({
					e.old_path and (e.old_path .. " → " .. e.path) or e.path,
					grow = 1,
					basis = 0,
					white_space = "nowrap",
					overflow_x = "hidden",
					text_overflow = "…",
					style = "MochiStrong",
				}),
				m.flex({ white_space = "nowrap", right }),
			})
		end)
	end

	local function DiffBody()
		return m.block(function()
			local d = diff()
			local e = selected_entry()
			if not e then
				return EmptyState()
			end
			if d.loading then
				return m.flex({
					justify = "center",
					align = "center",
					height = function()
						return metrics().diff_visible
					end,
					m.loader({ name = "dots" }),
					m.inline("  loading diff…", "MochiMuted"),
				})
			end
			if d.error then
				return m.flex({
					direction = "column",
					justify = "center",
					align = "center",
					height = function()
						return metrics().diff_visible
					end,
					m.inline(" ! ", "MochiWarnBadge"),
					m.inline(d.error, "MochiMuted"),
				})
			end
			if #d.lines == 0 then
				return m.flex({
					justify = "center",
					align = "center",
					height = function()
						return metrics().diff_visible
					end,
					m.inline("No textual diff", "MochiMuted"),
				})
			end
			local visible = metrics().diff_visible
			local top = math.min(scroll(), math.max(0, #d.lines - visible))
			local max_digits = 1
			local num_w = 4
			local rows = {}
			for i = top + 1, math.min(#d.lines, top + visible) do
				local line = d.lines[i]
				if line.old then
					max_digits = math.max(max_digits, #tostring(line.old))
				end
				if line.new then
					max_digits = math.max(max_digits, #tostring(line.new))
				end
				rows[#rows + 1] = line
			end
			num_w = math.max(2, max_digits)
			local children = {}
			for _, line in ipairs(rows) do
				children[#children + 1] = DiffLine(line, num_w)
			end
			return m.block(children)
		end)
	end

	local function Toast()
		return m.show(
			function()
				return toast() ~= nil
			end,
			m.block({
				position = "absolute",
				bottom = 1,
				right = 1,
				z = 10,
				border = "single",
				border_style = "MochiReview.ToastBorder",
				padding = { 0, 1 },
				style = function()
					local kind = toast() and toast().kind or "ok"
					if kind == "err" then
						return "MochiReview.ToastErr"
					elseif kind == "warn" then
						return "MochiReview.ToastWarn"
					end
					return "MochiReview.ToastOk"
				end,
				m.inline(function()
					return toast() and toast().text or ""
				end),
			})
		)
	end

	local App = m.component(function()
		m.on_cleanup(function()
			if closed then
				return
			end
			closed = true
			if diff_job then
				pcall(function()
					diff_job:kill(15)
				end)
				diff_job = nil
			end
			if commit_job then
				pcall(function()
					commit_job:kill(15)
				end)
				commit_job = nil
			end
			toast_timer:stop()
			toast_timer:close()
			pcall(vim.api.nvim_del_autocmd, resize_au)
		end)

		m.use_key("j", function()
			local n = #files()
			if n > 0 then
				selected(selected() % n + 1)
				load_diff(selected_entry())
			end
		end)
		m.use_key("k", function()
			local n = #files()
			if n > 0 then
				selected((selected() - 2) % n + 1)
				load_diff(selected_entry())
			end
		end)
		m.use_key("<Down>", function()
			local n = #files()
			if n > 0 then
				selected(selected() % n + 1)
				load_diff(selected_entry())
			end
		end)
		m.use_key("<Up>", function()
			local n = #files()
			if n > 0 then
				selected((selected() - 2) % n + 1)
				load_diff(selected_entry())
			end
		end)
		m.use_key("gg", function()
			if #files() > 0 then
				selected(1)
				load_diff(selected_entry())
			end
		end)
		m.use_key("G", function()
			local n = #files()
			if n > 0 then
				selected(n)
				load_diff(selected_entry())
			end
		end)
		m.use_key("s", toggle_stage)
		m.use_key("S", stage_all)
		m.use_key("u", unstage_all)
		m.use_key("c", open_commit_popup)
		m.use_key("r", function()
			refresh()
			flash("Refreshed", "ok")
		end)
		m.use_key("<CR>", open_selected_file)
		m.use_key("<C-d>", function()
			scroll_by(1)
		end)
		m.use_key("<C-u>", function()
			scroll_by(-1)
		end)
		m.use_key("<PageDown>", function()
			scroll_by(2)
		end)
		m.use_key("<PageUp>", function()
			scroll_by(-2)
		end)

		if not root then
			return NoRepoState()
		end

		return m.block({
			position = "relative",
			height = function()
				return view:rows()
			end,
			padding = { 0, 1 },
			Header(),
			m.block({ height = 1 }),
			m.flex({
				gap = 2,
				height = function()
					return metrics().body_h
				end,
				min_height = 0,
				m.flex({
					direction = "column",
					gap = 1,
					width = function()
						return metrics().left_w
					end,
					height = function()
						return metrics().body_h
					end,
					min_width = 0,
					ChangesPanel(),
					ActionsPanel(),
				}),
				MakePanel(" Diff ", {
					height = function()
						return metrics().body_h
					end,
					grow = 1,
					basis = 0,
					min_width = 0,
				}, {
					m.block({
						min_width = 0,
						overflow = "hidden",
						DiffHeader(),
						DiffBody(),
					}),
				}),
			}),
			Toast(),
		})
	end)

	local function cleanup()
		if active and active.win == win then
			active = nil
		end
		if not closed then
			view:destroy()
		end
	end

	win:on("WinClosed", cleanup, { win = true })

	local function close()
		cleanup()
		if win:win_valid() then
			win:close()
		end
	end

	win:map("n", "q", close)
	win:map("n", "<Esc>", close)

	active = {
		win = win,
		view = view,
		valid = function()
			return win:win_valid() and not closed
		end,
		focus = function()
			if win:win_valid() then
				win:focus()
			end
		end,
		refresh = function()
			refresh()
		end,
		close = close,
	}

	view:render(App())

	if root then
		refresh()
	end

	return active
end

function M.close()
	if active and active.close then
		active.close()
	end
	active = nil
end

return M
