-- Translator view: type on the left, read the translation on the right.
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local TARGETS = {
  { code = "en", label = "English" },
  { code = "ru", label = "Russian" },
  { code = "es", label = "Spanish" },
  { code = "de", label = "German" },
  { code = "fr", label = "French" },
  { code = "it", label = "Italian" },
  { code = "pt", label = "Portuguese" },
  { code = "uk", label = "Ukrainian" },
  { code = "zh-CN", label = "Chinese" },
  { code = "ja", label = "Japanese" },
  { code = "ko", label = "Korean" },
}

local NAMES = {
  en = "English", ru = "Russian", es = "Spanish", de = "German", fr = "French",
  it = "Italian", pt = "Portuguese", uk = "Ukrainian", ["zh-CN"] = "Chinese", zh = "Chinese",
  ja = "Japanese", ko = "Korean", ar = "Arabic", tr = "Turkish", pl = "Polish",
  nl = "Dutch", sv = "Swedish", cs = "Czech", hi = "Hindi", id = "Indonesian",
}

local T = state {
  text = "",
  target = "en",
  result = "",
  detected = "",
  loading = false,
  error = "",
}

local M = { T = T, targets = TARGETS }

local reqGen = 0
local debounce = nil

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
end

local function encode(s)
  return (tostring(s or ""):gsub("[^%w%-_%.~]", function(ch)
    return string.format("%%%02X", string.byte(ch))
  end))
end

local function langName(code)
  code = tostring(code or "")
  if code == "" then return "" end
  return NAMES[code] or code:upper()
end

local function targetInfo(code)
  for _, t in ipairs(TARGETS) do
    if t.code == code then return t end
  end
  return TARGETS[1]
end

local function setResult(result, detected)
  T.result = result or ""
  T.detected = detected or ""
  T.loading = false
  T.error = ""
end

local function fallbackTranslate(text, target, gen)
  local base = tostring(target or "en"):match("^[^-]+") or "en"
  local url = "https://api.mymemory.translated.net/get?q=" .. encode(text) .. "&langpair=auto|" .. encode(base)
  exec({ "curl", "-sS", "-L", "--max-time", "8", url }, function(out, code)
    if gen ~= reqGen then return end
    local ok, data = pcall(json.decode, tostring(out or ""))
    local value = nil
    if ok and type(data) == "table" and type(data.responseData) == "table" then
      value = data.responseData.translatedText
    end
    if code == 0 and type(value) == "string" and trim(value) ~= "" then
      setResult(value, "")
    else
      T.result = ""
      T.detected = ""
      T.loading = false
      T.error = "Translation unavailable"
    end
  end)
end

