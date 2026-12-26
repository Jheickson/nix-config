-- History: a git history panel for Neovim (mochi.nvim).
--
-- Lists commits on the current branch with their state (local or pushed),
-- and opens a commit's details on <CR>: full message, author, date, files
-- changed and a diff preview. Opens as a full-screen float from :History or
-- <leader>gh.

local m = require("mochi")

local M = {}

local active -- the open instance, so :History focuses it instead of stacking

local function setup_theme()
	Mochi.util.theme("History", function(p)
		return {
			-- Keep the screen background transparent, like the rest of Neovim
			Bg = { fg = p.text },
			Border = { fg = p.border },
			PanelTitle = { fg = p.accent, bold = true },
			Branch = { fg = p.accent, bold = true },
			Search = { fg = p.info },
			Hash = { fg = p.accent },
			Add = { fg = p.ok },
			Del = { fg = p.err },
			Hunk = { fg = p.info },
			A = { fg = p.ok },
			M = { fg = p.warn },
			D = { fg = p.err },
			R = { fg = p.info },
			C = { fg = p.info },
			T = { fg = p.warn },
			Local = { fg = p.warn, bold = true },
			Pushed = { fg = p.ok, bold = true },
			ToastOk = { fg = p.ok, bg = p.surface },
			ToastWarn = { fg = p.warn, bg = p.surface },
			ToastErr = { fg = p.err, bg = p.surface },
			ToastBorder = { fg = p.border, bg = p.surface },
			EmptyIcon = { fg = p.ok, bold = true },
			EmptyWarn = { fg = p.warn, bold = true },
			Key = { fg = p.accent, bold = true },
		}
	end)
end

-- ---------------------------------------------------------------------------
-- git plumbing

