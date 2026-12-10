-- the catch: from the notes heard lately, the tempo, and the loop that
-- closes best.
--
-- Times are in seconds of the ring (it only runs while listening); an
-- onset is { rt, peak, low }, and the list is in the order heard.
--
-- THE TEMPO. Every pair of onsets less than two seconds apart adds its
-- interval to a histogram (10 ms bins, a little spread): that is the
-- autocorrelation of the onsets, at the cost of the pairs only. The beat
-- is the lag that scores best with its double, under a broad preference
-- for a moderate tempo (around 110 beats a minute, as in Ellis, 2007).
-- (Its half is not counted: it would favour the slower of two tempi.)
--
-- THE LOOP. For each length (1, 2, 4, 8 bars) and each onset that could
-- begin it, so that it ends about when K3 was pressed: how much the
-- stretch is like the one before it (a figure played again is a loop), how
-- strong its first note is (a downbeat, a low one even more), whether it
-- is played through (no beat left empty, above all not the last), whether
-- the notes sit on a grid of sixteenths from it, and a little for ending
-- close to the press. The exact length is read off the onsets themselves:
-- the next turn's first note, or the last turn's.

local C = {}

local BIN = 0.01

local function w_of(o) return math.sqrt(math.max(o.peak or 0.1, 1e-6)) end

-- the first index with rt >= t (the list is sorted by rt)
local function lower(onsets, t)
  local lo, hi = 1, #onsets + 1
  while lo < hi do
    local mid = (lo + hi) // 2
    if onsets[mid].rt < t then lo = mid + 1 else hi = mid end
  end
  return lo
end