local function requestTranslation(text, target, gen)
  local url = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl="
    .. encode(target) .. "&dt=t&q=" .. encode(text)
  exec({ "curl", "-sS", "-L", "--max-time", "8", url }, function(out, code)
    if gen ~= reqGen then return end
    local ok, data = pcall(json.decode, tostring(out or ""))
    if code == 0 and ok and type(data) == "table" and type(data[1]) == "table" then
      local parts = {}
      for _, seg in ipairs(data[1]) do
        if type(seg) == "table" and type(seg[1]) == "string" then
          parts[#parts + 1] = seg[1]
        end
      end
      local result = table.concat(parts)
      if trim(result) ~= "" then
        local detected = type(data[3]) == "string" and data[3] or ""
        setResult(result, detected)
        return
      end
    end
    fallbackTranslate(text, target, gen)
  end)
end

local function stopDebounce()
  if debounce then
    debounce:stop()
    debounce = nil
  end
end

local function schedule(delay)
  reqGen = reqGen + 1
  local gen = reqGen
  stopDebounce()
  local text = trim(T.text)
  if text == "" then
    T.result = ""
    T.detected = ""
    T.loading = false
    T.error = ""
    return
  end
  if #text > 5000 then text = text:sub(1, 5000) end
  T.loading = true
  T.error = ""
  T.result = ""
  local target = T.target
  debounce = timer(delay or 350, function()
    debounce = nil
    if gen ~= reqGen then return end
    requestTranslation(text, target, gen)
  end)
end

function M.open(initial)
  reqGen = reqGen + 1
  stopDebounce()
  T.text = tostring(initial or "")
  T.result = ""
  T.detected = ""
  T.loading = false
  T.error = ""
  if trim(T.text) ~= "" then schedule(0) end
end

function M.clear()
  reqGen = reqGen + 1
  stopDebounce()
  T.loading = false
end

function M.setText(text)
  local nextText = tostring(text or "")
  if T.text == nextText then return end
  T.text = nextText
  schedule(350)
end

function M.cycleTarget()
  local at = 1
  for i, t in ipairs(TARGETS) do
    if t.code == T.target then at = i; break end
  end
  at = (at % #TARGETS) + 1
  T.target = TARGETS[at].code
  schedule(0)
end

function M.copyResult()
  local result = trim(T.result or "")
  if result == "" then return end
  pcall(function() clipboard.copy(result) end)
  Ui.closeMenus()
end

local function keycap(label, c)
  return row {
    h = 20, pad_x = 6, align = "center", justify = "center",
    bg = c.surface, border = Theme.hairline(), border_width = 1, radius = Theme.radius,
    text { label, size = math.max(9, Theme.typeCaption() - 1), font = Theme.fontUi(), color = c.fgSub, lines = 1 },
  }
end

local function hint(label, keys, on_click, c)
  local parts = { gap = 5, align = "center" }
  parts[#parts + 1] = text { label, size = Theme.typeCaption(), font = Theme.fontUi(), color = c.fgSub, lines = 1 }
  for _, k in ipairs(keys) do parts[#parts + 1] = keycap(k, c) end
  local content = row(parts)
  if on_click then
    return button {
      h = 24, pad_x = 4, bg = "transparent", hover_bg = Theme.hot(),
      radius = Theme.radius, cursor = "pointer", on_click = on_click, content,
    }
  end
  return content
end

function M.renderBody(opts)
  opts = opts or {}
  local width = math.max(320, tonumber(opts.width) or 700)
  local height = math.max(240, tonumber(opts.height) or 500)
  local c = Theme.colors()
  local caption = Theme.typeCaption()
  local body = Theme.typeBody()
  local gap = Theme.gap
  local headerH = 34
  local footerH = 26
  local mainH = math.max(160, height - headerH - footerH - gap * 2)

  local target = targetInfo(T.target)
  local detected = langName(T.detected)

  local header = row {
    h = headerH, gap = 8, align = "center",
    button {
      key = "translator-back",
      w = headerH, h = headerH, pad_x = 0, align = "center", justify = "center",
      bg = c.surface, hover_bg = Theme.hot(), border = Theme.hairline(), border_width = 1,
      radius = Theme.radius, cursor = "pointer", animate = Motion.fast,
      on_click = function() if opts.onBack then opts.onBack() else Ui.closeMenus() end end,
      text { "‹", size = 22, font = Theme.fontUi(), color = c.fg, lines = 1 },
    },
    text {
      "Translator", size = Theme.typeTitle() + 1, weight = 600,
      font = Theme.fontUi(), color = c.fg, lines = 1,
    },
    spacer(),
    detected ~= "" and text {
      "from " .. detected, size = caption, font = Theme.fontUi(), color = c.fgSub, lines = 1,
    } or nil,
    button {
      key = "translator-target",
      h = 28, pad_x = 10, align = "center", justify = "center",
      bg = c.surface, hover_bg = Theme.hot(), border = Theme.hairline(), border_width = 1,
      radius = Theme.radius, cursor = "pointer", animate = Motion.fast,
      on_click = function() M.cycleTarget() end,
      text {
        "Auto → " .. target.label, size = caption, font = Theme.fontUi(), color = c.fg, lines = 1,
      },
    },
  }

  local splitW = width
  local leftW = math.max(150, math.floor((splitW - gap) * 0.46))
  local rightW = math.max(150, splitW - leftW - gap)
  local panePad = 12
  local innerH = math.max(80, mainH - panePad * 2 - 26)

  local leftPane = col {
    w = leftW, h = mainH, pad = panePad, gap = 8, align = "stretch",
    bg = c.surface, border = Theme.hairline(), border_width = 1, radius = Theme.radius,
    text {
      "TEXT", size = math.max(9, caption - 1), weight = 600, tracking = 2,
      font = Theme.fontUi(), color = c.fgSub, lines = 1,
    },
    input {
      key = "translator-input",
      text = T.text,
      multiline = true,
      lines = 8,
      h = innerH - 4,
      grow = 1,
      placeholder = "Type text to translate…",
      placeholder_color = c.fgSub,
      focus = true,
      pad_x = 10,
      bg = c.bg,
      border = Theme.hairline(),
      border_width = 1,
      radius = Theme.radius,
      color = c.fg,
      font = Theme.fontUi(),
      size = body + 1,
      selection_color = Theme.alpha(c.accent, 0.35),
      on_change = function(t) M.setText(t) end,
      on_submit = function() M.copyResult() end,
    },
  }

  local rightContent
  if trim(T.text) == "" then
    rightContent = col {
      grow = 1, align = "center", justify = "center", gap = 8,
      text { "Translation appears here", size = body, font = Theme.fontUi(), color = c.fgSub, lines = 1 },
      text { "Type on the left", size = caption, font = Theme.fontUi(), color = c.fgSub, lines = 1 },
    }
  elseif T.loading then
    rightContent = col {
      grow = 1, align = "center", justify = "center", gap = 8,
      spinner { size = 18, color = c.accent },
      text { "Translating…", size = body, font = Theme.fontUi(), color = c.fgSub, lines = 1 },
    }
  elseif T.error ~= "" then
    rightContent = col {
      grow = 1, align = "center", justify = "center", gap = 8,
      text { T.error, size = body, font = Theme.fontUi(), color = c.critical, lines = 2, text_align = "center" },
    }
  else
    rightContent = scroll {
      h = innerH,
      w = rightW - panePad * 2,
      clip = true,
      col {
        gap = 4, align = "stretch",
        text {
          T.result, size = Theme.typeTitle() + 1, font = Theme.fontFor(T.result),
          color = c.fg, lines = 40, w = rightW - panePad * 2,
        },
      },
    }
  end

  local rightPane = col {
    w = rightW, h = mainH, pad = panePad, gap = 8, align = "stretch",
    bg = c.surface, border = Theme.hairline(), border_width = 1, radius = Theme.radius,
    row {
      h = 18, align = "center", gap = 8,
      text {
        "TRANSLATION", size = math.max(9, caption - 1), weight = 600, tracking = 2,
        font = Theme.fontUi(), color = c.fgSub, lines = 1, grow = 1,
      },
      T.result ~= "" and text {
        target.label, size = math.max(9, caption - 1), font = Theme.fontUi(), color = c.accent, lines = 1,
      } or nil,
    },
    rightContent,
  }

  local main = row { h = mainH, gap = gap, align = "start", leftPane, rightPane }

  local footer = row {
    h = footerH, align = "center", gap = 10,
    text {
      T.result ~= "" and "Get the translation with Ctrl+Enter" or "Type on the left and read on the right",
      size = caption, font = Theme.fontUi(), color = c.fgSub,
      lines = 1, elide = true, grow = 1, shrink = 1,
    },
    hint("copy", { "Ctrl", "Enter" }, function() M.copyResult() end, c),
    hint("language", { "Ctrl", "L" }, function() M.cycleTarget() end, c),
  }

  return col {
    w = width, h = height, gap = gap, align = "stretch",
    header,
    main,
    footer,
  }
end

return M
