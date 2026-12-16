-- the screen: three pages.
--   the net       the stream of what was heard flowing in from the right,
--                 its notes and bar lines; the loops caught, as rings that
--                 turn; the net, cast on the stream and hauled up into a
--                 ring
--   the loops     each loop's outline and where it is; level and pan
--   the notebook  every catch, a page each; kept ones are files

local V = {}

local RX, RY = 101, 28                   -- the rings' centre
local RAD = { 17, 13, 9, 5 }            -- loop 1 outermost
local SY0, SMID = 48, 56                -- the stream
local HAUL = 0.5                        -- the net's flight up to its ring (s)

local function lv(x) return util.clamp(math.floor(x + 0.5), 0, 15) end
local function ease(x) x = util.clamp(x, 0, 1); return 1 - (1 - x) ^ 3 end

local function text(x, y, s, l, align)
  screen.level(lv(l))
  screen.move(x, y)
  if align == "r" then screen.text_right(s)
  elseif align == "c" then screen.text_center(s)
  else screen.text(s) end
end

local function circle(x, y, r, l, fill)
  screen.level(lv(l))
  screen.move(x + r, y)
  screen.circle(x, y, r)
  if fill then screen.fill() else screen.stroke() end
end

local function plural(n, w) return n .. " " .. w .. ((n == 1) and "" or "s") end

-- ------------------------------------------------------------------------
-- the header

local function page_dots(page)
  for i = 1, 3 do
    screen.level((i == page) and 12 or 2)
    screen.rect(117 + (i - 1) * 4, 1, 2, 2)
    screen.fill()
  end
end

local function ear(d)
  if d.listening then
    local r = 1.5 + util.clamp(d.level * 2.5, 0, 1.5)
    circle(3, 4, r, 5 + 10 * util.clamp(d.level * 3, 0, 1), true)
  else
    screen.level(4)
    screen.rect(1, 1, 2, 6)
    screen.rect(4, 1, 2, 6)
    screen.fill()
  end
end

local function header(d, title)
  ear(d)
  title = title or (d.demo and "demo" or "mic")
  text(9, 6, title, 5)
  local s, l
  if d.clk then s, l = string.format("%.1f bpm", d.clk.bpm), 12
  elseif d.tempo_fixed then s, l = d.tempo_fixed .. " bpm", 8
  elseif d.live_bpm and d.live_conf > 0.2 then
    s, l = string.format("~%d bpm", math.floor(d.live_bpm + 0.5)), 5
  end
  if s then
    -- in the middle, or further right when the page's name is long
    local x = math.max(64 - screen.text_extents(s) / 2, 9 + screen.text_extents(title) + 5)
    text(math.floor(x), 6, s, l)
  end
  page_dots(d.page)
end

-- ------------------------------------------------------------------------
-- a ring: a loop's outline drawn around a circle

local function ring(cx, cy, r, peaks, gain, l, muted, out, inn)
  if not peaks then
    screen.level(lv(l * 0.5))
    for m = 0, 31 do
      local a = m / 32 * math.pi * 2
      if m % 2 == 0 then
        screen.move(cx + math.cos(a) * r, cy + math.sin(a) * r)
        screen.line(cx + math.cos(a + 0.1) * r, cy + math.sin(a + 0.1) * r)
      end
    end
    screen.stroke()
    return
  end
  circle(cx, cy, r, muted and 1 or 2)
  -- spokes (the loudest of their peaks, against the loudest of all), 32
  -- on a large ring, 16 on a small one so they stay apart; three levels,
  -- a stroke each
  local top = math.max(peaks.max or 0, 1e-4)
  local ns = (r >= 12) and 32 or 16
  local per = 64 // ns
  for band = 1, 3 do
    screen.level(lv(muted and 1 or l * (0.35 + band * 0.22)))
    for m = 1, ns do
      local pk = 0
      for q = (m - 1) * per + 1, m * per do pk = math.max(pk, peaks[q] or 0) end
      pk = util.clamp(pk / top, 0, 1)
      local b = (pk < 0.3) and 1 or ((pk < 0.65) and 2 or 3)
      if b == band then
        local a = -math.pi / 2 + (m - 0.5) / ns * math.pi * 2
        local ho, hi = 0.3 + pk * (out or 1.5), 0.3 + pk * (inn or 1.5)
        local c, s = math.cos(a), math.sin(a)
        screen.move(cx + c * (r - hi), cy + s * (r - hi))
        screen.line(cx + c * (r + ho), cy + s * (r + ho))
      end
    end
    screen.stroke()
  end
end