-- the onsets in [t0, t1)
local function within(onsets, t0, t1)
  local out = {}
  for i = lower(onsets, t0), #onsets do
    local o = onsets[i]
    if o.rt >= t1 then break end
    out[#out + 1] = o
  end
  return out
end

-- the onset nearest t, within d
local function nearest(onsets, t, d)
  local best, bd = nil, d
  for i = lower(onsets, t - d), #onsets do
    local o = onsets[i]
    if o.rt > t + d then break end
    local x = math.abs(o.rt - t)
    if x <= bd then best, bd = o, x end
  end
  return best
end

local function median(t)
  if #t == 0 then return 0 end
  local s = {}
  for i, v in ipairs(t) do s[i] = v end
  table.sort(s)
  return s[#s // 2 + 1]
end

-- the tempo of the onsets in the last `win` seconds before t_end:
-- bpm (with a fraction), confidence 0-1; nil when there are too few notes
function C.tempo(onsets, t_end, win, lo, hi)
  win, lo, hi = win or 16, lo or 60, hi or 180
  local O = within(onsets, t_end - win, t_end + 0.001)
  if #O < 6 then return nil, 0 end
  local maxlag = 2 * 60 / lo + 0.05
  local nb = math.floor(maxlag / BIN) + 4
  local H = {}
  for i = 0, nb + 1 do H[i] = 0 end
  local zero = 0
  for i = 1, #O do
    local wi = w_of(O[i])
    zero = zero + wi * wi
    for j = i + 1, #O do
      local d = O[j].rt - O[i].rt
      if d > maxlag then break end
      local c = d / BIN
      local ww = wi * w_of(O[j])
      local k0 = math.floor(c + 0.5)
      for k = k0 - 3, k0 + 3 do
        if k >= 1 and k <= nb then H[k] = H[k] + ww * math.exp(-0.5 * ((k - c) / 1.5) ^ 2) end
      end
    end
  end
  if zero <= 0 then return nil, 0 end
  local span = math.max(O[#O].rt - O[1].rt, 1)
  local function ac(lag)
    local c = lag / BIN
    local k = math.floor(c)
    if k < 1 or k + 1 > nb then return 0 end
    local f = c - k
    -- fewer pairs fit at long lags: unbias
    return (H[k] * (1 - f) + H[k + 1] * f) * span / math.max(span - lag, span * 0.3)
  end
  local best, bs = nil, -math.huge
  local scores = {}
  for b = lo, hi do
    local lag = 60 / b
    local s = ac(lag) + 0.5 * ac(lag * 2)
    local pr = math.exp(-0.5 * (math.log(b / 110) / math.log(2) / 0.9) ^ 2)
    s = s * (0.6 + 0.4 * pr)
    scores[b] = s
    if s > bs then best, bs = b, s end
  end
  local a, c = scores[best - 1] or bs, scores[best + 1] or bs
  local den = a - 2 * bs + c
  local frac = (den < 0) and util.clamp(0.5 * (a - c) / den, -0.5, 0.5) or 0
  return best + frac, util.clamp(bs / (zero * 1.5), 0, 1)
end

-- how alike two stretches of the same length are: their onsets matched
-- with a tolerance of about 20 ms (a cosine, 0-1)
local SIG = 0.02
local function alike(onsets, a0, b0, len)
  local A, B = within(onsets, a0, a0 + len), within(onsets, b0, b0 + len)
  if #A == 0 or #B == 0 then return 0 end
  local saa, sbb, sab = 0, 0, 0
  for _, o in ipairs(A) do saa = saa + w_of(o) ^ 2 end
  for _, o in ipairs(B) do sbb = sbb + w_of(o) ^ 2 end
  local j = 1
  for _, o in ipairs(A) do
    local t = o.rt - a0 + b0
    while j <= #B and B[j].rt < t - 3 * SIG do j = j + 1 end
    local k = j
    while k <= #B and B[k].rt <= t + 3 * SIG do
      sab = sab + w_of(o) * w_of(B[k]) * math.exp(-0.5 * ((B[k].rt - t) / SIG) ^ 2)
      k = k + 1
    end
  end
  return util.clamp(sab / math.sqrt(saa * sbb), 0, 1)
end

-- played through: the share of the n parts of [s, s+len) that have a note,
-- and whether the last one does
local function through(inside, s, len, n)
  local has = {}
  for _, o in ipairs(inside) do
    local k = math.floor((o.rt - s + 0.03) / len * n)
    if k >= 0 and k < n then has[k] = true end
  end
  local f = 0
  for k = 0, n - 1 do if has[k] then f = f + 1 end end
  return f / n, has[n - 1] == true
end

-- the loop to catch.
--   onsets   heard lately (sorted)
--   t_press  when K3 was pressed (ring seconds)
--   bpm      the tempo
--   opts     beats (a bar), lengths ({1,2,4,8}), maxlen (s), t_first (the
--            oldest time still in the ring)
-- returns { start, len, bars, bpm, score, rep, first, last } or nil
function C.find(onsets, t_press, bpm, opts)
  opts = opts or {}
  local beats = opts.beats or 4
  local maxlen = opts.maxlen or 24
  local t_first = opts.t_first or -math.huge
  local beat = 60 / bpm
  local bar = beats * beat
  local peaks = {}
  for _, o in ipairs(within(onsets, t_press - 40, t_press + 0.5)) do peaks[#peaks + 1] = o.peak end
  local med = math.max(median(peaks), 1e-4)
  local best
  for _, bars in ipairs(opts.lengths or { 1, 2, 4, 8 }) do
    local L = bars * bar
    if L <= maxlen then
      local tol = beat * 0.1 * math.max(1, bars / 2)
      for _, o in ipairs(within(onsets, t_press - L - 1.5 * bar, t_press - L + 0.25 * beat)) do
        local s = o.rt
        if s >= t_first then
          -- the real length, off the onsets: the next turn's first note, or
          -- the one where the last turn began
          local e_on = nearest(onsets, s + L, tol)
          local b_on = nearest(onsets, s - L, tol)
          local len, n = 0, 0
          if e_on and e_on ~= o then len, n = len + (e_on.rt - s), n + 1 end
          if b_on and b_on ~= o and b_on.rt >= t_first then len, n = len + (s - b_on.rt), n + 1 end
          len = (n > 0) and len / n or L
          local rep = 0.3
          if s - len >= t_first and #within(onsets, s - len, s) >= 2 then rep = alike(onsets, s - len, s, len) end
          local down = math.log(1 + o.peak / med) + 0.6 * util.clamp((o.low or 0) / math.max(o.peak, 1e-4), 0, 1)
          local inside = within(onsets, s, s + len)
          local nb = math.max(1, math.floor(len / beat + 0.5))
          local fill, last = through(inside, s, len, nb)
          local g, gn, six = 0, 0, len / nb / 4
          for _, p in ipairs(inside) do
            local q = (p.rt - s) / six
            g = g + (1 - 2 * math.abs(q - math.floor(q + 0.5)))
            gn = gn + 1
          end
          local grid = (gn > 0) and g / gn or 0
          local score = 1.2 * rep + 0.5 * down + 0.8 * fill + (last and 0.3 or -0.3) + 0.4 * grid
            + ((rep > 0.55) and 0.18 * math.log(bars) / math.log(2) or 0)
            - 0.25 * math.abs((s + len) - t_press) / bar
            + ((n > 0) and 0.15 or 0)
          if #inside >= 2 and (not best or score > best.score) then
            best = { start = s, len = len, bars = bars, bpm = 60 * bars * beats / len, score = score, rep = rep,
              fill = fill, grid = grid, first = o, last = e_on or b_on, notes = #inside }
          end
        end
      end
    end
  end
  return best
end

-- a layer over the loops: k bars of the clock, ending on the last bar line
-- heard before the press (or just after it).
--   heard(n)  ring seconds where bar n of the clock was heard
--   n_last    the last bar line heard so far; bar_s its length (s)
--   opts      lengths, maxlen, since (the last catch), k_pref, t_first
-- returns { n, k, start, len, score } or nil
function C.layer(onsets, heard, n_last, bar_s, t_press, opts)
  opts = opts or {}
  local maxlen = opts.maxlen or 24
  local since = opts.since or -math.huge
  local t_first = opts.t_first or -math.huge
  -- the bar line to end on: the last heard before t_press + 0.35
  local n_end = n_last
  while n_end > 0 and heard(n_end) > t_press + 0.35 do n_end = n_end - 1 end
  local best
  for _, k in ipairs(opts.lengths or { 1, 2, 4, 8 }) do
    if k * bar_s <= maxlen then
      local n0 = n_end - k
      local s, e = heard(n0), heard(n_end)
      if s >= t_first then
        local inside = within(onsets, s, e)
        local fill, last = through(inside, s, e - s, k * 2)
        local rep = 0.3
        if s - (e - s) >= math.max(t_first, since - 0.3) and #within(onsets, s - (e - s), s) >= 2 then
          rep = alike(onsets, s - (e - s), s, e - s)
        end
        local score = 1.0 * fill + (last and 0.3 or 0) + 0.8 * rep
          + ((k == opts.k_pref) and 0.1 or 0)
          + ((rep > 0.55) and 0.15 * math.log(k + 1) / math.log(2) or 0)
          - ((s < since - 0.3) and 0.6 or 0)
        if #inside >= 1 and (not best or score > best.score) then
          best = { n = n0, k = k, start = s, len = e - s, score = score, rep = rep, fill = fill }
        end
      end
    end
  end
  return best
end

C.within = within
C.nearest = nearest
C.lower = lower
C.alike = alike

return C
