-- Regression tests for Global War Mac 1.0.5 difficulty & options fixes.
-- Usage (from repo root):
--   /opt/homebrew/bin/luajit macos-native/tests/test_difficulty_and_options_105.lua

local passed = 0
local failed = 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS: " .. name)
  else
    failed = failed + 1
    print("FAIL: " .. name .. "\n  " .. tostring(err))
  end
end

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "mismatch", tostring(expected), tostring(actual)), 2)
  end
end

local function assert_true(cond, msg)
  if not cond then
    error(msg or "expected truthy value", 2)
  end
end

local function assert_false(cond, msg)
  if cond then
    error(msg or "expected falsy value", 2)
  end
end

local function load_file_in_env(path, env)
  local chunk, err = loadfile(path)
  if not chunk then
    error("loadfile failed for " .. path .. ": " .. tostring(err), 2)
  end
  setfenv(chunk, env)
  return chunk()
end

local function read_all(path)
  local f, err = io.open(path, "rb")
  if not f then
    error("cannot open " .. path .. ": " .. tostring(err), 2)
  end
  local data = f:read("*all")
  f:close()
  return data
end

-- Faithful minimal OpenXRay mocks ------------------------------------------------

local ENGINE_DIFFICULTY_TO_NUM = {
  gd_novice = 0,
  gd_stalker = 1,
  gd_veteran = 2,
  gd_master = 3,
}

local RUSSIAN_STRINGS = {
  gd_novice = "Novice",
  gd_stalker = "Experienced",
  gd_veteran = "Veteran",
  gd_master = "Master",
  ui_mm_newgame = "New Game",
  ui_st_selected_mode = "Mode: %s",
  ui_st_default_mode = "Default",
  player_name = "Tester",
  st_off = "Off",
}

local function make_vec2(x, y)
  return { x = x or 0, y = y or 0, set = function(self, a, b) self.x = a; self.y = b; return self end }
end

local function make_rect(x1, y1, x2, y2)
  return {
    x1 = x1 or 0, y1 = y1 or 0, x2 = x2 or 0, y2 = y2 or 0,
    set = function(self, a, b, c, d) self.x1, self.y1, self.x2, self.y2 = a, b, c, d; return self end,
  }
end

local function make_ini_ex()
  local data = {}
  local save_count = 0
  local obj = {
    _data = data,
    _save_count = function() return save_count end,
    section_exist = function(self, sec) return data[sec] ~= nil end,
    line_exist = function(self, sec, key)
      return data[sec] ~= nil and data[sec][key] ~= nil
    end,
    r_value = function(self, sec, key, typ, def)
      local s = data[sec]
      if not s or s[key] == nil then
        return def
      end
      local v = s[key]
      if typ == 1 then
        if type(v) == "boolean" then return v end
        return v == "true" or v == "1"
      elseif typ == 2 then
        return tonumber(v) or def
      else
        return tostring(v)
      end
    end,
    w_value = function(self, sec, key, val)
      if not data[sec] then data[sec] = {} end
      if val == nil then
        data[sec][key] = nil
      else
        data[sec][key] = val
      end
    end,
    save = function(self) save_count = save_count + 1 end,
    ini = {
      section_for_each = function() end,
    },
  }
  return obj
end

local function make_dummy_ini()
  return {
    section_exist = function() return false end,
    line_exist = function() return false end,
    line_count = function() return 0 end,
    r_line = function() return false, "", "" end,
    r_string_ex = function() return nil end,
    r_float_ex = function() return nil end,
    r_bool_ex = function() return nil end,
    section_for_each = function() end,
  }
end

-- Parse <options_item entry="..." group="..."/> bindings from real XML files.
-- Handles #include "ui\components\ui_opt_gameplay.xml" for tab_gameplay.
local function parse_xml_options_items(xml_path)
  local content = read_all(xml_path)
  -- Resolve includes into inline text while preserving parent tab tag
  content = content:gsub('#include%s+"([^"]+)"', function(inc)
    local norm = inc:gsub("\\", "/")
    local full = "gamedata/configs/" .. norm
    local f = io.open(full, "rb")
    if not f then return "" end
    local sub = f:read("*all")
    f:close()
    return sub
  end)

  local map = {} -- [tab_tag .. ":" .. ctrl_name] = { entry = ..., group = ... }
  local current_tab = nil
  local current_ctrl = nil
  for line in content:gmatch("[^\r\n]+") do
    local open_tab = line:match("<(tab_[%w_]+)>")
    if open_tab then current_tab = open_tab end
    local close_tab = line:match("</(tab_[%w_]+)>")
    if close_tab and close_tab == current_tab then current_tab = nil end

    local ctrl_tag = line:match("<([%w_]+)%s[^>]*x=")
    if ctrl_tag and not line:match("/>") then
      current_ctrl = ctrl_tag
    end
    local entry, group = line:match('<options_item[^>]*entry="([^"]+)"[^>]*group="([^"]+)"')
    if entry and group and current_tab and current_ctrl then
      map[current_tab .. ":" .. current_ctrl] = { entry = entry, group = group }
    end
    if ctrl_tag and line:match("</" .. ctrl_tag .. ">") then
      current_ctrl = nil
    end
    if current_ctrl and line:match("</" .. current_ctrl .. ">") then
      current_ctrl = nil
    end
  end
  return map
end