-- the net: a hoop with a diamond mesh, swaying
local function hoop(cx, cy, r, t, l)
  local sway = math.sin(t * 1.3) * 1.2
  cx = cx + sway
  circle(cx, cy, r, l)
  screen.level(lv(l * 0.5))
  local off = (t * 2) % 6
  for k = -5, 5 do
    for sgn = -1, 1, 2 do
      -- the line x - sgn*y = c, clipped to the circle
      local c = k * 6 + off - 3
      local dd = r * r * 2 - c * c
      if dd > 0 then
        local q = math.sqrt(dd)
        local y1, y2 = (-c * sgn - q) / 2, (-c * sgn + q) / 2
        screen.move(cx + c + sgn * y1, cy + y1)
        screen.line(cx + c + sgn * y2, cy + y2)
      end
    end
  end
  screen.stroke()
end

-- a patch of mesh over the rectangle x0..x1, y0..y1
local function mesh(x0, y0, x1, y1, step, l)
  if x1 - x0 < 1 or y1 - y0 < 1 then return end
  screen.level(lv(l))
  local w, h = x1 - x0, y1 - y0
  for c = -h, w, step do
    -- down-right and down-left diagonals from the top edge at x0 + c
    local ax, ay = x0 + c, y0
    local bx, by = ax + h, y1
    if ax < x0 then ay = y0 + (x0 - ax); ax = x0 end
    if bx > x1 then by = y1 - (bx - x1); bx = x1 end
    if ay <= y1 and by >= y0 and bx >= ax then
      screen.move(ax, ay)
      screen.line(bx, by)
    end
    local cx, cy = x0 + c + h, y0
    local ex, ey = x0 + c, y1
    if cx > x1 then cy = y0 + (cx - x1); cx = x1 end
    if ex < x0 then ey = y1 - (x0 - ex); ex = x0 end
    if cy <= y1 and ey >= y0 and cx >= ex then
      screen.move(cx, cy)
      screen.line(ex, ey)
    end
  end
  screen.stroke()
end

-- ------------------------------------------------------------------------
-- the net page

local function stream(d)
  local W = 12
  if d.cast and d.cast.a then W = util.clamp(d.rt - d.cast.a + 1, 12, 30) end
  local function X(rt) return 127 - (d.rt - rt) / W * 127 end
  -- the bar lines heard
  if d.bar_lines then
    screen.level(2)
    for _, h in ipairs(d.bar_lines) do
      local x = math.floor(X(h)) + 0.5
      if x >= 0 and x <= 127 then
        for y = SY0, 63, 2 do screen.rect(math.floor(x), y, 1, 1) end
      end
    end
    screen.fill()
  end
  -- the level, a line every 2 px (the loudest in it), older to the left
  local col = {}
  for i = #d.hist, 1, -1 do
    local e = d.hist[i]
    local x = X(e[1])
    if x < 0 then break end
    local c = math.floor(x / 2)
    if c >= 0 and c <= 63 and (not col[c] or e[2] > col[c]) then col[c] = e[2] end
  end
  for band = 1, 2 do
    screen.level(band == 1 and 3 or 6)
    for c = (band == 1) and 0 or 35, (band == 1) and 34 or 63 do
      local v = col[c]
      if v then
        local h = math.min(7, math.sqrt(v) * 16)
        if h >= 0.5 then
          screen.move(c * 2 + 0.5, SMID - h)
          screen.line(c * 2 + 0.5, SMID + h)
        end
      end
    end
    screen.stroke()
  end
  -- the notes: a dot over the stream each, in three levels
  for band = 1, 3 do
    screen.level(({ 5, 9, 15 })[band])
    for i = #d.onsets, 1, -1 do
      local o = d.onsets[i]
      local x = X(o.rt)
      if x < 0 then break end
      local b = (o.peak < 0.12) and 1 or ((o.peak < 0.3) and 2 or 3)
      if x <= 127 and b == band then screen.rect(math.floor(x), SY0, 1, 2) end
    end
    screen.fill()
  end
  return X
end

-- the net cast on the stream, closed, and hauled up to its ring
-- how far the net is on its way up (s), once the loop is there and the
-- net has dropped and closed; nil before
local DROPPED = 0.6
local function haul(d)
  local c = d.cast
  local L = c and d.loops[c.slot]
  if not (L and L.born >= d.t - c.t - 0.01) then return nil end
  local h = math.min(d.t - L.born, c.t - DROPPED)
  return (h >= 0) and h or nil
end

