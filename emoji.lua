-- Emoji catalog and search adapted from Switchblade (https://github.com/anomalyco/switchblade).
-- MIT License
--
-- Copyright (c) 2026 Anomaly
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in all
-- copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
-- SOFTWARE.
-- Emoji picker: searchable catalog with shortcodes, favorites, recents and skin tones.
local Config = require("config")
local Theme = require("theme")
local Motion = require("motion")
local Ui = require("state")

local M = {}

local stateFile = ((Config.paths and Config.paths.stateDir) or "") .. "/emoji.json"

local SKIN_MODS = { "", "🏻", "🏼", "🏽", "🏾", "🏿" }
local SKIN_LABELS = { "Default", "Light", "Medium-Light", "Medium", "Medium-Dark", "Dark" }
local CATEGORY_NAMES = {
  "Smileys", "Gestures", "Hearts", "Nature", "Food", "Travel", "Objects", "Symbols", "Unicode Symbols",
}

local function trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
end

local function clamp(n, lo, hi)
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

local function readPersisted()
  local favorites, recents, skinTone = {}, {}, 0
  if type(__read) ~= "function" then return favorites, recents, skinTone end
  local ok, raw = pcall(__read, stateFile)
  if not ok or type(raw) ~= "string" or #raw == 0 then return favorites, recents, skinTone end
  local good, data = pcall(json.decode, raw)
  if not good or type(data) ~= "table" then return favorites, recents, skinTone end
  local seen = {}
  if type(data.favorites) == "table" then
    for _, g in ipairs(data.favorites) do
      if type(g) == "string" and g ~= "" and not seen[g] then
        seen[g] = true
        favorites[#favorites + 1] = g
      end
    end
  end
  if type(data.recents) == "table" then
    local rseen = {}
    for _, g in ipairs(data.recents) do
      if type(g) == "string" and g ~= "" and not rseen[g] and #recents < 48 then
        rseen[g] = true
        recents[#recents + 1] = g
      end
    end
  end
  local t = tonumber(data.skinTone)
  if t then skinTone = clamp(math.floor(t), 0, 5) end
  return favorites, recents, skinTone
end

local initialFavorites, initialRecents, initialTone = readPersisted()

local E = state {
  query = "",
  index = 1,
  favorites = initialFavorites,
  recents = initialRecents,
  skinTone = initialTone,
}

-- Keyboard navigation asks the grid to reveal the selected row; hover and favorite edits keep
-- the current scroll position instead of jumping.
local pendingReveal = false

local function savePersisted()
  local favorites, recents = {}, {}
  for _, g in ipairs(E.favorites or {}) do favorites[#favorites + 1] = tostring(g) end
  for _, g in ipairs(E.recents or {}) do recents[#recents + 1] = tostring(g) end
  pcall(file.write, stateFile, json.encode {
    favorites = favorites,
    recents = recents,
    skinTone = clamp(math.floor(tonumber(E.skinTone) or 0), 0, 5),
  } .. "\n")
end

---------------------------------------------------------------- catalog

local catalog, byGlyph
local recentRank = {}

local function rebuildRecentRank()
  recentRank = {}
  for i, g in ipairs(E.recents or {}) do
    if recentRank[g] == nil then recentRank[g] = i end
  end
end
rebuildRecentRank()

local function compact(s)
  return (s:gsub("[ _%-]", ""))
end

local function ensureCatalog()
  if catalog then return end
  local raw = require("emoji_catalog")
  catalog, byGlyph = {}, {}
  for i, row in ipairs(raw) do
    local name = row[2]
    local e = {
      glyph = row[1],
      name = name,
      keywords = row[3] or "",
      vibes = row[4] or "",
      cat = row[5] or 8,
      curated = row[6] == true,
    }
    e.nameLower = name:lower()
    e.nameCompact = compact(e.nameLower)
    e.mono = e.cat == 9
    e.idx = i
    catalog[i] = e
    byGlyph[e.glyph] = e
  end
end

local function isFavorite(glyph)
  for _, g in ipairs(E.favorites or {}) do
    if g == glyph then return true end
  end
  return false
end

---------------------------------------------------------------- unicode + skin tones

local function decodeAt(s, pos)
  local b = s:byte(pos)
  if not b then return nil, 0 end
  if b < 0x80 then return b, 1 end
  if b >= 0xF0 then
    local b2, b3, b4 = s:byte(pos + 1), s:byte(pos + 2), s:byte(pos + 3)
    if not b4 then return b, 1 end
    local cp = (b - 0xF0) * 0x40000 + (b2 - 0x80) * 0x1000 + (b3 - 0x80) * 0x40 + (b4 - 0x80)
    return cp, 4
  end
  if b >= 0xE0 then
    local b2, b3 = s:byte(pos + 1), s:byte(pos + 2)
    if not b3 then return b, 1 end
    local cp = (b - 0xE0) * 0x1000 + (b2 - 0x80) * 0x40 + (b3 - 0x80)
    return cp, 3
  end
  if b >= 0xC0 then
    local b2 = s:byte(pos + 1)
    if not b2 then return b, 1 end
    local cp = (b - 0xC0) * 0x40 + (b2 - 0x80)
    return cp, 2
  end
  return b, 1
end

local function isSkinModifier(c)
  return c >= 0x1F3FB and c <= 0x1F3FF
end

local function isRgiModifierBase(c)
  if c == 0x261D or c == 0x26F9 or (c >= 0x270A and c <= 0x270D) then return true end
  if c == 0x1F385 or (c >= 0x1F3C2 and c <= 0x1F3C4) or c == 0x1F3C7
    or (c >= 0x1F3CA and c <= 0x1F3CC) then return true end
  if c == 0x1F442 or c == 0x1F443 or (c >= 0x1F446 and c <= 0x1F450) then return true end
  if (c >= 0x1F466 and c <= 0x1F469) or (c >= 0x1F46B and c <= 0x1F478) or c == 0x1F47C then return true end
  if (c >= 0x1F481 and c <= 0x1F483) or (c >= 0x1F485 and c <= 0x1F487)
    or c == 0x1F48F or c == 0x1F491 or c == 0x1F4AA then return true end
  if c == 0x1F574 or c == 0x1F575 or c == 0x1F57A or c == 0x1F590 or c == 0x1F595 or c == 0x1F596 then return true end
  if (c >= 0x1F645 and c <= 0x1F647) or (c >= 0x1F64B and c <= 0x1F64F) then return true end
  if c == 0x1F6A3 or (c >= 0x1F6B4 and c <= 0x1F6B6) or c == 0x1F6C0 or c == 0x1F6CC then return true end
  if c == 0x1F90C or c == 0x1F90F or (c >= 0x1F918 and c <= 0x1F91F) or c == 0x1F926 then return true end
  if (c >= 0x1F930 and c <= 0x1F939) or (c >= 0x1F93C and c <= 0x1F93E) or c == 0x1F977 then return true end
  if c == 0x1F9B5 or c == 0x1F9B6 or c == 0x1F9B8 or c == 0x1F9B9 or c == 0x1F9BB then return true end
  if (c >= 0x1F9CD and c <= 0x1F9CF) or (c >= 0x1F9D1 and c <= 0x1F9DD) then return true end
  if (c >= 0x1FAC3 and c <= 0x1FAC5) or (c >= 0x1FAF0 and c <= 0x1FAF8) then return true end
  return false
end

local function applyCoupleTone(glyph, mod)
  if glyph == "🧑‍🤝‍🧑" then return "🧑" .. mod .. "‍🤝‍🧑" .. mod end
  if glyph == "👨‍❤️‍👨" then return "👨" .. mod .. "‍❤️‍👨" .. mod end
  if glyph == "👩‍❤️‍👨" then return "👩" .. mod .. "‍❤️‍👨" .. mod end
  if glyph == "👩‍❤️‍👩" then return "👩" .. mod .. "‍❤️‍👩" .. mod end
  if glyph == "👨‍❤️‍💋‍👨" then return "👨" .. mod .. "‍❤️‍💋‍👨" .. mod end
  if glyph == "👩‍❤️‍💋‍👨" then return "👩" .. mod .. "‍❤️‍💋‍👨" .. mod end
  if glyph == "👩‍❤️‍💋‍👩" then return "👩" .. mod .. "‍❤️‍💋‍👩" .. mod end
  return nil
end

local function applySkinTone(glyph, tone)
  local mod = SKIN_MODS[clamp(math.floor(tonumber(tone) or 0), 0, 5) + 1]
  if mod == "" or glyph == "" then return glyph end
  local c0, n0 = decodeAt(glyph, 1)
  if not c0 or not isRgiModifierBase(c0) then return glyph end
  local couple = applyCoupleTone(glyph, mod)
  if couple then return couple end
  local i = 1 + n0
  local restStart = i
  local joined = false
  while i <= #glyph do
    local c, n = decodeAt(glyph, i)
    if not c or n <= 0 then return glyph end
    if isSkinModifier(c) or isRgiModifierBase(c) or c == 0x1F46A then return glyph end
    if c == 0x200D then
      if joined then return glyph end
      joined = true
    elseif joined then
      joined = false
    elseif c == 0xFE0F then
      if i == 1 + n0 then restStart = i + n end
    else
      return glyph
    end
    i = i + n
  end
  if joined then return glyph end
  return glyph:sub(1, n0) .. mod .. glyph:sub(restStart)
end

local function baseGlyph(glyph)
  local out = {}
  local i = 1
  while i <= #glyph do
    local c, n = decodeAt(glyph, i)
    if not c or n <= 0 then break end
    if c ~= 0xFE0F and not isSkinModifier(c) then
      out[#out + 1] = glyph:sub(i, i + n - 1)
    end
    i = i + n
  end
  return table.concat(out)
end

local function entryGlyph(e, tone)
  if e.mono then return e.glyph end
  return applySkinTone(e.glyph, tone)
end

---------------------------------------------------------------- search

local SCORE_NAME_EXACT = 10000
local SCORE_NAME_PREFIX = 6000
local SCORE_FLAG_CODE = 5000
local SCORE_NAME_WORD = 4000
local SCORE_NAME_SUB = 2400
local SCORE_FULL_NAME_BONUS = 2000
local SCORE_KW_EXACT = 1800
local SCORE_KW_PREFIX = 1400
local SCORE_KW_SUB = 800
local SCORE_VIBE_EXACT = 440
local SCORE_VIBE_PREFIX = 300
local SCORE_FUZZY = 700
local SCORE_FUZZY_FLOOR = 60
local SCORE_TYPO = 480
local CURATED_BONUS = 350

local function hasNonAscii(s)
  for i = 1, #s do
    if s:byte(i) >= 0x80 then return true end
  end
  return false
end

local function isSpaceByte(b)
  return b == 32 or (b >= 9 and b <= 13)
end

local function isWordSep(b)
  return b == 32 or b == 45
end

local function isQuerySepAt(s, i)
  local b = s:byte(i)
  if not b then return false end
  if isSpaceByte(b) or b == 95 then return true end
  if b == 45 then
    local n = #s
    if i < n then
      local nb = s:byte(i + 1)
      if nb >= 48 and nb <= 57 and (i == 1 or isQuerySepAt(s, i - 1)) then return false end
    end
    if (i > 1 and s:byte(i - 1) == 45) or (i < n and s:byte(i + 1) == 45) then
      local lo = i
      while lo > 1 and s:byte(lo - 1) == 45 do lo = lo - 1 end
      local hi = i + 1
      while hi <= n and s:byte(hi) == 45 do hi = hi + 1 end
      local leftOk = lo == 1 or isSpaceByte(s:byte(lo - 1))
      local rightOk = hi > n or isSpaceByte(s:byte(hi))
      if leftOk and rightOk then return false end
    end
    return true
  end
  return false
end

local function hasQuerySep(s)
  for i = 1, #s do
    if isQuerySepAt(s, i) then return true end
  end
  return false
end

local function splitTerms(s)
  local out, start = {}, 1
  for i = 1, #s + 1 do
    if i == #s + 1 or isQuerySepAt(s, i) then
      if i > start then out[#out + 1] = s:sub(start, i - 1) end
      start = i + 1
    end
  end
  return out
end

local function normalizeQuery(q)
  local low = trim(q):lower()
  if low:sub(1, 1) == ":" then
    local e = #low
    if #low > 1 and low:sub(-1) == ":" then e = #low - 1 end
    if e < 2 then return "" end
    low = low:sub(2, e)
  end
  return low
end

local function scoreName(name, term)
  if term == "" or #term > #name then return 0 end
  if name == term then return SCORE_NAME_EXACT end
  local pos = name:find(term, 1, true)
  if not pos then return 0 end
  if pos == 1 then return SCORE_NAME_PREFIX - math.min(#name, 200) end
  local wordPos = nil
  local cur = pos
  while cur do
    if cur > 1 and isWordSep(name:byte(cur - 1)) then wordPos = cur; break end
    cur = name:find(term, cur + 1, true)
  end
  if wordPos then
    return SCORE_NAME_WORD - math.min((wordPos - 1) * 4, 200)
  end
  return SCORE_NAME_SUB - math.min((pos - 1) * 4, 200)
end

local function scoreKeywords(keywords, term)
  if term == "" or #term > #keywords then return 0 end
  local cur = keywords:find(term, 1, true)
  if not cur then return 0 end
  local best = SCORE_KW_SUB
  while cur do
    local atStart = cur == 1 or keywords:byte(cur - 1) == 32
    local after = cur + #term
    local endWord = after > #keywords or keywords:byte(after) == 32
    if atStart and endWord then return SCORE_KW_EXACT end
    if atStart and SCORE_KW_PREFIX > best then best = SCORE_KW_PREFIX end
    cur = keywords:find(term, cur + 1, true)
  end
  return best
end

local function scoreVibes(vibes, term)
  if vibes == "" then return 0 end
  local sc = scoreKeywords(vibes, term)
  if sc == SCORE_KW_EXACT then return SCORE_VIBE_EXACT end
  if sc == SCORE_KW_PREFIX and #term >= 3 then return SCORE_VIBE_PREFIX end
  return 0
end

local function flagCode(glyph)
  local c0, n0 = decodeAt(glyph, 1)
  if not c0 or not n0 or n0 ~= 4 then return nil end
  local c1, n1 = decodeAt(glyph, 1 + n0)
  if not c1 or n1 ~= 4 then return nil end
  if c0 < 0x1F1E6 or c0 > 0x1F1FF or c1 < 0x1F1E6 or c1 > 0x1F1FF then return nil end
  local a = string.char(97 + (c0 - 0x1F1E6))
  local b = string.char(97 + (c1 - 0x1F1E6))
  return a, b
end

local function matchesFlagCode(glyph, term)
  if #term ~= 2 then return false end
  local a, b = flagCode(glyph)
  if not a then return false end
  if term:byte(1) == a:byte(1) and term:byte(2) == b:byte(1) then return true end
  return a == "g" and b == "b" and term == "uk"
end

local function scoreTerm(e, term)
  if e.glyph == term then return SCORE_NAME_EXACT end
  if hasNonAscii(term) and baseGlyph(e.glyph) == baseGlyph(term) then
    return SCORE_NAME_EXACT - 1
  end
  if matchesFlagCode(e.glyph, term) then return SCORE_FLAG_CODE end
  local ns = scoreName(e.nameLower, term)
  if ns > 0 then return ns end
  local ks = scoreKeywords(e.keywords, term)
  if ks > 0 then return ks end
  return scoreVibes(e.vibes, term)
end

local function subseqSpan(low, off, len, needle)
  local nl = #needle
  if nl < 3 or nl > 32 or nl > len then return 0 end
  local ti, si, first, last = 1, 0, nil, nil
  while si < len and ti <= nl do
    if low:byte(off + si) == needle:byte(ti) then
      if ti == 1 then first = si end
      last = si
      ti = ti + 1
    end
    si = si + 1
  end
  if ti <= nl then return 0 end
  local startPen = math.min(first * 4, 180)
  local spanPen = math.min((last - first) * 6, 240)
  local lenPen = math.min((len - nl) * 2, 60)
  return math.max(SCORE_FUZZY - startPen - spanPen - lenPen, SCORE_FUZZY_FLOOR)
end

local function subseqWords(low, needle)
  local best, i, n = 0, 1, #low
  while i <= n do
    while i <= n and low:byte(i) == 32 do i = i + 1 end
    local st = i
    while i <= n and low:byte(i) ~= 32 do i = i + 1 end
    if i > st then
      local sc = subseqSpan(low, st - 1, i - st, needle)
      if sc > best then best = sc end
    end
  end
  return best
end

local function osaDistLe1(a, b)
  local la, lb = #a, #b
  if math.abs(la - lb) > 1 then return false end
  if la == lb then
    local first, second = nil, nil
    for i = 1, la do
      if a:byte(i) ~= b:byte(i) then
        if not first then first = i
        elseif not second then second = i
        else return false end
      end
    end
    if not first then return true end
    if not second then return true end
    return second == first + 1 and a:byte(first) == b:byte(second) and a:byte(second) == b:byte(first)
  end
  local short, long = a, b
  if la > lb then short, long = b, a end
  local i, j, skipped = 1, 1, false
  while i <= #short and j <= #long do
    if short:byte(i) == long:byte(j) then
      i = i + 1
      j = j + 1
    else
      if skipped then return false end
      skipped = true
      j = j + 1
    end
  end
  return true
end

local function typoTokens(low, term)
  local tl = #term
  local i, n, best = 1, #low, 0
  while i <= n and best == 0 do
    while i <= n and low:byte(i) == 32 do i = i + 1 end
    local st = i
    while i <= n and low:byte(i) ~= 32 do i = i + 1 end
    local wl = i - st
    if wl >= 4 and wl <= 24 and wl + 1 >= tl and tl + 1 >= wl then
      if osaDistLe1(term, low:sub(st, i - 1)) then
        best = SCORE_TYPO - math.min((st - 1) * 2, 100)
      end
    end
  end
  return best
end

local function typoScore(e, term)
  local tl = #term
  if tl < 4 or tl > 24 then return 0 end
  local a = typoTokens(e.nameLower, term)
  local b = typoTokens(e.keywords, term)
  local cl = #e.nameCompact
  local c = 0
  if cl >= 4 and cl <= 24 and cl + 1 >= tl and tl + 1 >= cl then
    if osaDistLe1(term, e.nameCompact) then c = SCORE_TYPO end
  end
  return math.max(a, b, c)
end

local function fuzzyScore(e, term, charOk, typoOk)
  if charOk then
    local a = subseqWords(e.nameLower, term)
    local b = subseqWords(e.keywords, term)
    local kw = b > 24 and b - 24 or 0
    local seq = math.max(a, kw)
    if seq > 0 then return seq end
  end
  if typoOk then return typoScore(e, term) end
  return 0
end

local function nameMatchesTerms(name, terms)
  local n, pos = #name, 1
  for _, term in ipairs(terms) do
    while pos <= n and isQuerySepAt(name, pos) do pos = pos + 1 end
    if name:sub(pos, pos + #term - 1) ~= term then return false end
    pos = pos + #term
  end
  while pos <= n and isQuerySepAt(name, pos) do pos = pos + 1 end
  return pos > n
end

local function recentBoost(glyph)
  local rank = recentRank[glyph]
  if not rank then return 0 end
  return math.max(0, 150 - (rank - 1) * 3)
end

local function rankEmpty(includeFavorites)
  local hits, seen = {}, {}
  local favCount = 0
  if includeFavorites then
    for _, g in ipairs(E.favorites or {}) do
      local e = byGlyph[g]
      if e and not seen[g] then
        hits[#hits + 1] = e
        seen[g] = true
        favCount = favCount + 1
      end
    end
  end
  for _, g in ipairs(E.recents or {}) do
    local e = byGlyph[g]
    if e and not seen[g] then
      hits[#hits + 1] = e
      seen[g] = true
    end
  end
  for _, e in ipairs(catalog) do
    if not seen[e.glyph] then
      hits[#hits + 1] = e
      seen[e.glyph] = true
    end
  end
  return hits, favCount
end

local function sortHits(entries, scores, limit)
  local order = {}
  for i = 1, #entries do order[i] = i end
  table.sort(order, function(a, b)
    if scores[a] ~= scores[b] then return scores[a] > scores[b] end
    return entries[a].idx < entries[b].idx
  end)
  local hits = {}
  local n = math.min(#order, limit or #order)
  for i = 1, n do hits[i] = entries[order[i]] end
  return hits
end

local function searchHits(raw)
  local qtrim = trim(raw)
  local low = qtrim:lower()
  if qtrim == "" then return rankEmpty(true) end
  local clean = normalizeQuery(raw)
  if clean == "" then
    local hits = rankEmpty(false)
    local limited = {}
    for i = 1, math.min(#hits, 200) do limited[i] = hits[i] end
    return limited, 0
  end
  if hasQuerySep(clean) then
    local terms = splitTerms(clean)
    if #terms == 0 then return {}, 0 end
    if #terms == 1 then clean = terms[1] end
    if #terms > 1 then
      local entries, scores = {}, {}
      for i, e in ipairs(catalog) do
        local total = 0
        local matched = true
        for _, term in ipairs(terms) do
          local sc = scoreTerm(e, term)
          if sc == 0 then matched = false; break end
          total = total + sc
        end
        if matched then
          if nameMatchesTerms(e.nameLower, terms) then total = total + SCORE_FULL_NAME_BONUS end
          if e.curated then total = total + CURATED_BONUS end
          total = total + recentBoost(e.glyph)
          entries[#entries + 1] = e
          scores[#scores + 1] = total
        end
      end
      return sortHits(entries, scores, 200), 0
    end
  end
  local term = clean
  local entries, scores = {}, {}
  local nonAscii = hasNonAscii(term)
  local termBase = nonAscii and baseGlyph(term) or ""
  local glyphOnly = #term <= 1 or nonAscii
  for _, e in ipairs(catalog) do
    local glyphScore = 0
    if glyphOnly then
      if e.glyph == term then glyphScore = SCORE_NAME_EXACT
      elseif nonAscii and baseGlyph(e.glyph) == termBase then glyphScore = SCORE_NAME_EXACT - 1
      end
    end
    local strict = 0
    if glyphScore > 0 then
      strict = glyphScore
    elseif e.nameCompact == term then
      strict = SCORE_NAME_EXACT
    elseif matchesFlagCode(e.glyph, term) then
      strict = SCORE_FLAG_CODE
    else
      local sc = scoreName(e.nameLower, term)
      if sc > 0 then strict = sc
      else
        local kw = scoreKeywords(e.keywords, term)
        if kw > 0 then strict = kw
        else
          local vb = scoreVibes(e.vibes, term)
          if vb > 0 then strict = vb
          elseif e.nameCompact:sub(1, #term) == term then
            strict = SCORE_NAME_PREFIX - math.min(#e.nameLower, 200)
          end
        end
      end
    end
    if strict > 0 then
      local sc = strict + (e.curated and CURATED_BONUS or 0) + recentBoost(e.glyph)
      entries[#entries + 1] = e
      scores[#scores + 1] = sc
    end
  end
  if #entries == 0 and #term >= 3 and #term <= 32 then
    local canTypo = #term >= 4 and #term <= 24
    local qbytes = {}
    for i = 1, #term do qbytes[term:byte(i)] = true end
    for _, e in ipairs(catalog) do
      local allChars = true
      local missing = 0
      for b in pairs(qbytes) do
        local found = e.nameLower:find(string.char(b), 1, true) or e.keywords:find(string.char(b), 1, true)
        if not found then
          missing = missing + 1
          if missing > 1 then allChars = false; break end
        end
      end
      if allChars or (canTypo and missing <= 1) then
        local charOk = missing == 0
        local typoOk = canTypo and missing <= 1
        local baseScore = fuzzyScore(e, term, charOk, typoOk)
        if baseScore > 0 then
          local sc = baseScore + (e.curated and CURATED_BONUS or 0) + recentBoost(e.glyph)
          entries[#entries + 1] = e
          scores[#scores + 1] = sc
        end
      end
    end
  end
  return sortHits(entries, scores, 200), 0
end

local cache = { query = nil, version = -1, hits = {}, favCount = 0 }
local version = 0

local function results()
  ensureCatalog()
  local q = tostring(E.query or "")
  if cache.query == q and cache.version == version then
    return cache.hits, cache.favCount
  end
  local hits, favCount = searchHits(q)
  cache.query, cache.version, cache.hits, cache.favCount = q, version, hits, favCount or 0
  return cache.hits, cache.favCount
end

local function selectedEntry()
  local hits = results()
  if #hits == 0 then return nil end
  local idx = clamp(tonumber(E.index) or 1, 1, #hits)
  return hits[idx], idx, hits
end

---------------------------------------------------------------- public actions

function M.open()
  ensureCatalog()
  E.query = ""
  E.index = 1
end

function M.clear()
  E.query = ""
  E.index = 1
end

function M.setQuery(q)
  local nextQ = tostring(q or "")
  if E.query == nextQ then return end
  E.query = nextQ
  E.index = 1
  pendingReveal = true
end

function M.appendText(text)
  local s = tostring(text or ""):gsub("[%z\1-\31\127]", "")
  if s == "" then return end
  local q = tostring(E.query or "")
  if #q >= 200 then return end
  if #q + #s > 200 then s = s:sub(1, 200 - #q) end
  M.setQuery(q .. s)
end

function M.backspace(clearAll)
  local q = tostring(E.query or "")
  if q == "" then return end
  if clearAll then M.setQuery("") return end
  local i = #q
  while i > 1 do
    local b = q:byte(i)
    if not b or b < 0x80 or b > 0xBF then break end
    i = i - 1
  end
  M.setQuery(q:sub(1, i - 1))
end

function M.backspaceWord()
  local q = tostring(E.query or "")
  if q == "" then return end
  local i = #q
  while i > 0 and q:byte(i) == 32 do i = i - 1 end
  while i > 0 and q:byte(i) ~= 32 do i = i - 1 end
  M.setQuery(q:sub(1, i))
end

function M.clearQuery()
  if tostring(E.query or "") ~= "" then M.setQuery("") end
end

function M.cycleTone(dir)
  local n = tonumber(E.skinTone) or 0
  n = (n + (dir or 1)) % 6
  if n < 0 then n = n + 6 end
  E.skinTone = n
  savePersisted()
end

function M.toggleFavorite()
  local e = selectedEntry()
  if not e then return end
  local glyph = e.glyph
  local nextFav = {}
  local removed = false
  for _, g in ipairs(E.favorites or {}) do
    if g == glyph then removed = true else nextFav[#nextFav + 1] = g end
  end
  if not removed then nextFav[#nextFav + 1] = glyph end
  local hitsBefore = results()
  local oldIndex = clamp(tonumber(E.index) or 1, 1, math.max(#hitsBefore, 1))
  E.favorites = nextFav
  version = version + 1
  savePersisted()
  local hits = results()
  pendingReveal = false
  if #hits > 0 then E.index = clamp(oldIndex, 1, #hits) end
end

local function recordRecent(glyph)
  if not glyph or glyph == "" then return end
  local nextList = { glyph }
  for _, g in ipairs(E.recents or {}) do
    if g ~= glyph and #nextList < 48 then nextList[#nextList + 1] = g end
  end
  E.recents = nextList
  rebuildRecentRank()
  version = version + 1
  savePersisted()
end

function M.activate()
  local e = selectedEntry()
  if not e then return end
  local tone = tonumber(E.skinTone) or 0
  local glyph = entryGlyph(e, tone)
  recordRecent(e.glyph)
  if glyph ~= "" then pcall(function() clipboard.copy(glyph) end) end
  Ui.closeMenus()
end

function M.select(pos)
  local hits = results()
  if #hits == 0 then return end
  pendingReveal = false
  E.index = clamp(tonumber(pos) or 1, 1, #hits)
end

function M.clickTile(pos)
  M.select(pos)
  M.activate()
end

function M.pinTile(pos)
  M.select(pos)
  M.toggleFavorite()
end

local lastCols = 12
local lastPageRows = 4

local function isSectioned(hits, favCount)
  return #hits > 0 and trim(E.query) == "" and favCount > 0
end

local function posToRowCol(pos, cols, favCount, sectioned)
  if sectioned and pos > favCount then
    local favRows = math.ceil(favCount / cols)
    local rel = pos - favCount - 1
    return favRows + math.floor(rel / cols), rel % cols
  end
  local rel = pos - 1
  return math.floor(rel / cols), rel % cols
end

local function totalRowsFor(count, cols, favCount, sectioned)
  if sectioned then
    local favRows = math.ceil(favCount / cols)
    local rest = count - favCount
    return favRows + (rest > 0 and math.ceil(rest / cols) or 0)
  end
  return math.ceil(count / cols)
end

local function rowColToPos(row, col, count, cols, favCount, sectioned)
  if sectioned then
    local favRows = math.ceil(favCount / cols)
    local startPos, endPos
    if row < favRows then
      startPos = row * cols + 1
      endPos = math.min((row + 1) * cols, favCount)
    else
      local relRow = row - favRows
      startPos = favCount + relRow * cols + 1
      endPos = math.min(favCount + (relRow + 1) * cols, count)
    end
    if startPos > count or startPos > endPos then return nil end
    return math.min(startPos + col, endPos)
  end
  local startPos = row * cols + 1
  if startPos > count then return nil end
  local endPos = math.min((row + 1) * cols, count)
  return math.min(startPos + col, endPos)
end

function M.moveHorizontal(dx)
  local hits, favCount = results()
  local n = #hits
  if n == 0 then return end
  local idx = clamp(tonumber(E.index) or 1, 1, n)
  local nextIdx = clamp(idx + (dx or 0), 1, n)
  if nextIdx ~= idx then pendingReveal = true end
  E.index = nextIdx
end

function M.moveVertical(delta)
  local hits, favCount = results()
  local n = #hits
  if n == 0 or (delta or 0) == 0 then return end
  local idx = clamp(tonumber(E.index) or 1, 1, n)
  local cols = math.max(1, lastCols or 12)
  local sectioned = isSectioned(hits, favCount or 0)
  local row, col = posToRowCol(idx, cols, favCount or 0, sectioned)
  local total = totalRowsFor(n, cols, favCount or 0, sectioned)
  local nr = clamp(row + delta, 0, total - 1)
  local np = rowColToPos(nr, col, n, cols, favCount or 0, sectioned)
  if np and np ~= idx then
    pendingReveal = true
    E.index = np
  end
end

function M.movePage(dir)
  M.moveVertical((dir or 1) * math.max(1, lastPageRows or 4))
end

function M.moveToEdge(dir)
  local hits = results()
  local n = #hits
  if n == 0 then return end
  local idx = (dir or 1) > 0 and n or 1
  if idx ~= clamp(tonumber(E.index) or 1, 1, n) then
    pendingReveal = true
    E.index = idx
  end
end

---------------------------------------------------------------- rendering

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

local TILE_ROW_H = 50
local HEADER_ROW_H = 24
local TILE_GAP = 4
local GRID_RESERVE = 12

local function itemHeight(item)
  if item.kind == "header" then return HEADER_ROW_H end
  return TILE_ROW_H
end

-- Virtualized grid with a draggable scrollbar: like the built-in list, but it also tracks
-- the scroll offset so the thumb stays visible while the pointer wheel, drag or selection moves.
local emojiGrid = component(function(p)
  local m = remember(function()
    return {
      first = 0,
      moved = state { n = 0 },
      scroll = state { y = 0 },
      drag = { active = false, startY = 0, startScroll = 0 },
    }
  end)
  local _ = m.moved.n
  local scrollY = tonumber(m.scroll.y) or 0
  local n, gap, tall = #p.items, p.gap or 0, p.row
  local top, least = { 0 }, nil
  for i = 1, n do
    local h = type(tall) == "function" and tall(p.items[i], i) or tall
    top[i + 1] = top[i] + h + gap
    if not least or h < least then least = h end
  end
  local contentH = math.max((top[n + 1] or 0) - gap, 0)
  local step = (least or 1) + gap
  local viewH = math.min(p.h, contentH)
  local maxScroll = math.max(contentH - p.h, 0)
  local reveal = p.selected and top[p.selected + 1] and { top[p.selected], top[p.selected + 1] - top[p.selected] - gap } or nil
  local at = reveal and reveal[1]
  local from = m.first
  if p.reveal and at and at ~= m.at then
    from = math.min(math.max(from, at + reveal[2] - p.h), at)
    from = math.max(0, math.min(from, maxScroll))
    m.seek = from
    if math.abs(from - scrollY) > 0.01 then
      m.scroll.y = from
      m.moved.n = m.moved.n + 1
    end
  end
  from = math.max(0, math.min(from, maxScroll))
  m.at = at
  m.first = math.floor(from / step) * step
  local out = {
    h = viewH, w = p.w, grow = p.grow, scroll_step = step,
    on_scroll = function(y)
      local v = math.max(0, math.min(tonumber(y) or 0, maxScroll))
      m.first = math.floor(v / step) * step
      m.scroll.y = v
      m.moved.n = m.moved.n + 1
    end,
    reveal = m.seek and { m.seek, p.h } or nil,
  }
  local first = 1
  while first < n and top[first + 1] <= from do first = first + 1 end
  out[#out + 1] = { t = "row", h = top[first] or 0 }
  local last = first
  for i = first, n do
    if top[i] > from + p.h + step then break end
    local item = p.items[i]
    out[#out + 1] = {
      t = "col",
      key = type(item) == "table" and (item.key or item.id) or i,
      h = top[i + 1] - top[i] - (i == n and gap or 0),
      pad_bottom = i < n and gap or 0,
      p.render(item, i),
    }
    last = i
  end
  if last < n then out[#out + 1] = { t = "row", h = contentH - top[last + 1] } end
  local scrollNode = scroll(out)
  if contentH <= p.h + 0.5 or viewH <= 0 then return scrollNode end

  local trackH = math.max(8, viewH - 8)
  local thumbH = math.max(24, math.floor(trackH * p.h / contentH))
  local maxThumbY = math.max(0, trackH - thumbH)
  local barY = math.max(0, math.min(tonumber(m.scroll.y) or 0, maxScroll))
  local thumbY = maxThumbY > 0 and math.floor((barY / math.max(maxScroll, 1)) * maxThumbY) or 0
  local drag = m.drag
  local function setScroll(y)
    local v = math.max(0, math.min(y, maxScroll))
    if math.abs(v - (tonumber(m.scroll.y) or 0)) > 0.01 then
      m.scroll.y = v
      m.first = math.floor(v / step) * step
      m.seek = v
      m.moved.n = m.moved.n + 1
    end
  end
  local function trackPoint(yNorm)
    return math.max(0, math.min((tonumber(yNorm) or 0) * viewH - 4, trackH))
  end
  local function onBarDrag(x, y, stage)
    local yn = tonumber(y) or 0
    if stage == "start" then
      local current = math.max(0, math.min(tonumber(m.scroll.y) or 0, maxScroll))
      local pt = trackPoint(yn)
      if not (pt >= thumbY and pt <= thumbY + thumbH) and maxThumbY > 0 then
        local targetThumb = math.max(0, math.min(pt - thumbH / 2, maxThumbY))
        current = (targetThumb / maxThumbY) * maxScroll
        setScroll(current)
      end
      drag.active = true
      drag.startY = yn
      drag.startScroll = current
    elseif drag.active and stage == "move" then
      if maxThumbY > 0 then
        local dy = (yn - drag.startY) * viewH
        setScroll(drag.startScroll + dy * (maxScroll / maxThumbY))
      end
    elseif stage == "end" then
      drag.active = false
    end
  end
  local function onBarWheel(steps)
    setScroll((tonumber(m.scroll.y) or 0) + (tonumber(steps) or 0) * 60)
  end
  return stack {
    w = p.w,
    h = viewH,
    align = "start",
    justify = "start",
    scrollNode,
    stack {
      key = "emoji-scrollbar",
      x = p.w - GRID_RESERVE,
      y = 0,
      w = GRID_RESERVE,
      h = viewH,
      align = "start",
      justify = "start",
      bg = "transparent",
      cursor = "grab",
      on_drag = onBarDrag,
      on_wheel = onBarWheel,
      row {
        x = GRID_RESERVE - 4,
        y = 4,
        w = 4,
        h = trackH,
        radius = 2,
        bg = Theme.alpha(Theme.colors().fg, 0.10),
      },
      row {
        x = GRID_RESERVE - 4,
        y = 4 + thumbY,
        w = 4,
        h = thumbH,
        radius = 2,
        bg = Theme.alpha(Theme.colors().fg, 0.42),
      },
    },
  }
end)

local function buildItems(hits, favCount, cols, sectioned)
  local items = {}
  local function addTiles(fromPos, toPos)
    local i = fromPos
    while i <= toPos do
      local last = math.min(toPos, i + cols - 1)
      local tiles = {}
      for j = i, last do
        tiles[#tiles + 1] = { entry = hits[j], pos = j }
      end
      items[#items + 1] = { kind = "tiles", key = "row:" .. i .. ":" .. last, tiles = tiles, firstPos = i, lastPos = last }
      i = last + 1
    end
  end
  if sectioned and favCount > 0 then
    items[#items + 1] = { kind = "header", key = "header:favorites", title = "Favorites" }
    addTiles(1, favCount)
    if favCount < #hits then
      items[#items + 1] = { kind = "header", key = "header:all", title = "All" }
      addTiles(favCount + 1, #hits)
    end
  else
    addTiles(1, #hits)
  end
  return items
end

function M.renderBody(opts)
  opts = opts or {}
  local width = math.max(280, tonumber(opts.width) or 720)
  local height = math.max(200, tonumber(opts.height) or 500)
  local c = Theme.colors()
  local caption = Theme.typeCaption()
  local body = Theme.typeBody()
  local gap = Theme.gap
  local headerH = 34
  local footerH = 26
  local mainH = math.max(120, height - headerH - footerH - gap * 2)
  local tone = clamp(math.floor(tonumber(E.skinTone) or 0), 0, 5)
  local qtext = tostring(E.query or "")
  local _favorites = E.favorites
  local _recents = E.recents

  local hits, favCount = results()
  local n = #hits
  local idx = n > 0 and clamp(tonumber(E.index) or 1, 1, n) or 0
  local selected = idx > 0 and hits[idx] or nil

  local header = row {
    h = headerH, gap = 8, align = "center",
    button {
      key = "emoji-back",
      w = headerH, h = headerH, pad_x = 0, align = "center", justify = "center",
      bg = c.surface, hover_bg = Theme.hot(), border = Theme.hairline(), border_width = 1,
      radius = Theme.radius, cursor = "pointer", animate = Motion.fast,
      on_click = function() if opts.onBack then opts.onBack() else Ui.closeMenus() end end,
      text { "‹", size = 22, font = Theme.fontUi(), color = c.fg, lines = 1 },
    },
    row {
      key = "emoji-input",
      h = headerH,
      grow = 1,
      shrink = 1,
      pad_x = 11,
      gap = 0,
      align = "center",
      bg = c.surface,
      border = c.accent,
      border_width = 1,
      radius = Theme.radius,
      cursor = "text",
      clip = true,
      text {
        qtext ~= "" and (qtext .. "▏") or "Search emoji  ·  :shortcode: or name",
        size = body,
        font = Theme.fontUi(),
        color = qtext ~= "" and c.fg or c.fgSub,
        lines = 1,
        elide = true,
        grow = 1,
        shrink = 1,
      },
    },
    button {
      key = "emoji-tone",
      h = 30, pad_x = 10, align = "center", justify = "center",
      bg = c.surface, hover_bg = Theme.hot(), border = Theme.hairline(), border_width = 1,
      radius = Theme.radius, cursor = "pointer", animate = Motion.fast,
      on_click = function() M.cycleTone(1) end,
      text {
        "Skin: " .. (SKIN_LABELS[tone + 1] or "Default"),
        size = caption, font = Theme.fontUi(), color = c.fg, lines = 1,
      },
    },
  }

  local mainNode
  if n == 0 then
    mainNode = col {
      w = width, h = mainH, align = "center", justify = "center", gap = 8,
      text { "No matching emoji", size = body + 1, font = Theme.fontUi(), color = c.fg, lines = 1 },
      text {
        "Try another keyword or :shortcode:", size = caption, font = Theme.fontUi(),
        color = c.fgSub, lines = 1, text_align = "center",
      },
    }
  else
    local gridW = math.max(120, width - GRID_RESERVE)
    local cols = math.max(8, math.min(14, math.floor((gridW + TILE_GAP) / 52)))
    local tileW = math.max(36, math.floor((gridW - TILE_GAP * (cols - 1)) / cols))
    local sectioned = trim(E.query) == "" and favCount > 0
    local items = buildItems(hits, favCount, cols, sectioned)
    lastCols = cols
    lastPageRows = math.max(1, math.floor(mainH / TILE_ROW_H) - 1)
    local selectedItem = 1
    for i, item in ipairs(items) do
      if item.kind == "tiles" and idx >= item.firstPos and idx <= item.lastPos then
        selectedItem = i
        break
      end
    end
    local revealSelection = pendingReveal
    pendingReveal = false
    mainNode = col {
      w = width, h = mainH, align = "stretch",
      emojiGrid {
        items = items,
        reveal = revealSelection,
        row = function(item) return itemHeight(item) end,
        h = mainH,
        w = width,
        gap = 0,
        selected = selectedItem,
        render = function(item)
          if item.kind == "header" then
            return row {
              h = HEADER_ROW_H,
              pad_x = 6,
              align = "center",
              text {
                item.title,
                size = math.max(9, caption - 1), weight = 600, tracking = 2,
                font = Theme.fontUi(), color = c.fgSub, lines = 1,
              },
            }
          end
          local tiles = item.tiles
          local tileRow = row { h = TILE_ROW_H, gap = TILE_GAP, align = "center", pad_x = 0, w = gridW }
          for _, tile in ipairs(tiles) do
            local e = tile.entry
            local isSel = tile.pos == idx
            local glyph = entryGlyph(e, tone)
            tileRow[#tileRow + 1] = button {
              key = "emoji-tile:" .. tostring(tile.pos),
              w = tileW,
              h = TILE_ROW_H - 6,
              pad_x = 0,
              align = "center",
              justify = "center",
              bg = isSel and c.surfaceHover or nil,
              hover_bg = c.surfaceHover,
              border = isSel and Theme.hairline() or nil,
              border_width = isSel and 1 or 0,
              radius = Theme.radius,
              cursor = "pointer",
              animate = Motion.fast,
              on_click = function() M.clickTile(tile.pos) end,
              on_right_click = function() M.pinTile(tile.pos) end,
              on_hover = function(inside) if inside then M.select(tile.pos) end end,
              text {
                glyph,
                size = 23,
                font = Theme.fontUi(),
                color = c.fg,
                lines = 1,
                text_align = "center",
              },
            }
          end
          return tileRow
        end,
      },
    }
  end

  local footerItems = {
    gap = 8,
    align = "center",
    h = footerH,
  }
  local label
  if selected then
    local cat = CATEGORY_NAMES[selected.cat] or "Emoji"
    label = selected.name .. "  ·  " .. cat
  elseif n == 0 then
    label = "No matching emoji"
  else
    label = "Emoji"
  end
  footerItems[#footerItems + 1] = text {
    label,
    size = caption, font = Theme.fontFor(label), color = c.fgSub,
    lines = 1, elide = true, grow = 1, shrink = 1,
  }
  if width >= 560 then
    if selected then
      footerItems[#footerItems + 1] = hint(isFavorite(selected.glyph) and "unpin" or "pin", { "Ctrl", "P" }, function()
        M.toggleFavorite()
      end, c)
    end
    footerItems[#footerItems + 1] = hint("tone", { "Ctrl", "T" }, function() M.cycleTone(1) end, c)
  end
  if n > 0 then
    footerItems[#footerItems + 1] = hint("copy", { "Enter" }, function() M.activate() end, c)
  end
  local footer = row(footerItems)

  return col {
    w = width, h = height, gap = gap, align = "stretch",
    header,
    mainNode,
    footer,
  }
end

return M
