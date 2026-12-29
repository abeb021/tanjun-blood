-- Map text typed on the Russian ЙЦУКЕН layout back to US key positions.
-- This lets an app search for "storage" work even when the text arrives as
-- "ыещкфпу".
local M = {}

local MAP = {}

local function utf8chars(s)
  local out = {}
  local i = 1
  local len = #s
  while i <= len do
    local b = s:byte(i)
    local n = 1
    if b >= 0xF0 then n = 4
    elseif b >= 0xE0 then n = 3
    elseif b >= 0xC0 then n = 2 end
    if i + n - 1 > len then n = 1 end
    out[#out + 1] = s:sub(i, i + n - 1)
    i = i + n
  end
  return out
end

local function mapAligned(lower, upper, keys)
  local l = utf8chars(lower)
  local u = utf8chars(upper)
  local k = utf8chars(keys)
  for i, ch in ipairs(l) do
    if k[i] then MAP[ch] = k[i] end
  end
  for i, ch in ipairs(u) do
    if k[i] then MAP[ch] = k[i] end
  end
end

-- Russian layout, including punctuation keys.
mapAligned(
  "йцукенгшщзхъфывапролджэячсмитьбюё",
  "ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮЁ",
  "qwertyuiop[]asdfghjkl;'zxcvbnm,.`"
)

function M.toLatin(s)
  s = tostring(s or "")
  local out = {}
  local i = 1
  local len = #s
  while i <= len do
    local b = s:byte(i)
    if b < 128 then
      if b >= 65 and b <= 90 then
        out[#out + 1] = string.char(b + 32)
      else
        out[#out + 1] = string.char(b)
      end
      i = i + 1
    else
      local n = 1
      if b >= 0xF0 then n = 4
      elseif b >= 0xE0 then n = 3
      elseif b >= 0xC0 then n = 2 end
      if i + n - 1 > len then n = 1 end
      local ch = s:sub(i, i + n - 1)
      out[#out + 1] = MAP[ch] or ch
      i = i + n
    end
  end
  return table.concat(out)
end

return M