local function net_flight(d, X)
  local c = d.cast
  if not c then return end
  local xa, xb = util.clamp(X(c.a), 0, 127), util.clamp(X(c.b), 0, 127)
  if xb - xa < 4 then xa = xb - 4 end
  local xc = (xa + xb) / 2
  local since = haul(d)
  if since and since > HAUL then return end
  if not since then
    -- dropping, then drawing together while the engine copies
    local drop = ease(c.t / 0.35)
    local top = 12 + (SY0 - 13) * drop
    local close = ease((c.t - 0.35) / 0.35)
    local wob = (c.t > 0.7) and math.sin(c.t * 30) * 0.8 or 0
    local a = xa + (xc - 6 - xa) * close * 0.7 + wob
    local b = xb - (xb - xc - 6) * close * 0.7 + wob
    screen.level(0)
    screen.rect(math.floor(a), math.floor(top), math.ceil(b - a) + 1, 64 - math.floor(top))
    screen.fill()
    mesh(a, top, b, 63, 4, 9 + close * 4)
    screen.level(lv(12))
    screen.move(a, top)
    screen.line(b, top)
    screen.stroke()
    -- the rope up to the rings
    screen.level(3)
    screen.move((a + b) / 2, top)
    screen.line(RX, RY + RAD[1])
    screen.stroke()
  else
    -- hauled up along an arc, smaller and smaller
    local u = ease(since / HAUL)
    local w = 10 * (1 - u) + 3
    local x = xc + (RX - xc) * u
    local y = SMID + (RY - SMID) * u - math.sin(u * math.pi) * 10
    mesh(x - w / 2, y - w / 2, x + w / 2, y + w / 2, 3, 15)
  end
end

local function net_page(d)
  local now = d.t
  local X = stream(d)
  -- the rings
  local any = false
  for i = 1, 4 do
    local L = d.loops[i]
    if L then
      any = true
      local age = now - L.born
      local h = d.cast and d.cast.slot == i and haul(d)
      local fresh = d.cast and d.cast.slot == i and (not h or h < HAUL)
      if fresh and age > 3 then fresh = false end
      if not fresh then
        local flash = util.clamp(1 - ((h or age) - HAUL) / 0.6, 0, 1)
        ring(RX, RY, RAD[i], L.peaks, L.gain, (i == 1 and 11 or 9) + flash * 4, L.muted, (i == 1) and 3.2 or 1.5)
        if flash > 0 then circle(RX, RY, RAD[i] + 3 * (1 - flash) + 1, flash * 12) end
        if L.phase and not L.muted then
          local a = -math.pi / 2 + L.phase * math.pi * 2
          if i == 1 then
            screen.level(2)
            screen.move(RX, RY)
            screen.line(RX + math.cos(a) * (RAD[1] + 3), RY + math.sin(a) * (RAD[1] + 3))
            screen.stroke()
          end
          circle(RX + math.cos(a) * RAD[i], RY + math.sin(a) * RAD[i], 1.3, 15, true)
        end
      end
    end
  end
  if not any then
    local busy = d.catching ~= nil
    hoop(RX, RY, RAD[1], now * (busy and 3 or 1), busy and 10 or 4)
  end
  -- the words
  if d.msg then
    local lines = V.wrap(d.msg, 80, 3)
    for k, l in ipairs(lines) do text(2, 18 + (k - 1) * 10, l, (k == 1) and 15 or 12) end
  elseif d.catching and not any then
    local dots = string.rep(".", math.floor(d.catching.t * 4) % 4)
    text(2, 22, d.catching.what .. dots, 12)
  elseif not d.clk then
    if d.demo and not d.woke then
      text(2, 20, "any key:", 6)
      text(2, 30, "the demo plays", 12)
      text(2, 41, "then K3", 5)
    else
      text(2, 20, "play,", 8)
      text(2, 30, "then K3", 15)
      text(2, 41, "it keeps the loop", 4)
    end
  else
    local n = 0
    for i = 1, 4 do if d.loops[i] then n = n + 1 end end
    text(2, 18, plural(d.clk.bars, "bar") .. "  " .. d.clk.beats .. "/4", 12)
    text(2, 28, d.playing and plural(n, "loop") or "stopped", d.playing and 8 or 5)
    if d.catching then
      local dots = string.rep(".", math.floor(d.catching.t * 4) % 4)
      text(2, 39, d.catching.what .. dots, 12)
    elseif d.playing then
      text(2, 39, d.replacing and "K3: sound on sound" or "K3: a layer", 4)
    else
      text(2, 39, "K2: go  K3: anew", 4)
    end
  end
  net_flight(d, X)
  header(d)
end

-- ------------------------------------------------------------------------
-- the loops page

local function pan_str(p)
  if math.abs(p) < 1 then return "C" end
  return ((p < 0) and "L" or "R") .. math.floor(math.abs(p) + 0.5)
end