local function make_console(initial_cvars)
  local cvars = {}
  for k, v in pairs(initial_cvars or {}) do
    cvars[k] = v
  end
  local executed = {}
  local con = {
    _cvars = cvars,
    _executed = executed,
    execute = function(self, cmd)
      executed[#executed + 1] = cmd
      local key, val = cmd:match("^(%S+)%s+(.+)$")
      if key and val then
        if key == "g_game_difficulty" then
          if ENGINE_DIFFICULTY_TO_NUM[val] ~= nil then
            cvars[key] = val
          end
        else
          cvars[key] = val
        end
      end
    end,
    get_string = function(self, key)
      local v = cvars[key]
      if v == nil then return "" end
      return tostring(v)
    end,
    get_token = function(self, key)
      local v = cvars[key]
      if v == nil then return "" end
      return tostring(v)
    end,
    get_integer = function(self, key)
      return math.floor(tonumber(cvars[key]) or 0)
    end,
    get_float = function(self, key)
      return tonumber(cvars[key]) or 0
    end,
  }
  return con
end

-- Faithful CUIOptionsManager mock:
--   * R_ASSERT3 aborts if SetCurrentValues/SaveBackupValues/SaveValues called on unknown group
--   * Tracks per-control backup value (only saves cvar when control value ~= backup!)
--   * Models CUIComboBox::SaveOptValue() / CheckButton::SaveOptValue()
local function make_options_manager_factory(con)
  local groups = {} -- [group_name] = list of controls
  local backups = {} -- [group_name] = { [ctrl] = value }

  local function register_ctrl(group, entry, ctrl)
    if not groups[group] then groups[group] = {} end
    ctrl._opt_group = group
    ctrl._opt_entry = entry
    groups[group][#groups[group] + 1] = ctrl
  end

  local function ensure_group(group, op)
    if not groups[group] then
      error("R_ASSERT3(" .. op .. "): unknown options group '" .. tostring(group) .. "'", 3)
    end
  end

  local function read_ctrl_value(ctrl)
    if ctrl._kind == "check" then
      return ctrl:GetCheck() and "1" or "0"
    elseif ctrl._kind == "combo" then
      return ctrl:GetText()
    end
    return ""
  end

  local function write_ctrl_from_cvar(ctrl)
    local raw = con:get_string(ctrl._opt_entry)
    if ctrl._kind == "check" then
      ctrl:SetCheck(raw == "1" or raw == "on" or raw == "true")
    elseif ctrl._kind == "combo" then
      ctrl:SetText(raw)
    end
  end

  local opt_mgr = {
    SetCurrentValues = function(self, group)
      if group == "mm_opt_video_preset" or group == "mm_opt_video" or group == "mm_opt_sound"
        or group == "mm_opt_controls" or group == "key_binding" then
        return
      end
      ensure_group(group, "SetCurrentValues")
      for _, ctrl in ipairs(groups[group]) do
        write_ctrl_from_cvar(ctrl)
      end
    end,
    SaveBackupValues = function(self, group)
      if group == "mm_opt_video_preset" or group == "mm_opt_video" or group == "mm_opt_sound"
        or group == "mm_opt_controls" or group == "key_binding" then
        return
      end
      ensure_group(group, "SaveBackupValues")
      backups[group] = {}
      for _, ctrl in ipairs(groups[group]) do
        backups[group][ctrl] = read_ctrl_value(ctrl)
      end
    end,
    SaveValues = function(self, group)
      if group == "mm_opt_video_preset" or group == "mm_opt_video" or group == "mm_opt_sound"
        or group == "mm_opt_controls" or group == "key_binding" then
        return
      end
      ensure_group(group, "SaveValues")
      local grp_bk = backups[group] or {}
      for _, ctrl in ipairs(groups[group]) do
        local cur = read_ctrl_value(ctrl)
        local prev = grp_bk[ctrl]
        -- Faithful CUIOptionsItem::IsChangedOptValue() semantics: only writes when cur ~= backup!
        if cur ~= prev then
          con:execute(ctrl._opt_entry .. " " .. cur)
        end
      end
    end,
    UndoGroup = function(self, group)
      -- Engine only calls UndoGroup on video/sound; fail loudly if called on gameplay/interface
      if group == "mm_opt_gameplay" or group == "mm_opt_interface" then
        error("UndoGroup must NOT be called on " .. group .. " (broken CUIComboBox::UndoOptValue)", 2)
      end
    end,
    NeedVidRestart = function() return false end,
    NeedSystemRestart = function() return false end,
    OptionsPostAccept = function() end,
    SendMessage2Group = function() end,
  }

  local function new_instance()
    return opt_mgr
  end

  return new_instance, register_ctrl, groups
end

local function make_widget(kind, name)
  local w = {
    _kind = kind,
    _name = name,
    _text = "",
    _checked = false,
    _items = {},
    _current_id = 1,
    _shown = false,
    _enabled = true,
    _x = 0, _y = 0, _w = 100, _h = 24,
    _ival = 0, _fval = 0,
    SetWndPos = function(self, v) self._x, self._y = v.x, v.y end,
    GetWndPos = function(self) return make_vec2(self._x, self._y) end,
    SetWndSize = function(self, v) self._w, self._h = v.x, v.y end,
    GetWidth = function(self) return self._w end,
    GetHeight = function(self) return self._h end,
    SetWndRect = function() end,
    SetAutoDelete = function() end,
    Enable = function(self, e) self._enabled = e end,
    Show = function(self, s) self._shown = s end,
    IsShown = function(self) return self._shown end,
    ShowDialog = function(self, s) self._shown = s end,
    HideDialog = function(self) self._shown = false end,
    AttachChild = function() end,
    AddWindow = function() end,
    Clear = function() end,
    SetColor = function() end,
    SetTextColor = function() end,
    SetTextAlignment = function() end,
    AdjustHeightToText = function() end,
    InitTexture = function() end,
    SetStretchTexture = function() end,
    SetTextureColor = function() end,
    SetTextureRect = function() end,
    SetActiveTab = function(self, id) self._active_tab = id end,
    GetActiveId = function(self) return self._active_tab or "video" end,
    TextControl = function(self) return self end,
    SetText = function(self, t) self._text = tostring(t or "") end,
    GetText = function(self) return self._text end,
    SetCheck = function(self, c) self._checked = not not c end,
    GetCheck = function(self) return self._checked end,
    ClearList = function(self) self._items = {} end,
    AddItem = function(self, text, id) self._items[#self._items + 1] = { text = text, id = id } end,
    CurrentID = function(self) return self._current_id end,
    SetCurrentID = function(self, id)
      self._current_id = id
      for _, it in ipairs(self._items) do
        if it.id == id then
          self._text = it.text
          break
        end
      end
    end,
    AddItemSelectedCallback = function() end,
    AddItemDbClickCallback = function() end,
    ItemCount = function(self) return #self._items end,
    GetItems = function(self) return {} end,
    SetDraggingEnabled = function() end,
    SetOptIBounds = function() end,
    GetIValue = function(self) return self._ival end,
    SetIValue = function(self, v) self._ival = v end,
    GetFValue = function(self) return self._fval end,
    RemoveAll = function() end,
    AddTextItem = function() end,
    GetSize = function() return 0 end,
    GetItemByIndex = function() return nil end,
    InitMessageBox = function() end,
    SetVisibleMagnifier = function() end,
    IsCursorOverWindow = function() return false end,
    disable_id = function() end,
    enable_id = function() end,
    SetCurrentOptValue = function() end,
  }
  return w
end

local function make_base_env(con, opts)
  opts = opts or {}
  local callbacks = {}
  local xml_opt_map = opts.xml_opt_map or {}
  local register_opt_ctrl = opts.register_opt_ctrl

  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset,
    math = math, string = string, table = table, os = os,
    USE_MARSHAL = true,
    GAME_VERSION = "0.5.5",
    DEV_DEBUG = false,
    ALLOW_SAVING = true,
    strformat = string.format,
    printf = function() end,
    log = function() end,
    vector = function() return { x = 0, y = 0, z = 0, set = function(s, a, b, c) s.x, s.y, s.z = a, b, c; return s end } end,
    vector2 = function() return make_vec2(0, 0) end,
    Frect = function() return make_rect(0, 0, 0, 0) end,
    GetARGB = function(a, r, g, b) return { a = a, r = r, g = g, b = b } end,
    GetString = function(id) return RUSSIAN_STRINGS[id] or id end,
    device = function() return { width = 1920, height = 1080, frame = 1, pause = function() end } end,
    time_global = function() return 1000 end,
    time_global_async = function() return 1000 end,
    bit_or = function(a, b) return a end,
    get_console = function() return con end,
    level = {
      present = function() return opts.level_present ~= false end,
      name = function() return opts.level_name or "l01_escape" end,
      game_id = function() return 1 end,
      get_game_difficulty = function() return ENGINE_DIFFICULTY_TO_NUM[con:get_string("g_game_difficulty")] or 1 end,
      show_indicators = function() end,
      enable_input = function() end,
      show_weapon = function() end,
    },
    alife = function() return opts.alife_obj end,
    system_ini = function() return make_dummy_ini() end,
    game_ini = function() return make_dummy_ini() end,
    ini_file = function(path)
      if tostring(path):find("new_game_options", 1, true) then
        local d = make_dummy_ini()
        d.line_count = function(_, sec)
          if sec == "new_game_hardcore_lives" then return 1 end
          return 0
        end
        d.r_line = function(_, sec, i)
          if sec == "new_game_hardcore_lives" and i == 0 then
            return true, "1", "1,st_off"
          end
          return false, "", ""
        end
        return d
      end
      return make_dummy_ini()
    end,
    ini_file_ex = function() return make_ini_ex() end,
    config_file_exists = function() return false end,
    ui_events = {
      BUTTON_CLICKED = 1,
      LIST_ITEM_SELECT = 2,
      TAB_CHANGED = 3,
      EDIT_TEXT_COMMIT = 4,
      LIST_ITEM_CLICKED = 5,
      WINDOW_LBUTTON_DB_CLICK = 6,
      MESSAGE_BOX_OK_CLICKED = 7,
      MESSAGE_BOX_CANCEL_CLICKED = 8,
      MESSAGE_BOX_YES_CLICKED = 9,
      MESSAGE_BOX_NO_CLICKED = 10,
      MESSAGE_BOX_QUIT_GAME_CLICKED = 11,
      MESSAGE_BOX_QUIT_WIN_CLICKED = 12,
      MAIN_MENU_RELOADED = 13,
      WINDOW_KEY_PRESSED = 14,
    },
    DIK_keys = { DIK_ESCAPE = 1, DIK_Q = 2 },
    key_bindings = {},
    dik_to_bind = function() return 0 end,
    CUIMessageBoxEx = function() return make_widget("msgbox", "msgbox") end,
    CUIScriptWnd = {},
    CUIWindow = {},
    object_binder = {
      __init = function(self, obj) self.object = obj end,
      load = function() end,
      save = function() end,
      net_spawn = function() return true end,
      net_destroy = function() end,
      reinit = function() end,
      update = function() end,
    },
    super = function() end,
    db = { storage = { [0] = {} } },
    main_menu = { get_main_menu = function() return {} end },
    xrs_debug_tools = { on_game_start = function() end, activate_feature = function() end, deactivate_feature = function() end },
    xrs_dyn_music = { ambient_vol = 0.5 },
    sim_tables = {
      new_game_sectors = { "default" },
      labs = {},
      smart_types = {},
      factions = { "stalker" },
      mutants_tier_by_lvl = {},
      descr_diff = { [1] = { color = "0,255,255,255", string_id = "easy" } },
    },
    util_relations = {},
    game_relations = { get_factions_community_with_custom = function() return 0 end },
    relation_registry = { community_default_relation = function() return 0 end },
    alun_utils = {
      str_explode = function(s, sep)
        local t = {}
        for p in tostring(s):gmatch("[^" .. sep .. "]+") do t[#t + 1] = p end
        return t
      end,
      split = function(s, sep)
        local t = {}
        for p in tostring(s):gmatch("[^" .. sep .. "]+") do t[#t + 1] = p end
        return t
      end,
      collect_section = function() return {} end,
    },
    set_save_marker = function() end,
    sound_theme = { load_sound = function() end },
    inventory_upgrades = { save_state = function() end, load_state = function() end },
    xr_sound = { actor_save_state = function() end, actor_load_state = function() end },
    task_manager = { save_state = function() end, load_state = function() end },
    level_weathers = {
      get_weather_manager = function() return { save_state = function() end, load_state = function() end } end,
      atmosfear_init = function() end,
      valid_levels = {},
    },
    surge_manager = { save_state = function() end, load_state = function() end },
    psi_storm_manager = { save_state = function() end, load_state = function() end },
    sr_psy_antenna = {},
    is_enough_address_space_available = function() return true end,
    sim_smart = { rerender_smart_icons = function() end },
    FS = { FS_ListFiles = 1, FS_RootOnly = 2, FS_sort_by_modif_down = 3 },
    getFS = function()
      return {
        file_list_open_ex = function() return { Size = function() return 0 end, Sort = function() end } end,
        update_path = function() return "" end,
      }
    end,
    ui_mm_faction_select_wnd = {
      select_faction_wnd = function()
        return {
          SetCancelCallback = function() end,
          SetSelectCallback = function() end,
          ShowDialog = function() end,
          HideDialog = function() end,
          Show = function() end,
        }
      end,
    },
    SIMBOARD = { simulation_started = true },
    RegisterScriptCallback = function(name, fn)
      callbacks[name] = callbacks[name] or {}
      callbacks[name][#callbacks[name] + 1] = fn
    end,
    SendScriptCallback = function(name, ...)
      if name == "opt_menu_on_init" and env.axr_main_options then
        env.axr_main_options.opt_menu_on_init(...)
      elseif name == "opt_menu_on_set_values" and env.axr_main_options then
        env.axr_main_options.opt_menu_on_set_values(...)
      elseif name == "opt_menu_on_accept" and env.axr_main_options then
        env.axr_main_options.opt_menu_on_accept(...)
      end
      for _, fn in ipairs(callbacks[name] or {}) do
        fn(...)
      end
    end,
    CScriptXmlInit = function()
      return {
        ParseFile = function() end,
        InitStatic = function(self, tag) return make_widget("static", tag) end,
        InitMMShniaga = function(self, tag) return make_widget("shniaga", tag) end,
        InitFrame = function(self, tag) return make_widget("frame", tag) end,
        InitFrameLine = function(self, tag) return make_widget("frameline", tag) end,
        InitKeyBinding = function(self, tag) return make_widget("keybind", tag) end,
        InitTextWnd = function(self, tag) return make_widget("text", tag) end,
        InitScrollView = function(self, tag) return make_widget("scroll", tag) end,
        InitWindow = function(self, tag) return make_widget("window", tag) end,
        InitTab = function(self, tag) return make_widget("tab", tag) end,
        Init3tButton = function(self, tag) return make_widget("btn", tag) end,
        InitEditBox = function(self, tag) return make_widget("edit", tag) end,
        InitDragDropListEx = function(self, tag) return make_widget("ddlist", tag) end,
        InitListBox = function(self, tag) return make_widget("listbox", tag) end,
        InitTrackBar = function(self, tag) return make_widget("track", tag) end,
        InitCheck = function(self, tag)
          local w = make_widget("check", tag)
          local bind = xml_opt_map[tag]
          if bind and register_opt_ctrl then
            register_opt_ctrl(bind.group, bind.entry, w)
          end
          return w
        end,
        InitComboBox = function(self, tag)
          local w = make_widget("combo", tag)
          local bind = xml_opt_map[tag]
          if bind and register_opt_ctrl then
            register_opt_ctrl(bind.group, bind.entry, w)
          end
          return w
        end,
      }
    end,
    class = function(cname)
      local cls = {}
      cls.__index = cls
      function cls:Register() end
      function cls:AddCallback() end
      function cls:SetWndRect() end
      function cls:SetWndPos() end
      function cls:SetWndSize() end
      function cls:SetAutoDelete() end
      function cls:Enable() end
      function cls:Show() end
      function cls:ShowDialog() end
      function cls:HideDialog() end
      function cls:IsShown() return false end
      function cls:AttachChild() end
      local mt = {
        __call = function(c, ...)
          local obj = setmetatable({}, c)
          if obj.__init then obj:__init(...) end
          return obj
        end,
      }
      setmetatable(cls, mt)
      env[cname] = cls
      return function(base)
        if base and base.__init then
          cls._base = base
          setmetatable(cls, {
            __index = base,
            __call = mt.__call,
          })
        end
        return cls
      end
    end,
  }
  env._G = env
  env.utils = {
    is_widescreen = function() return true end,
    level_changing = function() return false end,
    save_var = function() end,
    warn = function() end,
    game_difficulty_by_num = {
      [0] = "gd_novice",
      [1] = "gd_stalker",
      [2] = "gd_veteran",
      [3] = "gd_master",
    },
  }
  env.axr_main = {
    config = make_ini_ex(),
    alife = make_ini_ex(),
  }
  env.alife_storage_manager = {
    _state = { game_object = {} },
    get_state = function() return env.alife_storage_manager._state end,
    get_game_object_state = function(obj, create)
      local id = obj:id()
      local st = env.alife_storage_manager._state.game_object[id]
      if not st and create then
        st = { name = obj:name() }
        env.alife_storage_manager._state.game_object[id] = st
      end
      return st
    end,
  }
  return env
end

-- Load ui_mm_faction_select + ui_main_menu into a clean env
local function setup_menu_env(initial_diff)
  local con = make_console({ g_game_difficulty = initial_diff })
  local env = make_base_env(con, { level_present = false })
  local faction_ctor_calls = 0
  local start_game_calls = 0
  local start_game_diff = nil

  local editor_env = {
    faction_editor_ui = function()
      return {
        RenameFactionsStrings = function() end,
        ShowDialog = function() end,
        OnShowDialog = function() end,
      }
    end,
    GetName = function(f) return f end,
    GetIcon = function(f) return f end,
    GetDescr = function(f) return f end,
    GetDescrDifficulty = function() return 1 end,
    IsFactionPlayable = function() return true end,
  }
  env.ui_mm_faction_editor = editor_env

  -- Load real ui_mm_faction_select.script
  load_file_in_env("gamedata/scripts/ui_mm_faction_select.script", env)
  local real_faction_ui = env.faction_ui
  env.ui_mm_faction_select = {
    faction_ui = function(owner)
      faction_ctor_calls = faction_ctor_calls + 1
      local inst = real_faction_ui(owner)
      -- Stub unrelated helpers used by OnStartGame / OnRandomize
      inst.UpdateAll = function(self, rand, faction)
        self:LoadFaction(rand, faction)
      end
      inst.UpdateFaction = function() end
      return inst
    end,
  }

  -- Load real ui_main_menu.script
  load_file_in_env("gamedata/scripts/ui_main_menu.script", env)
  env.main_menu.get_main_menu = function() return {} end

  -- Hook StartGame to record the exact difficulty at launch time
  local real_StartGame = env.main_menu.StartGame
  env.main_menu.StartGame = function(self)
    start_game_calls = start_game_calls + 1
    start_game_diff = con:get_string("g_game_difficulty")
    return real_StartGame(self)
  end

  return env, con, function() return faction_ctor_calls end, function() return start_game_calls, start_game_diff end
end

-- Helper to construct an options_dialog with real XML + real scripts
local function setup_options_env(con, axr_cfg)
  local xml_map = parse_xml_options_items("gamedata/configs/ui/ui_mm_opt.xml")
  local opt_mgr_new, register_ctrl, groups = make_options_manager_factory(con)
  local env = make_base_env(con, { xml_opt_map = xml_map, register_opt_ctrl = register_ctrl })
  env.COptionsManager = opt_mgr_new
  if axr_cfg then
    env.axr_main.config = axr_cfg
  end

  -- Load real axr_main_options.script
  local axr_opt_env = setmetatable({}, { __index = env })
  load_file_in_env("gamedata/scripts/axr_main_options.script", axr_opt_env)
  env.axr_main_options = axr_opt_env

  -- Load real option tab scripts
  for _, tab in ipairs({
    "ui_mm_opt_video", "ui_mm_opt_sound", "ui_mm_opt_gameplay", "ui_mm_opt_optimizations",
    "ui_mm_opt_interface", "ui_mm_opt_night", "ui_mm_opt_events", "ui_mm_opt_capturing",
    "ui_mm_opt_alife", "ui_mm_opt_mutants", "ui_mm_opt_controls", "ui_mm_opt_weather",
  }) do
    local tenv = setmetatable({}, { __index = env })
    load_file_in_env("gamedata/scripts/" .. tab .. ".script", tenv)
    env[tab] = tenv
  end

  -- Load real ui_mm_opt_main.script
  load_file_in_env("gamedata/scripts/ui_mm_opt_main.script", env)

  local owner = make_widget("main_menu", "main_menu")
  local dlg = env.options_dialog()
  dlg.owner = owner
  return env, dlg, groups
end

-- Tests --------------------------------------------------------------------------

-- (a) main_menu:__init() must NOT construct faction_ui or alter g_game_difficulty
for _, diff in ipairs({ "gd_novice", "gd_stalker", "gd_veteran", "gd_master" }) do
  test("(a) main_menu:__init() preserves " .. diff .. " without constructing faction_ui", function()
    local env, con, ctor_count = setup_menu_env(diff)
    local mm = env.main_menu()
    assert_true(mm ~= nil, "main_menu created")
    assert_eq(ctor_count(), 0, "faction_ui must not be eagerly constructed")
    assert_eq(con:get_string("g_game_difficulty"), diff, "g_game_difficulty must stay " .. diff)
    -- Also verify no g_game_difficulty execute happened at all
    for _, cmd in ipairs(con._executed) do
      assert_false(cmd:match("^g_game_difficulty"), "unexpected console cmd: " .. cmd)
    end
  end)
end

-- (b) New Game preview / Randomize / Back must NOT alter g_game_difficulty; OnStartGame MUST apply it
test("(b) OnButton_credits_clicked + select/randomize + OnQuit leave g_game_difficulty untouched", function()
  local env, con, ctor_count, start_info = setup_menu_env("gd_master")
  local mm = env.main_menu()
  mm:OnButton_credits_clicked()
  assert_eq(ctor_count(), 1, "ShowFactionUI constructs faction_ui once")
  assert_eq(con:get_string("g_game_difficulty"), "gd_master", "opening New Game must preserve master")

  -- Inspect created faction_ui instance via wrapper trick: capture from ShowFactionUI
  local captured
  local orig_ctor = env.ui_mm_faction_select.faction_ui
  env.ui_mm_faction_select.faction_ui = function(owner)
    captured = orig_ctor(owner)
    return captured
  end
  mm:OnButton_credits_clicked()
  assert_eq(captured.selected_difficulty, "master", "LoadDifficulty reads current console difficulty")
  assert_eq(captured.selected_money, captured.table_difficulty_money.master, "money synced to master")
  assert_eq(con:get_string("g_game_difficulty"), "gd_master", "LoadDifficulty must not execute cvar")

  -- Simulate selecting Novice in dropdown and pressing Back/Esc
  captured.list_difficulty:SetCurrentID(1) -- novice
  captured:OnSelectDifficulty()
  assert_eq(captured.selected_difficulty, "novice", "selected_difficulty updated")
  assert_eq(captured.selected_money, captured.table_difficulty_money.novice, "money updated to novice")
  assert_eq(con:get_string("g_game_difficulty"), "gd_master", "OnSelectDifficulty must not mutate live cvar")

  -- Randomize preview must not mutate live cvar either
  math.randomseed(42)
  captured:LoadDifficulty(true)
  assert_eq(con:get_string("g_game_difficulty"), "gd_master", "LoadDifficulty(true) must not mutate live cvar")

  -- Back / Quit
  captured:OnQuit()
  assert_eq(con:get_string("g_game_difficulty"), "gd_master", "OnQuit must leave live cvar untouched")
  local calls = start_info()
  assert_eq(calls, 0, "StartGame not called")
end)

test("(b2) OnStartGame applies selected difficulty in BOTH normal and no-axr_main branches", function()
  -- Branch 1: normal start
  local env, con, _, start_info = setup_menu_env("gd_master")
  local captured
  local orig_ctor = env.ui_mm_faction_select.faction_ui
  env.ui_mm_faction_select.faction_ui = function(owner)
    captured = orig_ctor(owner)
    return captured
  end
  local mm = env.main_menu()
  mm:OnButton_credits_clicked()
  captured.character_name:SetText("Strelok")
  captured.selected_map = "l01_escape"
  captured.table_map = { "l01_escape" }
  env.set_start_position_from_smart = function() end
  captured.list_difficulty:SetCurrentID(3) -- veteran
  captured:OnSelectDifficulty()
  assert_eq(con:get_string("g_game_difficulty"), "gd_master", "still master before OnStartGame")
  captured:OnStartGame()
  local calls, diff_at_start = start_info()
  assert_eq(calls, 1, "StartGame called once")
  assert_eq(diff_at_start, "gd_veteran", "StartGame sees newly chosen veteran")
  assert_eq(con:get_string("g_game_difficulty"), "gd_veteran", "cvar set to veteran")

  -- Branch 2: early return when axr_main is missing
  local env2, con2, _, start_info2 = setup_menu_env("gd_master")
  local captured2
  local orig_ctor2 = env2.ui_mm_faction_select.faction_ui
  env2.ui_mm_faction_select.faction_ui = function(owner)
    captured2 = orig_ctor2(owner)
    return captured2
  end
  local mm2 = env2.main_menu()
  mm2:OnButton_credits_clicked()
  captured2.list_difficulty:SetCurrentID(1) -- novice
  captured2:OnSelectDifficulty()
  env2.axr_main = nil
  captured2:OnStartGame()
  local calls2, diff_at_start2 = start_info2()
  assert_eq(calls2, 1, "StartGame called in no-axr_main branch")
  assert_eq(diff_at_start2, "gd_novice", "no-axr_main branch applies novice before StartGame")
end)

-- (c) Save -> reload -> ESC (main_menu) -> save -> level change -> ESC round-trip
for _, diff in ipairs({ "gd_novice", "gd_veteran", "gd_master" }) do
  test("(c) save/load/ESC/level-change round-trip preserves " .. diff, function()
    local con = make_console({ g_game_difficulty = diff })
    local env = make_base_env(con, { level_present = true })
    load_file_in_env("gamedata/scripts/bind_stalker.script", env)
    local actor = {
      id = function() return 0 end,
      name = function() return "actor" end,
      active_slot = function() return 0 end,
    }
    env.db.actor = actor
    local binder = env.actor_binder(actor)
    binder.object = actor
    binder.st = {}

    -- 1. Save game
    binder:save_state(env.alife_storage_manager.get_state())
    assert_eq(env.alife_storage_manager.get_state().game_object[0].actor_binder.game_difficulty,
      ENGINE_DIFFICULTY_TO_NUM[diff], "difficulty stored in marshal state")

    -- 2. Simulate restart (engine resets cvar to default gd_stalker before load)
    con:execute("g_game_difficulty gd_stalker")
    -- 3. Load game -> load_state restores difficulty
    binder:load_state(env.alife_storage_manager.get_state())
    assert_eq(con:get_string("g_game_difficulty"), diff, "load_state restored " .. diff)

    -- 4. Press ESC (new main_menu instance must NOT reset difficulty!)
    env.ui_mm_faction_editor = { faction_editor_ui = function() return { RenameFactionsStrings = function() end } end }
    env.ui_mm_faction_select = { faction_ui = function() error("must not construct faction_ui on ESC") end }
    load_file_in_env("gamedata/scripts/ui_main_menu.script", env)
    env.main_menu.get_main_menu = function() return {} end
    env.main_menu()
    assert_eq(con:get_string("g_game_difficulty"), diff, "ESC after load preserved " .. diff)

    -- 5. Save -> simulate level change -> load -> ESC
    binder:save_state(env.alife_storage_manager.get_state())
    con:execute("g_game_difficulty gd_stalker")
    binder:load_state(env.alife_storage_manager.get_state())
    assert_eq(con:get_string("g_game_difficulty"), diff, "level change restored " .. diff)
    env.main_menu()
    assert_eq(con:get_string("g_game_difficulty"), diff, "ESC after level change preserved " .. diff)
  end)
end

-- (d) Cached options_dialog: change -> accept -> change back -> accept -> change -> cancel -> accept other
test("(d) cached options_dialog handles round-trip changes and cancel cleanly", function()
  local con = make_console({ g_game_difficulty = "gd_stalker", hud_draw = "1" })
  local env, dlg = setup_options_env(con)

  -- 1st open: build gameplay tab, change stalker -> master -> Accept
  dlg:SetCurrentValues()
  dlg:GenerateTabNow("gameplay")
  local diff_ctrl = nil
  for _, row in ipairs(dlg.options.gameplay) do
    for _, item in ipairs(row) do
      if item.id == "difficulty" then diff_ctrl = item.ctrl end
    end
  end
  assert_true(diff_ctrl ~= nil, "difficulty combo control exists")
  assert_eq(diff_ctrl:GetText(), "gd_stalker", "1st open shows live gd_stalker")
  diff_ctrl:SetText("gd_master")
  dlg:OnBtnAccept()
  assert_eq(con:get_string("g_game_difficulty"), "gd_master", "1st accept saved gd_master")

  -- 2nd open: change master -> stalker -> Accept (would be skipped if SaveBackupValues was missing!)
  dlg:SetCurrentValues()
  assert_eq(diff_ctrl:GetText(), "gd_master", "2nd open shows live gd_master")
  diff_ctrl:SetText("gd_stalker")
  dlg:OnBtnAccept()
  assert_eq(con:get_string("g_game_difficulty"), "gd_stalker", "2nd accept saved gd_stalker (backup refreshed)")

  -- 3rd open: change stalker -> master -> Cancel (must NOT call UndoGroup on gameplay!)
  dlg:SetCurrentValues()
  assert_eq(diff_ctrl:GetText(), "gd_stalker", "3rd open shows gd_stalker")
  diff_ctrl:SetText("gd_master")
  dlg:OnBtnCancel()
  assert_eq(con:get_string("g_game_difficulty"), "gd_stalker", "Cancel did not change cvar")

  -- 4th open: SetCurrentValues must discard cancelled edit; Accept unrelated option must NOT leak gd_master
  dlg:SetCurrentValues()
  assert_eq(diff_ctrl:GetText(), "gd_stalker", "4th open reset cancelled edit back to gd_stalker")
  dlg:GenerateTabNow("interface")
  local hud_ctrl = dlg.hud_draw
  assert_true(hud_ctrl ~= nil, "hud_draw check control exists")
  hud_ctrl:SetCheck(false)
  dlg:OnBtnAccept()
  assert_eq(con:get_string("g_game_difficulty"), "gd_stalker", "cancelled difficulty did NOT leak")
  assert_eq(con:get_string("hud_draw"), "0", "unrelated hud_draw change persisted")
end)

-- (e) Both XMLs bind tab_interface:check_hud_draw to mm_opt_interface; works in either tab order
test("(e) ui_mm_opt.xml & ui_mm_opt_16.xml bind tab_interface:check_hud_draw to mm_opt_interface", function()
  for _, path in ipairs({ "gamedata/configs/ui/ui_mm_opt.xml", "gamedata/configs/ui/ui_mm_opt_16.xml" }) do
    local map = parse_xml_options_items(path)
    local bind = map["tab_interface:check_hud_draw"]
    assert_true(bind ~= nil, path .. " missing tab_interface:check_hud_draw options_item")
    assert_eq(bind.entry, "hud_draw", path .. " wrong entry")
    assert_eq(bind.group, "mm_opt_interface", path .. " wrong group")
  end
end)

test("(e2) check_hud_draw works whether Interface or Gameplay is generated first", function()
  -- Order 1: Interface first, Gameplay NOT visited before Accept
  local con1 = make_console({ hud_draw = "1", g_game_difficulty = "gd_veteran" })
  local _, dlg1 = setup_options_env(con1)
  dlg1:SetCurrentValues()
  dlg1:GenerateTabNow("interface")
  assert_eq(dlg1.hud_draw:GetCheck(), true, "order1: initialized to live hud_draw=1")
  dlg1.hud_draw:SetCheck(false)
  dlg1:OnBtnAccept()
  assert_eq(con1:get_string("hud_draw"), "0", "order1: toggle survived CompleteLazyGeneration + Accept")
  assert_eq(con1:get_string("g_game_difficulty"), "gd_veteran", "order1: difficulty untouched")

  -- Order 2: Gameplay first, then Interface
  local con2 = make_console({ hud_draw = "0", g_game_difficulty = "gd_master" })
  local _, dlg2 = setup_options_env(con2)
  dlg2:SetCurrentValues()
  dlg2:GenerateTabNow("gameplay")
  dlg2:GenerateTabNow("interface")
  assert_eq(dlg2.hud_draw:GetCheck(), false, "order2: initialized to live hud_draw=0")
  dlg2.hud_draw:SetCheck(true)
  dlg2:OnBtnAccept()
  assert_eq(con2:get_string("hud_draw"), "1", "order2: toggle persisted")
  assert_eq(con2:get_string("g_game_difficulty"), "gd_master", "order2: difficulty untouched")
end)

-- (f) axr_main_options never writes or overwrites any of the 18 engine-backed keys
test("(f) axr_main_options ignores all 18 engine-backed rows on init/set/reset/accept", function()
  local engine_ids = {
    "difficulty", "show_crosshair", "dyn_crosshair", "show_weapon", "crosshair_distance",
    "tips", "important_save", "crouch_toggle", "show_tracers", "outfit_faction",
    "shot_effects", "quick_unload_upgraded_weapons", "quick_unload_new_weapons",
    "quick_unload_scopes_weapons", "quick_unload_gl_weapons",
    "quick_unload_silencers_weapons", "consumable_animation", "hud_draw",
  }
  local con = make_console({
    g_game_difficulty = "gd_master",
    hud_draw = "1",
    hud_crosshair = "1",
  })
  local axr_cfg = make_ini_ex()
  -- Seed poisoned/stale values in axr_options.ltx to prove they are ignored
  axr_cfg:w_value("mm_options", "difficulty", "POISONED_LOCALIZED_TEXT")
  axr_cfg:w_value("mm_options", "enable_hud_draw", false)
  axr_cfg:w_value("mm_options", "enable_show_crosshair", false)

  local env, dlg = setup_options_env(con, axr_cfg)
  dlg:SetCurrentValues()
  dlg:GenerateTabNow("gameplay")
  dlg:GenerateTabNow("interface")

  -- Verify all 18 rows have not_option = true
  local found = {}
  for _, tab in ipairs({ "gameplay", "interface" }) do
    for _, row in ipairs(dlg.options[tab]) do
      local list = (#row > 0) and row or { row }
      for _, it in ipairs(list) do
        if it.id then
          found[it.id] = it
        end
      end
    end
  end
  for _, id in ipairs(engine_ids) do
    assert_true(found[id] ~= nil, "missing row: " .. id)
    assert_eq(found[id].not_option, true, id .. " must have not_option = true")
  end

  -- Poisoned axr_options values must NOT overwrite live engine controls
  assert_eq(found.difficulty.ctrl:GetText(), "gd_master", "difficulty not overwritten by axr_options")
  assert_eq(found.hud_draw.ctrl:GetCheck(), true, "hud_draw not overwritten by axr_options")
  assert_eq(found.show_crosshair.ctrl:GetCheck(), true, "show_crosshair not overwritten by axr_options")

  -- OnBtnResetToDefault on gameplay must NOT blank engine controls
  dlg.tab = { GetActiveId = function() return "gameplay" end }
  dlg:OnBtnResetToDefault()
  assert_eq(found.difficulty.ctrl:GetText(), "gd_master", "reset must not blank difficulty")
  assert_eq(found.show_crosshair.ctrl:GetCheck(), true, "reset must not blank show_crosshair")

  -- Accept must NOT write any of the 18 keys (or enable_<id>) into axr_options.ltx
  local clean_cfg = make_ini_ex()
  local con2 = make_console({ g_game_difficulty = "gd_veteran", hud_draw = "1", hud_crosshair = "1" })
  local _, dlg2 = setup_options_env(con2, clean_cfg)
  dlg2:SetCurrentValues()
  dlg2:OnBtnAccept()
  for _, id in ipairs(engine_ids) do
    assert_false(clean_cfg:line_exist("mm_options", id), "axr_options must not contain " .. id)
    assert_false(clean_cfg:line_exist("mm_options", "enable_" .. id), "axr_options must not contain enable_" .. id)
  end
end)

-- (g) bind_stalker_ext.actor_on_net_spawn & ui_mm_opt_gameplay hardcore_ai_aim use tuned radians preset
test("(g) bind_stalker_ext & ui_mm_opt_gameplay apply tuned hardcore_ai_aim radians preset", function()
  -- Enabled (bind_stalker_ext)
  local con1 = make_console()
  local env1 = make_base_env(con1)
  env1.axr_main.config:w_value("mm_options", "enable_hardcore_ai_aim", true)
  env1.axr_main.config:w_value("mm_options", "hardcore_ai_aim", false) -- stale bare key must be ignored
  load_file_in_env("gamedata/scripts/bind_stalker_ext.script", env1)
  env1.actor_on_net_spawn({})
  assert_eq(con1:get_string("ai_aim_max_angle"), "1.0", "net_spawn hardcore on: ai_aim_max_angle")
  assert_eq(con1:get_string("ai_aim_min_angle"), "0.25", "net_spawn hardcore on: ai_aim_min_angle")
  assert_eq(con1:get_string("ai_aim_min_speed"), "0.36", "net_spawn hardcore on: ai_aim_min_speed")
  assert_eq(con1:get_string("ai_aim_predict_time"), "0.34", "net_spawn hardcore on: ai_aim_predict_time")

  -- Disabled (bind_stalker_ext)
  local con2 = make_console()
  local env2 = make_base_env(con2)
  env2.axr_main.config:w_value("mm_options", "enable_hardcore_ai_aim", false)
  env2.axr_main.config:w_value("mm_options", "hardcore_ai_aim", true) -- stale bare key must be ignored
  load_file_in_env("gamedata/scripts/bind_stalker_ext.script", env2)
  env2.actor_on_net_spawn({})
  assert_eq(con2:get_string("ai_aim_max_angle"), "0.7854", "net_spawn hardcore off: ai_aim_max_angle")
  assert_eq(con2:get_string("ai_aim_min_angle"), "0.19635", "net_spawn hardcore off: ai_aim_min_angle")
  assert_eq(con2:get_string("ai_aim_min_speed"), "0.24", "net_spawn hardcore off: ai_aim_min_speed")
  assert_eq(con2:get_string("ai_aim_predict_time"), "0.40", "net_spawn hardcore off: ai_aim_predict_time")

  -- ui_mm_opt_gameplay hardcore_ai_aim.on_accept (on & off)
  local con3 = make_console()
  local _, dlg3 = setup_options_env(con3)
  dlg3:SetCurrentValues()
  dlg3:GenerateTabNow("gameplay")
  local hc_item = nil
  for _, row in ipairs(dlg3.options.gameplay) do
    local list = (#row > 0) and row or { row }
    for _, it in ipairs(list) do
      if it.id == "hardcore_ai_aim" then hc_item = it end
    end
  end
  assert_true(hc_item ~= nil, "hardcore_ai_aim option row exists")
  hc_item.ctrl:SetCheck(true)
  hc_item.on_accept(dlg3, nil, hc_item)
  assert_eq(con3:get_string("ai_aim_max_angle"), "1.0", "on_accept hardcore on: ai_aim_max_angle")
  assert_eq(con3:get_string("ai_aim_min_angle"), "0.25", "on_accept hardcore on: ai_aim_min_angle")
  assert_eq(con3:get_string("ai_aim_min_speed"), "0.36", "on_accept hardcore on: ai_aim_min_speed")
  assert_eq(con3:get_string("ai_aim_predict_time"), "0.34", "on_accept hardcore on: ai_aim_predict_time")

  hc_item.ctrl:SetCheck(false)
  hc_item.on_accept(dlg3, nil, hc_item)
  assert_eq(con3:get_string("ai_aim_max_angle"), "0.7854", "on_accept hardcore off: ai_aim_max_angle")
  assert_eq(con3:get_string("ai_aim_min_angle"), "0.19635", "on_accept hardcore off: ai_aim_min_angle")
  assert_eq(con3:get_string("ai_aim_min_speed"), "0.24", "on_accept hardcore off: ai_aim_min_speed")
  assert_eq(con3:get_string("ai_aim_predict_time"), "0.40", "on_accept hardcore off: ai_aim_predict_time")
end)

-- (h) gw_zt_version 1.0.6-patch1 localized menu badge & XML entries
test("(h) gw_zt_version 1.0.6-patch1 badge formats rus/eng and falls back cleanly", function()
  local function parse_string_table(path)
    local xml = read_all(path)
    local out = {}
    for id, body in xml:gmatch('<string%s+id="([^"]+)">(.-)</string>') do
      local text = body:match("<text>(.-)</text>")
      if text then out[id] = text end
    end
    return out
  end

  local rus = parse_string_table("gamedata/configs/text/rus/st_gw_squad_reports.xml")
  local eng = parse_string_table("gamedata/configs/text/eng/st_gw_squad_reports.xml")
  assert_eq(rus.st_gw_addon_menu_badge_patch, "Тактика Зоны %s - Патч %s", "rus patch badge template")
  assert_eq(eng.st_gw_addon_menu_badge_patch, "Zone Tactics %s - Patch %s", "eng patch badge template")

  local function load_version(tbl)
    local env = {
      type = type, string = string, tostring = tostring, printf = function() end,
      game = { translate_string = function(id) return tbl[id] or id end },
    }
    load_file_in_env("gamedata/scripts/gw_zt_version.script", env)
    return env
  end

  local v_rus = load_version(rus)
  assert_eq(v_rus.VERSION, "1.0.6-patch1", "VERSION")
  assert_eq(v_rus.BASE_VERSION, "1.0.6", "BASE_VERSION")
  assert_eq(v_rus.PATCH, 1, "PATCH")
  assert_eq(v_rus.COMPAT_GW, "0.5.5", "COMPAT_GW")
  assert_eq(v_rus.LABEL, "Zone Tactics 1.0.6-patch1", "LABEL")
  assert_eq(v_rus.get_menu_label(), "Тактика Зоны 1.0.6 - Патч 1", "rus menu label")

  local v_eng = load_version(eng)
  assert_eq(v_eng.get_menu_label(), "Zone Tactics 1.0.6 - Patch 1", "eng menu label")

  v_rus.PATCH, v_eng.PATCH = 0, 0
  assert_eq(v_rus.get_menu_label(), "Тактика Зоны 1.0.6-patch1", "rus menu label without a patch")
  assert_eq(v_eng.get_menu_label(), "Zone Tactics 1.0.6-patch1", "eng menu label without a patch")

  local v_fb = load_version({ st_gw_addon_menu_badge = eng.st_gw_addon_menu_badge })
  assert_eq(v_fb.get_menu_label(), "Zone Tactics 1.0.6-patch1", "fallback to st_gw_addon_menu_badge")

  local v_lbl = load_version({})
  assert_eq(v_lbl.get_menu_label(), "Zone Tactics 1.0.6-patch1", "fallback to LABEL")
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then
  os.exit(1)
end