local function trim(s)
	return ((s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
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

local function parse_name_status(out)
	local fields = parse_nul(out or "")
	local entries = {}
	local i = 1
	while i <= #fields do
		local code = fields[i]
		if code == "" then
			i = i + 1
		else
			local status = code:sub(1, 1)
			i = i + 1
			if status == "R" or status == "C" then
				local old_path = fields[i]
				local path = fields[i + 1]
				i = i + 2
				if old_path and path then
					entries[#entries + 1] = {
						status = status,
						code = code,
						old_path = old_path,
						path = path,
					}
				end
			else
				local path = fields[i]
				i = i + 1
				if path then
					entries[#entries + 1] = { status = status, code = code, path = path }
				end
			end
		end
	end
	return entries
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

local function status_style(ch)
	if ch == "A" then
		return "MochiHistory.A"
	elseif ch == "D" then
		return "MochiHistory.D"
	elseif ch == "R" or ch == "C" then
		return "MochiHistory.R"
	elseif ch == "M" or ch == "T" then
		return "MochiHistory.M"
	end
	return "MochiMuted"
end

local function change_label(status)
	if status == "A" then
		return "added"
	elseif status == "D" then
		return "deleted"
	elseif status == "R" then
		return "renamed"
	elseif status == "C" then
		return "copied"
	elseif status == "T" then
		return "type changed"
	elseif status == "U" then
		return "unmerged"
	end
	return "modified"
end

local function state_meta(c)
	if c.state == "local" then
		return "● local", "MochiHistory.Local"
	end
	return "✓ pushed", "MochiHistory.Pushed"
end

local function format_date(ts, rel)
	local n = tonumber(ts)
	if not n then
		return rel or ""
	end
	local abs = os.date("%Y-%m-%d %H:%M:%S", n)
	if rel and rel ~= "" then
		return abs .. "  (" .. rel .. ")"
	end
	return abs
end

local function display_width(s)
	return vim.fn.strdisplaywidth(s)
end

local function wrap_line(line, width)
	width = math.max(12, width)
	if line == "" then
		return { "" }
	end
	local indent = line:match("^%s*") or ""
	local rest = line:sub(#indent + 1)
	local words = {}
	for word in rest:gmatch("%S+") do
		words[#words + 1] = word
	end
	if #words == 0 then
		return { indent }
	end
	local out = {}
	local cur = indent
	local cur_w = display_width(indent)
	local has_word = false
	for _, word in ipairs(words) do
		local ww = display_width(word)
		if has_word and cur_w + 1 + ww > width then
			out[#out + 1] = cur
			cur = ""
			cur_w = 0
			has_word = false
		end
		if has_word then
			cur = cur .. " " .. word
			cur_w = cur_w + 1 + ww
		else
			cur = cur .. word
			cur_w = cur_w + ww
			has_word = true
		end
	end
	if has_word or #out == 0 then
		out[#out + 1] = cur
	end

	-- Hard wrap any single word that is wider than the box.
	local final = {}
	for _, l in ipairs(out) do
		if display_width(l) <= width then
			final[#final + 1] = l
		else
			local buf = ""
			for _, ch in ipairs(vim.fn.split(l, "\\zs")) do
				if buf ~= "" and display_width(buf .. ch) > width then
					final[#final + 1] = buf
					buf = ch
				else
					buf = buf .. ch
				end
			end
			if buf ~= "" then
				final[#final + 1] = buf
			end
		end
	end
	return final
end

local function wrap_text(text, width)
	local out = {}
	for _, raw in ipairs(vim.split(text or "", "\n", { plain = true })) do
		local line = raw:gsub("\r$", "")
		for _, l in ipairs(wrap_line(line, width)) do
			out[#out + 1] = l
		end
	end
	if #out == 0 then
		out[1] = ""
	end
	return out
end

local function filter_commits(list, query)
	local q = trim(query or ""):lower()
	if q == "" then
		return list
	end
	local terms = {}
	for term in q:gmatch("%S+") do
		terms[#terms + 1] = term
	end
	if #terms == 0 then
		return list
	end
	local out = {}
	for _, c in ipairs(list) do
		local hay = table.concat({
			c.hash or "",
			c.short or "",
			c.subject or "",
			c.body or "",
			c.author_name or "",
			c.author_email or "",
			c.committer_name or "",
			c.committer_email or "",
			c.refs or "",
			c.date_short or "",
		}, "\n"):lower()
		local match = true
		for _, term in ipairs(terms) do
			if not hay:find(term, 1, true) then
				match = false
				break
			end
		end
		if match then
			out[#out + 1] = c
		end
	end
	return out
end

local function message_lines(c, width)
	local out = {}
	local subject = trim(c.subject or "")
	local empty = subject == ""
	if empty then
		subject = "(no commit message)"
	end
	for _, l in ipairs(wrap_text(subject, width)) do
		out[#out + 1] = { text = l, style = empty and "MochiMuted" or "MochiStrong" }
	end
	local body = (c.body or ""):gsub("\r\n", "\n"):gsub("^\n+", ""):gsub("\n+$", "")
	if body ~= "" then
		out[#out + 1] = { text = " ", style = "MochiText" }
		for _, l in ipairs(wrap_text(body, width)) do
			out[#out + 1] = { text = l == "" and " " or l, style = "MochiText" }
		end
	end
	return out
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
		border_style = "MochiHistory.Border",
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
		m.inline(title_text, "MochiHistory.PanelTitle"),
	})
	return m.block(props)
end

local function DiffLine(line, num_w)
	if line.kind == "hunk" then
		return m.block({
			line.text,
			style = "MochiHistory.Hunk",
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
	local code_style = is_add and "MochiHistory.Add" or is_del and "MochiHistory.Del" or "MochiText"
	local num_style = is_add and "MochiHistory.Add" or is_del and "MochiHistory.Del" or "MochiMuted"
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
				"Normal:MochiHistory.Bg",
				"NormalFloat:MochiHistory.Bg",
				"NormalNC:MochiHistory.Bg",
				"FloatBorder:MochiHistory.Border",
				"FloatTitle:MochiHistory.PanelTitle",
			}, ","),
		},
	})
	local view = Mochi.view(win, { hide_cursor = true, press_key = false })

	local dims = m.signal({ rows = view:rows(), cols = view:columns() })
	local repo = m.signal(nil)
	local commits = m.signal({})
	local selected = m.signal(1)
	local mode = m.signal("list")
	local detail = m.signal(nil)
	local changed = m.signal({})
	local file_selected = m.signal(1)
	local diff = m.signal({ path = nil, lines = {}, loading = false, error = nil, first_line = 1 })
	local scroll = m.signal(0)
	local commit_scroll = m.signal(0)
	local search_query = m.signal("")
	local toast = m.signal(nil)
	local has_head = false

	local diff_job
	local push_job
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
		group = vim.api.nvim_create_augroup("history-resize-" .. tostring(win.id or 0), { clear = true }),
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
		return {
			rows = d.rows,
			cols = d.cols,
			body_h = body_h,
			list_visible = math.max(1, body_h - 2),
			left_w = math.max(28, math.min(44, math.floor(d.cols * 0.42))),
		}
	end

	local function commit_meta_rows(c)
		local n = 4
		if c.committer_name ~= c.author_name or c.committer_email ~= c.author_email then
			n = n + 1
		end
		if c.refs and c.refs ~= "" then
			n = n + 1
		end
		return n
	end

	local function detail_metrics()
		local d = dims()
		local rows, cols = d.rows, d.cols
		local c = detail()
		if not c then
			return { panel_h = 0, panel_inner = 0, content_rows = 0, overflow = false, body_h = math.max(8, rows - 2) }
		end
		local width = math.max(12, cols - 6)
		local msg = message_lines(c, width)
		local content_rows = commit_meta_rows(c) + 1 + #msg
		local max_panel_h = math.max(8, rows - 3 - 7)
		local panel_h = math.min(content_rows + 2, max_panel_h)
		local panel_inner = math.max(1, panel_h - 2)
		return {
			panel_h = panel_h,
			panel_inner = panel_inner,
			content_rows = content_rows,
			overflow = content_rows > panel_inner,
			body_h = math.max(7, rows - 3 - panel_h),
			width = width,
		}
	end

	local filtered_commits = m.memo(function()
		return filter_commits(commits(), search_query())
	end)

	local function selected_commit()
		return filtered_commits()[selected()]
	end

	local function selected_file_entry()
		return changed()[file_selected()]
	end

	local function clear_diff()
		diff_token = diff_token + 1
		if diff_job then
			pcall(function()
				diff_job:kill(15)
			end)
			diff_job = nil
		end
		scroll(0)
		diff({ path = nil, lines = {}, loading = false, error = nil, first_line = 1 })
	end

	local function load_diff(entry, c)
		diff_token = diff_token + 1
		local token = diff_token
		if diff_job then
			pcall(function()
				diff_job:kill(15)
			end)
			diff_job = nil
		end
		scroll(0)
		if not entry or not c then
			diff({ path = nil, lines = {}, loading = false, error = nil, first_line = 1 })
			return
		end
		diff({ path = entry.path, lines = {}, loading = true, error = nil, first_line = 1 })
		local paths = {}
		if entry.old_path and entry.old_path ~= entry.path then
			paths[#paths + 1] = entry.old_path
		end
		paths[#paths + 1] = entry.path
		local args
		if #c.parents == 0 then
			args = { "show", "--format=", "--no-ext-diff", "--no-color", "--unified=3", "--find-renames", c.hash, "--" }
		else
			args = {
				"diff",
				"--no-ext-diff",
				"--no-color",
				"--unified=3",
				"--find-renames",
				c.parents[1],
				c.hash,
				"--",
			}
		end
		for _, p in ipairs(paths) do
			args[#args + 1] = p
		end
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

	local function load_detail_files(c, prefer_path)
		if closed or not c then
			return
		end
		local name_args, stat_args
		if #c.parents == 0 then
			name_args = { "diff-tree", "--root", "--no-commit-id", "--name-status", "-r", "-z", "--find-renames", c.hash }
			stat_args = { "show", "--format=", "--numstat", "-z", "--find-renames", c.hash }
		else
			local parent = c.parents[1]
			name_args = { "diff", "--name-status", "-z", "--find-renames", parent, c.hash }
			stat_args = { "diff", "--numstat", "-z", "--find-renames", parent, c.hash }
		end
		local name_res = git(root, name_args, 5000)
		local stat_res = git(root, stat_args, 5000)
		if name_res.code ~= 0 then
			changed({})
			clear_diff()
			flash(first_line(name_res.stderr) or "Could not read commit changes", "err")
			return
		end
		local entries = parse_name_status(name_res.stdout)
		local stats = parse_numstat(stat_res.code == 0 and stat_res.stdout or "")
		for _, e in ipairs(entries) do
			local s = stats[e.path]
			if s then
				e.add, e.del, e.binary = s.add, s.del, s.binary
			end
		end
		table.sort(entries, function(a, b)
			return a.path < b.path
		end)
		changed(entries)
		local idx = 1
		if prefer_path then
			for i, e in ipairs(entries) do
				if e.path == prefer_path or e.old_path == prefer_path then
					idx = i
					break
				end
			end
		end
		file_selected(idx)
		load_diff(entries[idx], c)
	end

	local function parse_commits(out, local_set)
		local list = {}
		for _, rec in ipairs(parse_nul(out or "")) do
			local fields = vim.split(rec, "\x1f", { plain = true })
			if #fields >= 13 then
				local c = {
					hash = fields[1],
					short = fields[2] ~= "" and fields[2] or fields[1]:sub(1, 7),
					parents = {},
					author_name = fields[4] or "",
					author_email = fields[5] or "",
					author_time = tonumber(fields[6]) or 0,
					author_rel = fields[7] or "",
					committer_name = fields[8] or "",
					committer_email = fields[9] or "",
					commit_time = tonumber(fields[10]) or 0,
					commit_rel = fields[11] or "",
					refs = trim(fields[12] or ""),
					subject = fields[13] or "",
					body = ((fields[14] or ""):gsub("\r$", ""):gsub("^\n+", ""):gsub("\n+$", "")),
				}
				for p in (fields[3] or ""):gmatch("%S+") do
					c.parents[#c.parents + 1] = p
				end
				local ts = c.commit_time
				c.date_short = ts > 0 and os.date("%Y-%m-%d", ts) or ""
				c.state = local_set[c.hash] and "local" or "pushed"
				list[#list + 1] = c
			end
		end
		return list
	end

	local function refresh(prefer_hash, prefer_file)
		if closed or not root then
			return
		end
		local old_detail = detail()
		local target_hash = prefer_hash
		if not target_hash and old_detail then
			target_hash = old_detail.hash
		end
		if not target_hash then
			local cur = selected_commit()
			if cur then
				target_hash = cur.hash
			end
		end
		if not prefer_file then
			local cur_file = selected_file_entry()
			if cur_file then
				prefer_file = cur_file.path
			end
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

		if not has_head then
			repo({
				name = vim.fs.basename(root),
				branch = branch,
				ahead = 0,
				behind = 0,
				total = 0,
				local_count = 0,
				pushed_count = 0,
			})
			commits({})
			selected(1)
			if mode() == "detail" then
				mode("list")
				detail(nil)
				changed({})
				file_selected(1)
				commit_scroll(0)
				clear_diff()
			end
			return
		end

		local local_set = {}
		local local_count = 0
		local unpushed = git(root, { "rev-list", "HEAD", "--not", "--remotes" }, 4000)
		if unpushed.code == 0 then
			for h in (unpushed.stdout or ""):gmatch("%x+") do
				local_set[h] = true
				local_count = local_count + 1
			end
		end
		local total_res = git(root, { "rev-list", "--count", "HEAD" }, 3000)
		local total = tonumber(trim(total_res.stdout)) or 0

		local fmt = "%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%ar%x1f%cn%x1f%ce%x1f%ct%x1f%cr%x1f%D%x1f%s%x1f%b"
		local log_res = git(
			root,
			{ "log", "-z", "--max-count=500", "--no-show-signature", "--format=" .. fmt, "HEAD" },
			8000
		)
		local list = {}
		if log_res.code == 0 then
			list = parse_commits(log_res.stdout, local_set)
		else
			flash(first_line(log_res.stderr) or "Could not read history", "err")
		end
		if total < #list then
			total = #list
		end
		repo({
			name = vim.fs.basename(root),
			branch = branch,
			ahead = ahead,
			behind = behind,
			total = total,
			local_count = local_count,
			pushed_count = math.max(0, total - local_count),
		})
		commits(list)

		local shown = filter_commits(list, search_query())
		local idx = 1
		if target_hash then
			for i, c in ipairs(shown) do
				if c.hash == target_hash then
					idx = i
					break
				end
			end
		end
		selected(#shown > 0 and math.min(idx, #shown) or 1)

		if mode() == "detail" and old_detail then
			local found
			for _, c in ipairs(list) do
				if c.hash == old_detail.hash then
					found = c
					break
				end
			end
			if found then
				detail(found)
				load_detail_files(found, prefer_file)
			else
				mode("list")
				detail(nil)
				changed({})
				file_selected(1)
				commit_scroll(0)
				clear_diff()
			end
		end
	end

	local function back_to_list()
		mode("list")
		detail(nil)
		changed({})
		file_selected(1)
		commit_scroll(0)
		clear_diff()
	end

	local function open_detail()
		local c = selected_commit()
		if not c then
			flash("No commit selected", "warn")
			return
		end
		mode("detail")
		detail(c)
		commit_scroll(0)
		scroll(0)
		changed({})
		file_selected(1)
		load_detail_files(c)
	end

	local function open_selected_file()
		local e = selected_file_entry()
		if not e then
			flash("No file selected", "warn")
			return
		end
		if e.status == "D" then
			flash(e.path .. " was deleted in this commit", "warn")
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

	local function set_search(value, keep)
		local keep_hash
		if keep == true then
			local cur = selected_commit()
			keep_hash = cur and cur.hash or nil
		elseif type(keep) == "string" then
			keep_hash = keep
		end
		local q = value or ""
		search_query(q)
		local list = filter_commits(commits(), q)
		local idx = 1
		if keep_hash then
			for i, c in ipairs(list) do
				if c.hash == keep_hash then
					idx = i
					break
				end
			end
		end
		selected(#list > 0 and math.min(idx, #list) or 1)
	end

	local function clear_search()
		if trim(search_query()) == "" then
			return
		end
		set_search("", true)
	end

	local function open_search_popup()
		if closed or not root then
			return
		end
		if #commits() == 0 then
			flash("No commits to search", "warn")
			return
		end
		local cur = selected_commit()
		local initial_hash = cur and cur.hash or nil
		if mode() == "detail" then
			back_to_list()
		end
		local original = search_query()
		local draft = m.signal(original)
		local pop = Mochi.window({
			width = math.min(64, math.max(40, dims().cols - 16)),
			height = 6,
			border = "single",
			title = " Search ",
			title_pos = "center",
			enter = true,
			dim = 0.35,
			wo = {
				winhighlight = table.concat({
					"Normal:MochiHistory.Bg",
					"NormalFloat:MochiHistory.Bg",
					"NormalNC:MochiHistory.Bg",
					"FloatBorder:MochiHistory.Border",
					"FloatTitle:MochiHistory.PanelTitle",
				}, ","),
			},
		})
		local pview = Mochi.view(pop, { press_key = false, hide_cursor = false })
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
		local function cancel()
			set_search(original, initial_hash)
			pclose()
		end
		local function submit(value)
			set_search(value, true)
			pclose()
		end
		pop:on("WinClosed", pcleanup, { win = true })
		pview:render(m.block({
			padding = { 1, 1 },
			m.input({
				value = draft,
				placeholder = "Search message, author, hash…",
				auto_focus = true,
				esc = "blur",
				border = "single",
				border_style = "MochiHistory.Border",
				focus_border_style = "MochiHistory.Branch",
				padding = { 0, 1 },
				on_change = function(value)
					draft(value)
					set_search(value, true)
				end,
				on_submit = submit,
				on_cancel = cancel,
			}),
			m.block({
				function()
					local q = trim(draft())
					if q == "" then
						return "Enter apply · Esc cancel"
					end
					local n = #filter_commits(commits(), q)
					if n == 0 then
						return "No matches · Esc cancel"
					end
					return (n == 1 and "1 match" or (n .. " matches")) .. " · Enter apply · Esc cancel"
				end,
				style = function()
					local q = trim(draft())
					if q ~= "" and #filter_commits(commits(), q) == 0 then
						return "MochiHistory.Del"
					end
					return "MochiMuted"
				end,
				height = 1,
				white_space = "nowrap",
				overflow_x = "hidden",
				text_overflow = "…",
			}),
		}))
		pop:map("n", "<Esc>", cancel)
		pop:map("n", "q", cancel)
	end

	local function push_error(res)
		local fallback
		for line in ((res.stderr or "") .. "\n" .. (res.stdout or "")):gmatch("[^\r\n]+") do
			line = trim(line)
			if line ~= "" then
				fallback = line
				if
					line:match("fatal:")
					or line:match("error:")
					or line:match("%[rejected%]")
					or line:match("%[remote rejected%]")
				then
					return line
				end
			end
		end
		return fallback or "git push failed"
	end

	local function push()
		if closed or not root then
			return
		end
		if push_job then
			flash("Push already in progress", "warn")
			return
		end
		if not has_head then
			flash("Nothing to push", "warn")
			return
		end
		local branch_res = git(root, { "symbolic-ref", "--short", "-q", "HEAD" }, 3000)
		local branch = trim(branch_res.stdout)
		if branch_res.code ~= 0 or branch == "" then
			flash("Detached HEAD — check out a branch to push", "warn")
			return
		end
		local upstream = git(root, { "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}" }, 3000)
		local args
		if upstream.code == 0 and trim(upstream.stdout) ~= "" then
			args = { "push" }
		else
			local rem_res = git(root, { "remote" }, 3000)
			local remotes = {}
			for line in (rem_res.stdout or ""):gmatch("[^\r\n]+") do
				local name = trim(line)
				if name ~= "" then
					remotes[#remotes + 1] = name
				end
			end
			local remote
			if vim.tbl_contains(remotes, "origin") then
				remote = "origin"
			elseif #remotes == 1 then
				remote = remotes[1]
			elseif #remotes == 0 then
				flash("No remote configured", "warn")
				return
			else
				flash("No upstream — push manually to set one", "warn")
				return
			end
			args = { "push", "--set-upstream", remote, branch }
		end
		local cmd = { "git", "-C", root }
		vim.list_extend(cmd, args)
		flash("Pushing " .. branch .. "…", "ok")
		push_job = vim.system(cmd, { cwd = root, text = true }, function(res)
			vim.schedule(function()
				if closed then
					return
				end
				push_job = nil
				if res.code ~= 0 then
					flash(push_error(res), "err")
					return
				end
				local combined = ((res.stdout or "") .. "\n" .. (res.stderr or "")):lower()
				refresh()
				if combined:find("everything up-to-date", 1, true) then
					flash("Nothing to push", "warn")
				else
					flash("Pushed " .. branch, "ok")
				end
			end)
		end)
	end

	local function move_commit(dir)
		local n = #filtered_commits()
		if n > 0 then
			selected((selected() - 1 + dir) % n + 1)
		end
	end

	local function move_file(dir)
		local n = #changed()
		if n > 0 then
			file_selected((file_selected() - 1 + dir) % n + 1)
			load_diff(selected_file_entry(), detail())
		end
	end

	local function scroll_diff(dir)
		local visible = math.max(1, detail_metrics().body_h - 3)
		local total = #diff().lines
		local max_scroll = math.max(0, total - visible)
		local step = math.max(1, math.floor(visible / 2))
		scroll(math.max(0, math.min(max_scroll, scroll() + dir * step)))
	end

	local function scroll_commit(dir)
		local dm = detail_metrics()
		if not dm.overflow then
			return
		end
		local max_scroll = math.max(0, dm.content_rows - dm.panel_inner)
		commit_scroll(math.max(0, math.min(max_scroll, commit_scroll() + dir)))
	end

	-- -----------------------------------------------------------------------
	-- components and rendering

	local commit_content = m.memo(function()
		local c = detail()
		if not c then
			return {}
		end
		local dm = detail_metrics()
		local width = dm.width or math.max(12, dims().cols - 6)
		local out = {}

		local function row(label, value, style)
			out[#out + 1] = m.flex({
				width = "full",
				height = 1,
				white_space = "nowrap",
				align = "center",
				m.block({ label, width = 10, style = "MochiMuted" }),
				m.block({
					value,
					grow = 1,
					basis = 0,
					white_space = "nowrap",
					overflow_x = "hidden",
					text_overflow = "…",
					style = style or "MochiText",
				}),
			})
		end

		local badge_text, badge_style = state_meta(c)
		out[#out + 1] = m.flex({
			width = "full",
			height = 1,
			white_space = "nowrap",
			align = "center",
			m.block({ "Hash", width = 10, style = "MochiMuted" }),
			m.block({
				c.hash,
				grow = 1,
				basis = 0,
				white_space = "nowrap",
				overflow_x = "hidden",
				text_overflow = "…",
				style = "MochiHistory.Hash",
			}),
			m.inline(" "),
			m.inline(badge_text, badge_style),
		})

		local author = c.author_name
		if c.author_email ~= "" then
			author = author .. " <" .. c.author_email .. ">"
		end
		row("Author", author, "MochiText")
		row("Date", format_date(c.commit_time, c.commit_rel), "MochiText")

		local parents = {}
		for _, p in ipairs(c.parents) do
			parents[#parents + 1] = p:sub(1, 7)
		end
		if #parents > 0 then
			row("Parents", table.concat(parents, " "), "MochiText")
		else
			row("Parents", "root commit", "MochiMuted")
		end

		if c.committer_name ~= c.author_name or c.committer_email ~= c.author_email then
			local committer = c.committer_name
			if c.committer_email ~= "" then
				committer = committer .. " <" .. c.committer_email .. ">"
			end
			row("Committer", committer, "MochiText")
		end
		if c.refs and c.refs ~= "" then
			row("Refs", c.refs:gsub("HEAD %-> ", "HEAD → "), "MochiHistory.Branch")
		end

		out[#out + 1] = m.block({ " ", height = 1 })
		for _, l in ipairs(message_lines(c, width)) do
			out[#out + 1] = m.block({
				l.text ~= "" and l.text or " ",
				style = l.style,
				height = 1,
				white_space = "nowrap",
				overflow_x = "hidden",
				text_overflow = "…",
			})
		end
		return out
	end)

	local visible_commits = m.memo(function()
		local all = filtered_commits()
		if #all == 0 then
			return {}
		end
		local vis = metrics().list_visible
		local sel = math.max(1, math.min(selected(), #all))
		local start = 1
		if #all > vis then
			start = math.max(1, math.min(sel - math.floor(vis / 2), #all - vis + 1))
		end
		local out = {}
		for i = start, math.min(#all, start + vis - 1) do
			out[#out + 1] = { commit = all[i], index = i }
		end
		return out
	end)

	local visible_changed = m.memo(function()
		local all = changed()
		if #all == 0 then
			return {}
		end
		local vis = math.max(1, detail_metrics().body_h - 2)
		local sel = math.max(1, math.min(file_selected(), #all))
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

	local function CommitRow(item)
		return m.button({
			width = "full",
			on_press = function()
				selected(item().index)
				open_detail()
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
				m.inline(" "),
				m.block({
					function()
						return item().commit.short
					end,
					width = 7,
					style = "MochiHistory.Hash",
				}),
				m.inline("  "),
				m.flex({
					width = 8,
					white_space = "nowrap",
					m.inline({
						function()
							local meta = state_meta(item().commit)
							return meta
						end,
						style = function()
							local _, style = state_meta(item().commit)
							return style
						end,
					}),
				}),
				m.inline("  "),
				m.block({
					function()
						local s = trim(item().commit.subject or "")
						return s ~= "" and s or "(no commit message)"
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
				m.inline("  "),
				m.inline(function()
					return item().commit.date_short
				end, "MochiMuted"),
				m.inline("  "),
				m.inline({
					function()
						return item().index == selected() and "↵" or " "
					end,
					style = function()
						return item().index == selected() and "MochiHistory.Key" or nil
					end,
				}),
				m.inline(" "),
			}),
		})
	end

	local function ChangedFileRow(item)
		return m.button({
			width = "full",
			on_press = function()
				file_selected(item().index)
				load_diff(item().file, detail())
			end,
			style = function()
				return item().index == file_selected() and "MochiSelected" or nil
			end,
			m.flex({
				width = "full",
				white_space = "nowrap",
				align = "center",
				m.inline({
					function()
						return item().index == file_selected() and "▎" or " "
					end,
					style = function()
						return item().index == file_selected() and "MochiSelectedBar" or nil
					end,
				}),
				m.inline(" "),
				m.block({
					function()
						return item().file.status
					end,
					width = 1,
					style = function()
						return status_style(item().file.status)
					end,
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
						return item().index == file_selected() and "MochiStrong" or "MochiText"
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
							return item().file.binary and "MochiMuted" or "MochiHistory.Add"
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
						style = "MochiHistory.Del",
					}),
				}),
				m.inline(" "),
			}),
		})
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
				border_style = "MochiHistory.ToastBorder",
				padding = { 0, 1 },
				style = function()
					local kind = toast() and toast().kind or "ok"
					if kind == "err" then
						return "MochiHistory.ToastErr"
					elseif kind == "warn" then
						return "MochiHistory.ToastWarn"
					end
					return "MochiHistory.ToastOk"
				end,
				m.inline(function()
					return toast() and toast().text or ""
				end),
			})
		)
	end

	local function EmptyState()
		local function searching()
			return #commits() > 0 and trim(search_query()) ~= ""
		end
		return m.flex({
			direction = "column",
			justify = "center",
			align = "center",
			height = function()
				return metrics().list_visible
			end,
			m.inline(function()
				return searching() and "∅" or "○"
			end, "MochiMuted"),
			m.block({ height = 1 }),
			m.inline(function()
				return searching() and "No matching commits" or "No commits yet"
			end, "MochiStrong"),
			m.inline(function()
				return searching() and "Press / to edit, Esc to clear" or "Create a commit to start the history"
			end, "MochiMuted"),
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
			m.inline(" ! ", "MochiHistory.EmptyWarn"),
			m.block({ height = 1 }),
			m.inline("Not a git repository", "MochiStrong"),
			m.inline("Open History from a project under git", "MochiMuted"),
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
					m.inline("History", "MochiTitle"),
				})
			end
			local left = {
				m.inline(r.name, "MochiStrong"),
				m.inline("  "),
				m.inline(r.branch, "MochiHistory.Branch"),
			}
			if r.ahead and r.ahead > 0 then
				left[#left + 1] = m.inline("  ↑" .. r.ahead, "MochiMuted")
			end
			if r.behind and r.behind > 0 then
				left[#left + 1] = m.inline("  ↓" .. r.behind, "MochiMuted")
			end
			local query = trim(search_query())
			if query ~= "" then
				left[#left + 1] = m.inline("  /" .. query, "MochiHistory.Search")
			end

			local compact = dims().cols < 72
			local right
			if mode() == "detail" then
				local items = {}
				local list = changed()
				if #list > 0 then
					local add, del = 0, 0
					for _, e in ipairs(list) do
						add = add + (e.add or 0)
						del = del + (e.del or 0)
					end
					items[#items + 1] = m.inline(#list .. (#list == 1 and " file" or " files"), "MochiMuted")
					if add > 0 or del > 0 then
						items[#items + 1] = m.inline("  ")
						items[#items + 1] = m.inline("+" .. add, "MochiHistory.Add")
						items[#items + 1] = m.inline(" ")
						items[#items + 1] = m.inline("-" .. del, "MochiHistory.Del")
					end
					items[#items + 1] = m.inline("  ")
				end
				local dm = detail_metrics()
				if dm.overflow and not compact then
					items[#items + 1] = m.inline("[ ]", "MochiHistory.Key")
					items[#items + 1] = m.inline(" scroll  ", "MochiMuted")
				end
				items[#items + 1] = m.inline("Esc", "MochiHistory.Key")
				items[#items + 1] = m.inline(" back", "MochiMuted")
				right = m.flex({ white_space = "nowrap", align = "center", shrink = 0, items })
			else
				local total = r.total or #commits()
				local items = {
					m.inline(total .. (total == 1 and " commit" or " commits"), "MochiMuted"),
				}
				if (r.local_count or 0) > 0 then
					items[#items + 1] = m.inline("  ")
					items[#items + 1] = m.inline(
						compact and ("● " .. r.local_count) or ("● " .. r.local_count .. " local"),
						"MochiHistory.Local"
					)
				end
				if (r.pushed_count or 0) > 0 then
					items[#items + 1] = m.inline("  ")
					items[#items + 1] = m.inline(
						compact and ("✓ " .. r.pushed_count) or ("✓ " .. r.pushed_count .. " pushed"),
						"MochiHistory.Pushed"
					)
				end
				if compact then
					if (r.local_count or 0) > 0 then
						items[#items + 1] = m.inline("  P", "MochiHistory.Key")
					end
				else
					items[#items + 1] = m.inline("  /", "MochiHistory.Key")
					items[#items + 1] = m.inline(" search", "MochiMuted")
					if (r.local_count or 0) > 0 then
						items[#items + 1] = m.inline("  P", "MochiHistory.Key")
						items[#items + 1] = m.inline(" push", "MochiMuted")
					end
				end
				right = m.flex({ justify = "end", white_space = "nowrap", align = "center", shrink = 0, items })
			end

			return m.flex({
				justify = "between",
				height = 1,
				padding = { 0, 1 },
				white_space = "nowrap",
				align = "center",
				m.flex({ white_space = "nowrap", align = "center", grow = 1, basis = 0, min_width = 0, overflow_x = "hidden", left }),
				right,
			})
		end)
	end

	local function HistoryPanel()
		return MakePanel(function()
			local all = commits()
			if #all == 0 then
				return " History "
			end
			local n = #filtered_commits()
			if trim(search_query()) ~= "" then
				return " History  " .. n .. "/" .. #all .. " "
			end
			local r = repo()
			local total = r and r.total or n
			if n < total then
				return " History  " .. n .. "/" .. total .. " "
			end
			return " History  " .. n .. " "
		end, { height = function()
			return metrics().body_h
		end }, {
			m.show(
				function()
					return #filtered_commits() == 0
				end,
				EmptyState(),
				m.each(visible_commits, function(item)
					return CommitRow(item)
				end, {
					key = function(v)
						return v.commit.hash
					end,
				})
			),
		})
	end

	local function ListView()
		return m.block({
			position = "relative",
			height = function()
				return view:rows()
			end,
			padding = { 0, 1 },
			Header(),
			m.block({ height = 1 }),
			HistoryPanel(),
			Toast(),
		})
	end

	local function CommitPanel()
		return MakePanel(function()
			local dm = detail_metrics()
			return dm.overflow and " Commit  [ ] " or " Commit "
		end, { height = function()
			return detail_metrics().panel_h
		end }, {
			m.block(function()
				local dm = detail_metrics()
				local content = commit_content()
				if #content == 0 then
					return m.block({})
				end
				local inner = dm.panel_inner
				local max_scroll = math.max(0, #content - inner)
				local top = math.min(commit_scroll(), max_scroll)
				local rows = {}
				for i = top + 1, math.min(#content, top + inner) do
					rows[#rows + 1] = content[i]
				end
				return m.block(rows)
			end),
		})
	end

	local function FilesPanel()
		return MakePanel(function()
			local n = #changed()
			return n > 0 and (" Files  " .. n .. " ") or " Files "
		end, { height = function()
			return detail_metrics().body_h
		end }, {
			m.show(
				function()
					return #changed() == 0
				end,
				m.flex({
					direction = "column",
					justify = "center",
					align = "center",
					height = function()
						return math.max(1, detail_metrics().body_h - 2)
					end,
					m.inline("No files changed", "MochiMuted"),
				}),
				m.each(visible_changed, function(item)
					return ChangedFileRow(item)
				end, {
					key = function(v)
						return v.file.path
					end,
				})
			),
		})
	end

	local function DiffHeader()
		return m.block(function()
			local e = selected_file_entry()
			if not e then
				return m.block({ height = 1 })
			end
			local label = change_label(e.status)
			local label_style = status_style(e.status)
			local d = diff()
			local visible = math.max(1, detail_metrics().body_h - 3)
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
				right[#right + 1] = m.inline("  +" .. e.add, "MochiHistory.Add")
			end
			if e.del and e.del > 0 then
				right[#right + 1] = m.inline(" -" .. e.del, "MochiHistory.Del")
			end
			if info ~= "" then
				right[#right + 1] = m.inline("  " .. info, "MochiMuted")
				right[#right + 1] = m.inline("  ^d/^u", "MochiFaint")
			end
			local path_text = e.old_path and (e.old_path .. " → " .. e.path) or e.path
			return m.flex({
				justify = "between",
				white_space = "nowrap",
				height = 1,
				gap = 1,
				m.block({
					path_text,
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
			local e = selected_file_entry()
			if not e then
				return m.flex({
					justify = "center",
					align = "center",
					height = function()
						return math.max(1, detail_metrics().body_h - 3)
					end,
					m.inline("No file selected", "MochiMuted"),
				})
			end
			if d.loading then
				return m.flex({
					justify = "center",
					align = "center",
					height = function()
						return math.max(1, detail_metrics().body_h - 3)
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
						return math.max(1, detail_metrics().body_h - 3)
					end,
					m.inline(" ! ", "MochiHistory.EmptyWarn"),
					m.inline(d.error, "MochiMuted"),
				})
			end
			if #d.lines == 0 then
				return m.flex({
					justify = "center",
					align = "center",
					height = function()
						return math.max(1, detail_metrics().body_h - 3)
					end,
					m.inline("No textual diff", "MochiMuted"),
				})
			end
			local visible = math.max(1, detail_metrics().body_h - 3)
			local top = math.min(scroll(), math.max(0, #d.lines - visible))
			local max_digits = 1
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
			local num_w = math.max(2, max_digits)
			local children = {}
			for _, line in ipairs(rows) do
				children[#children + 1] = DiffLine(line, num_w)
			end
			return m.block(children)
		end)
	end

	local function DiffPanel()
		return MakePanel(" Diff ", {
			height = function()
				return detail_metrics().body_h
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
		})
	end

	local function DetailView()
		return m.flex({
			direction = "column",
			height = function()
				return view:rows()
			end,
			padding = { 0, 1 },
			Header(),
			m.block({ height = 1 }),
			CommitPanel(),
			m.block({ height = 1 }),
			m.flex({
				gap = 2,
				height = function()
					return detail_metrics().body_h
				end,
				min_height = 0,
				m.flex({
					direction = "column",
					width = function()
						return metrics().left_w
					end,
					height = function()
						return detail_metrics().body_h
					end,
					min_width = 0,
					FilesPanel(),
				}),
				DiffPanel(),
			}),
			Toast(),
		})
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
			if push_job then
				pcall(function()
					push_job:kill(15)
				end)
				push_job = nil
			end
			toast_timer:stop()
			toast_timer:close()
			pcall(vim.api.nvim_del_autocmd, resize_au)
		end)

		local function move(dir)
			if mode() == "detail" then
				move_file(dir)
			else
				move_commit(dir)
			end
		end

		m.use_key("j", function()
			move(1)
		end)
		m.use_key("k", function()
			move(-1)
		end)
		m.use_key("<Down>", function()
			move(1)
		end)
		m.use_key("<Up>", function()
			move(-1)
		end)
		m.use_key("gg", function()
			if mode() == "detail" then
				if #changed() > 0 then
					file_selected(1)
					load_diff(selected_file_entry(), detail())
				end
			elseif #filtered_commits() > 0 then
				selected(1)
			end
		end)
		m.use_key("G", function()
			if mode() == "detail" then
				local n = #changed()
				if n > 0 then
					file_selected(n)
					load_diff(selected_file_entry(), detail())
				end
			else
				local n = #filtered_commits()
				if n > 0 then
					selected(n)
				end
			end
		end)
		m.use_key("<CR>", function()
			if mode() == "detail" then
				open_selected_file()
			else
				open_detail()
			end
		end)
		m.use_key("r", function()
			refresh()
			flash("Refreshed", "ok")
		end)
		m.use_key("P", push)
		m.use_key("/", open_search_popup)
		m.use_key("[", function()
			if mode() == "detail" then
				scroll_commit(-1)
			end
		end)
		m.use_key("]", function()
			if mode() == "detail" then
				scroll_commit(1)
			end
		end)
		m.use_key("<C-d>", function()
			if mode() == "detail" then
				scroll_diff(1)
			end
		end)
		m.use_key("<C-u>", function()
			if mode() == "detail" then
				scroll_diff(-1)
			end
		end)
		m.use_key("<PageDown>", function()
			if mode() == "detail" then
				scroll_diff(2)
			end
		end)
		m.use_key("<PageUp>", function()
			if mode() == "detail" then
				scroll_diff(-2)
			end
		end)

		if not root then
			return NoRepoState()
		end

		return m.block(function()
			if not repo() then
				return ListView()
			end
			if mode() == "detail" and detail() then
				return DetailView()
			end
			return ListView()
		end)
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

	local function handle_escape()
		if mode() == "detail" then
			back_to_list()
		elseif trim(search_query()) ~= "" then
			clear_search()
		else
			close()
		end
	end

	win:map("n", "q", close)
	win:map("n", "<Esc>", handle_escape)
	win:map("n", "<BS>", function()
		if mode() == "detail" then
			back_to_list()
		elseif trim(search_query()) ~= "" then
			clear_search()
		end
	end)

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