local function loops_page(d)
  local any = false
  for i = 1, 4 do
    local L = d.loops[i]
    local y0 = 10 + (i - 1) * 11
    local mid = y0 + 4
    local sel = (i == d.sel_loop)
    text(2, mid + 3, tostring(i), sel and 15 or 5)
    if L then
      any = true
      text(8, mid + 3, L.bars .. "b", 4)
      local x0, w = 21, 100
      if L.peaks then
        screen.level(L.muted and 1 or (sel and 10 or 5))
        for m = 1, 32 do
          local pk = math.max(L.peaks[2 * m - 1] or 0, L.peaks[2 * m] or 0) / math.max(L.peaks.max or 0, 1e-4)
          local h = util.clamp(pk * 4.5, 0.5, 4.5)
          local x = math.floor(x0 + (m - 0.5) * w / 32) + 0.5
          screen.move(x, mid - h)
          screen.line(x, mid + h)
        end
        screen.stroke()
      else
        screen.level(3)
        for x = x0, x0 + w, 3 do screen.rect(x, mid, 1, 1) end
        screen.fill()
      end
      if L.muted then
        screen.level(6)
        screen.move(x0, mid + 0.5)
        screen.line(x0 + w, mid + 0.5)
        screen.stroke()
      elseif L.phase then
        screen.level(15)
        local x = math.floor(x0 + L.phase * w) + 0.5
        screen.move(x, y0)
        screen.line(x, y0 + 9)
        screen.stroke()
      end
    else
      screen.level(1)
      for x = 21, 121, 4 do screen.rect(x, mid, 1, 1) end
      screen.fill()
    end
    if sel then
      screen.level(12)
      screen.move(124.5, y0)
      screen.line(124.5, y0 + 9)
      screen.stroke()
    end
  end
  local L = d.loops[d.sel_loop]
  if L then
    text(2, 62, string.format("%+.1f dB", L.level), 8)
    text(64, 62, "pan " .. pan_str(L.pan), 8, "c")
    text(126, 62, L.muted and "muted" or "", 6, "r")
  elseif not any then
    text(64, 62, "no loop yet: K3 on the net", 5, "c")
  else
    text(2, 62, "an empty line", 4)
  end
  header(d, "loops")
end

-- ------------------------------------------------------------------------
-- the notebook

local function age_str(s)
  if s < 60 then return "just now" end
  if s < 3600 then return math.floor(s / 60) .. " min ago" end
  return math.floor(s / 3600) .. " h ago"
end

local function notebook(d)
  -- the binding
  for y = 13, 61, 6 do circle(5, y, 1.5, 4) end
  screen.level(2)
  screen.move(9.5, 10)
  screen.line(9.5, 64)
  screen.stroke()
  -- the tabs
  for j = 1, d.nb do
    local y = 11 + (j - 1) * 6
    local b = d.book[j]
    if b then
      screen.level((j == d.sel_page) and 15 or (b.kept and 8 or 4))
      screen.rect(122, y, 5, 4)
      screen.fill()
    else
      screen.level((j == d.sel_page) and 6 or 1)
      screen.rect(122.5, y + 0.5, 4, 3)
      screen.stroke()
    end
  end
  local b = d.book[d.sel_page]
  if b then
    ring(34, 36, 13, b.peaks, b.gain, 11, false, 3.5, 3.5)
    circle(34, 36, 2, 6, true)
    text(54, 19, "page " .. d.sel_page, 15)
    text(54, 29, plural(b.bars, "bar") .. " " .. math.floor(b.bpm + 0.5) .. " bpm", 8)
    if b.kept then
      text(54, 39, "kept: " .. b.kept:gsub("%.wav$", ""), 6)
    else
      text(54, 39, "caught " .. age_str(d.t - (b.when or d.t)), 6)
    end
    text(54, 52, b.ready and "K3 bring back" or "reading...", 5)
    text(54, 61, b.kept and "" or "K1+K3 keep", 5)
  else
    text(64, 28, "an empty page", 6, "c")
    text(64, 42, "each catch is", 4, "c")
    text(64, 51, "written here", 4, "c")
  end
  header(d, "notebook")
end

-- ------------------------------------------------------------------------

-- words in lines of at most w px (and n lines)
function V.wrap(s, w, n)
  local out, cur = {}, ""
  for word in s:gmatch("%S+") do
    local try = (cur == "") and word or (cur .. " " .. word)
    if cur ~= "" and screen.text_extents(try) > w then
      out[#out + 1] = cur
      cur = word
    else
      cur = try
    end
  end
  if cur ~= "" then out[#out + 1] = cur end
  while #out > n do table.remove(out) end
  return out
end

function V.message(s)
  screen.level(0)
  screen.rect(0, 54, 128, 10)
  screen.fill()
  screen.level(6)
  screen.move(0, 54.5)
  screen.line(128, 54.5)
  screen.stroke()
  text(64, 62, s, 15, "c")
end

function V.draw(d)
  screen.clear()
  screen.font_face(1)
  screen.font_size(8)
  screen.line_width(1)
  if d.page == 1 then net_page(d)
  elseif d.page == 2 then loops_page(d)
  else notebook(d) end
  if d.msg and d.page ~= 1 then V.message(d.msg) end
end

return V
