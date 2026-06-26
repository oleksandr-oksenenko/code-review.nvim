local config = require("code-review.config")

local M = {}

M.SCHEMA_VERSION = 1

local function now()
  return os.date("!%Y-%m-%dT%H:%M:%SZ")
end

local function join(...)
  return table.concat({ ... }, "/")
end

local function sessions_dir()
  return join(config.get().storage.dir, "sessions")
end

local function ensure_dir()
  local dir = sessions_dir()
  local ok = vim.fn.mkdir(dir, "p") == 1 or vim.fn.isdirectory(dir) == 1
  if not ok then
    return nil, "could not create sessions directory: " .. dir
  end
  return dir
end

local function json_encode(value)
  if vim.json and vim.json.encode then
    return vim.json.encode(value)
  end
  return vim.fn.json_encode(value)
end

local function json_decode(text)
  if vim.json and vim.json.decode then
    return vim.json.decode(text)
  end
  return vim.fn.json_decode(text)
end

local function normalize_path(path)
  return vim.fn.resolve(path or "")
end

local function stable_parts(context)
  local target = context.target or {}
  return {
    "repo=" .. normalize_path(context.repo_root),
    "branch=" .. tostring(context.branch or ""),
    "kind=" .. tostring(target.kind or "working_tree"),
    "base=" .. tostring(target.base or ""),
    "target=" .. tostring(target.target or ""),
    "range_notation=" .. tostring(target.range_notation or ""),
  }
end

function M.session_id(context)
  return vim.fn.sha256(table.concat(stable_parts(context), "\n"))
end

local function session_path(id)
  return join(sessions_dir(), id .. ".json")
end

local function repo_name(root)
  return vim.fn.fnamemodify(root, ":t")
end

local function files_by_path(files)
  local by_path = {}
  for _, file in ipairs(files or {}) do
    if file.path then
      by_path[file.path] = vim.deepcopy(file)
    end
  end
  return by_path
end

local function normalize_target(target, branch)
  local normalized = vim.deepcopy(target or {})
  normalized.kind = normalized.kind or "working_tree"
  normalized.branch = branch
  return normalized
end

local function build_context(target, meta)
  meta = meta or {}
  local root = assert(meta.repo_root, "repo_root is required")
  local branch = meta.branch or require("code-review.git").branch(root) or ""
  return {
    repo_root = root,
    branch = branch,
    target = normalize_target(target, branch),
  }
end

function M.create(target, files, meta)
  local context = build_context(target, meta)
  local id = M.session_id(context)
  local ts = now()

  return {
    schema_version = M.SCHEMA_VERSION,
    id = id,
    repo = {
      root = normalize_path(context.repo_root),
      name = repo_name(context.repo_root),
    },
    target = context.target,
    created_at = ts,
    updated_at = ts,
    files = files_by_path(files),
    comments = {},
    review = {
      summary = nil,
      rounds = {},
    },
  }
end

local function validate(session, source)
  if type(session) ~= "table" then
    return nil, "session is not an object: " .. tostring(source), "invalid_schema"
  end
  if session.schema_version ~= M.SCHEMA_VERSION then
    return nil,
      string.format(
        "unsupported session schema_version %s in %s",
        tostring(session.schema_version),
        tostring(source)
      ),
      "unsupported_schema"
  end
  if type(session.id) ~= "string" or session.id == "" then
    return nil, "session id is missing in " .. tostring(source), "invalid_schema"
  end
  session.files = type(session.files) == "table" and session.files or {}
  session.comments = type(session.comments) == "table" and session.comments or {}
  session.review = type(session.review) == "table" and session.review or { rounds = {} }
  session.review.rounds = type(session.review.rounds) == "table" and session.review.rounds or {}
  return session
end

function M.load(id)
  local path = session_path(id)
  local stat = vim.loop.fs_stat(path)
  if not stat then
    return nil, "session file not found: " .. path, "not_found"
  end
  if stat.type ~= "file" then
    return nil, "session path is not a file: " .. path, "not_file"
  end

  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return nil, "could not read session file: " .. path, "read_error"
  end

  local decode_ok, decoded = pcall(json_decode, table.concat(lines, "\n"))
  if not decode_ok then
    return nil, "invalid session JSON: " .. path, "invalid_json"
  end

  local session, validation_err, validation_code = validate(decoded, path)
  if not session then
    return nil, validation_err, validation_code
  end
  if session.id ~= id then
    return nil,
      string.format(
        "session id mismatch in %s: expected %s, got %s",
        path,
        tostring(id),
        tostring(session.id)
      ),
      "id_mismatch"
  end

  return session
end

function M.save(session)
  local validated, validation_err = validate(session, session and session.id or "<unknown>")
  if not validated then
    return nil, validation_err
  end

  local dir, dir_err = ensure_dir()
  if not dir then
    return nil, dir_err
  end

  session.updated_at = now()
  local path = join(dir, session.id .. ".json")
  local tmp = path .. ".tmp." .. tostring(vim.loop.hrtime())
  local encode_ok, encoded = pcall(json_encode, session)
  if not encode_ok then
    return nil, "could not encode session JSON: " .. tostring(encoded)
  end

  local write_ok, write_err = pcall(vim.fn.writefile, { encoded }, tmp)
  if not write_ok then
    return nil, "could not write session file: " .. tostring(write_err)
  end

  local rename_ok, rename_err = vim.loop.fs_rename(tmp, path)
  if not rename_ok then
    vim.fn.delete(tmp)
    return nil, "could not replace session file: " .. tostring(rename_err)
  end

  return path
end

function M.load_or_create(target, files, meta)
  local fresh = M.create(target, files, meta)
  local loaded, load_err, load_code = M.load(fresh.id)
  if loaded then
    loaded.files = files_by_path(files)
    loaded.target = fresh.target
    loaded.repo = fresh.repo
    local _, save_err = M.save(loaded)
    if save_err then
      return nil, save_err
    end
    return loaded, { loaded = true, path = session_path(fresh.id) }
  end

  if load_code ~= "not_found" then
    return nil, load_err
  end

  local _, save_err = M.save(fresh)
  if save_err then
    return nil, save_err
  end
  return fresh, { loaded = false, ignored_error = load_err, path = session_path(fresh.id) }
end

function M.list()
  local dir = ensure_dir()
  if not dir then
    return {}
  end

  local paths = vim.fn.globpath(dir, "*.json", false, true)
  local sessions = {}
  for _, path in ipairs(paths) do
    local id = vim.fn.fnamemodify(path, ":t:r")
    local session = M.load(id)
    if session then
      table.insert(sessions, session)
    end
  end

  table.sort(sessions, function(a, b)
    return tostring(a.updated_at or "") > tostring(b.updated_at or "")
  end)
  return sessions
end

function M.clear()
  local dir = ensure_dir()
  if not dir then
    return 0
  end

  local count = 0
  for _, path in ipairs(vim.fn.globpath(dir, "*.json", false, true)) do
    if vim.fn.delete(path) == 0 then
      count = count + 1
    end
  end
  return count
end

function M.path(id)
  return session_path(id)
end

function M.dir()
  return sessions_dir()
end

return M
