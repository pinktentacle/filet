-- filet
-- a net cast over the last
-- two minutes of your playing
--
-- it listens all the time.
-- after a good passage, K3:
-- the loop of 1, 2, 4 or 8
-- bars that closes best is
-- caught and plays on. play
-- over it, K3 again: a layer
--
-- K2 loops stop / go
-- K1+K2 drop the last layer
-- E1 page
--
-- net: E2 tempo E3 bars
--   K1+E2 beats a bar
--   K1+K3 let them all go
-- loops: E2 loop E3 level
--   K1+E3 pan  K3 mute
--   K1+K3 drop this loop
-- notebook: E2 page
--   K3 bring it back
--   K1+K3 keep it (a file)
--
-- grid: rows 1-4 the loops
--   (mute), row 6 the notebook,
--   row 8 catch

engine.name = "Filet"

local C = include("lib/catch")
local View = include("lib/view")
local Splash = include("lib/splash")
local splash_t0 = nil      -- the opening plays until splash_t0 + Splash.DUR, or a key

local function splashing()
  return splash_t0 ~= nil and util.time() < splash_t0 + Splash.DUR
end
local function skip_splash()
  if splashing() then splash_t0 = nil; return true end
  return false
end

local g = grid.connect()
-- the grid's keys across and down: 8 x 8, 16 x 8 or 16 x 16
local function grid_size()
  local c, r = g.cols or 0, g.rows or 0
  return c > 0 and math.min(c, 16) or 16, r > 0 and math.min(r, 16) or 8
end

local DATA = _path.data .. "filet/"
local RING = 120           -- seconds the engine remembers
local MAXLEN = 22          -- the longest loop (s): the engine's buffers hold 24
local XF = 0.02            -- the seam (s)
local NL = 4               -- loops
local NB = 8               -- notebook pages
local DEMO_BPM = 96
local LOOK = 0.08          -- the demo plans its bars this long ahead
local TEMPO_HEARD = 39     -- the tempo parameter's "heard" (below its range)

-- ------------------------------------------------------------------------
-- state

local sr, ring_frames = 48000, 48000 * RING
local raw_last, wraps = nil, 0
local F_now, rms_at = 0, 0
local level_now = 0
local onsets = {}          -- { rt, F, peak, low, cen }, in the order heard
local hist = {}            -- { rt, level } 25 times a second, the last 30 s

local clk = nil            -- the clock: { base, bar_s, bars, beats, bpm, turnF, tbuf, T0, n_last }
local loops = {}           -- loops[i] = { k, n0, len, bars, peaks, gain, muted, born, page }
local book = {}            -- book[j] = { bars, beats, bpm, len, peaks, when, kept, ready }
local playing = false      -- the loops sound (K2)
local catching = nil       -- { t0, what }: a catch on its way (a second K3 waits)
local cast = nil           -- the net's flight: { t0, a, b, slot }
local pending = nil        -- the catch on its way to the engine
local attacks = {}         -- attacks[id] = the exact frame, from the engine
local next_id = 1000000
local last_catch_rt = -math.huge
local scans = {}           -- scans["kind:i"] = { peaks so far }
local lat_wait = nil       -- a ping on its way
local quiet_until = 0      -- onsets of the ping are not music

local page, sel_loop, sel_page = 1, 1, 1
local woke = false         -- a key was touched since the start (the demo waits for it)
local loading = false
local msg, msg_until = nil, 0
local live_bpm, live_conf, live_at = nil, 0, 0
local k1 = false
-- the demo: its part, its own bar count (k: -2 and -1 warm up), and the
-- offset from the clock's bars to its own once it plays on the loop's clock
local demo = { part = 1, sched_until = nil, k_next = -2, off = nil, playing = false }

local function say(s, dur)
  msg = s
  msg_until = util.time() + (dur or 1.6)
end

-- a generator per seed (see tchak: the seed is mixed first)
local function rng_new(seed)
  local M = 2147483647
  local s = math.floor(math.abs(seed) * 7919 + 104729) % M
  for _ = 1, 3 do
    s = (s * 16807) % M
    local hi, lo = math.floor(s / 46341), s % 46341
    s = (hi * lo * 7 + s) % M
    if s == 0 then s = 1 end
  end
  return function()
    s = (s * 16807) % M
    return (s - 1) / (M - 1)
  end
end

local function hz(m) return 440 * 2 ^ ((m - 69) / 12) end
local function beats() return params:get("beats") end
local function input_demo() return params:get("input") == 2 end
local function listening() return params:get("listening") == 2 end
local function lat_frames()
  if input_demo() then return 0 end
  return params:get("latency") / 1000 * sr
end
-- with the microphone and speakers, the loops are in what it hears: a new
-- layer takes them with it, and replaces them
local function replacing() return params:get("monitor") == 1 and not input_demo() end

-- ------------------------------------------------------------------------
-- the dispatcher: the demo's notes wait for their moment on the script's clock

local queue = {}

local function sched(t, f)
  local i = #queue
  while i > 0 and queue[i].t > t do i = i - 1 end
  table.insert(queue, i + 1, { t = t, f = f })
end

local function dispatcher()
  while true do
    local e = queue[1]
    if not e then
      clock.sleep(0.004)
    else
      local w = e.t - util.time()
      if w > 0.0012 then
        clock.sleep(math.min(w - 0.0008, 0.02))
      else
        table.remove(queue, 1)
        local ok, err = pcall(e.f)
        if not ok then print("filet: " .. tostring(err)) end
      end
    end
  end
end

-- ------------------------------------------------------------------------
-- the ring: its frames counted from the start, through its turns

local function rt_now()
  local extra = listening() and math.min(util.time() - rms_at, 0.1) or 0
  return F_now / sr + extra
end
local function t_first() return math.max(0.05, F_now / sr - RING + 1.5) end

local function unwrap(raw)
  local F = wraps * ring_frames + raw
  if F < F_now - ring_frames / 2 then F = F + ring_frames
  elseif F > F_now + ring_frames / 2 then F = F - ring_frames end
  return F
end
local function raw_of(F) return math.floor(F + 0.5) % ring_frames end

local function update_listening()
  local on = listening()
  engine.listen(on and 1 or 0)
  engine.mic((on and not input_demo()) and 1 or 0)
  -- the bar lines told while the ring stood still are no use
  if clk then clk.turnF = {} end
end

local function on_rms(a)
  local raw, lv, s, rf = a[2], a[3], a[4], a[5]
  if s and s > 0 then sr = s end
  if rf and rf > 0 then ring_frames = rf end
  if raw_last and raw < raw_last - ring_frames / 2 then wraps = wraps + 1 end
  raw_last = raw
  local F = wraps * ring_frames + raw
  local moved = F ~= F_now
  F_now, rms_at, level_now = F, util.time(), lv or 0
  if moved then
    hist[#hist + 1] = { F / sr, level_now }
    while #hist > 760 do table.remove(hist, 1) end
  end
end

local function on_onset(a)
  local raw, peak, cen, low = a[2], a[4] or 0, a[5] or 1000, a[6] or 0
  local F = unwrap(raw)
  if lat_wait and lat_wait.F and not lat_wait.heard and F > lat_wait.F and F - lat_wait.F < 0.6 * sr then
    lat_wait.heard = F
    return
  end
  if util.time() < quiet_until then return end
  local o = { rt = F / sr, F = F, peak = peak, low = low, cen = cen }
  local n = #onsets
  if n > 0 and onsets[n].rt > o.rt then
    table.insert(onsets, C.lower(onsets, o.rt), o)
  else
    onsets[n + 1] = o
  end
  while onsets[1] and onsets[1].rt < o.rt - RING - 5 do table.remove(onsets, 1) end
end

-- ------------------------------------------------------------------------
-- the clock (in the engine) as the script sees it

local function on_turn(a)
  if not clk then return end
  local n, raw, ph = math.floor(a[1] + 0.5), a[2], a[3] or 0
  if listening() then
    clk.turnF[n] = unwrap(raw) - ph
    clk.turnF[n - 48] = nil
  end
  clk.n_last = math.max(clk.n_last or n, n)
  -- the bar times on the script's clock: the earliest arrival is the truest
  local est = util.time() - n * clk.bar_s - ph / sr
  clk.ti = (clk.ti or 0) % 12 + 1
  clk.tbuf[clk.ti] = est
  local m = math.huge
  for _, x in pairs(clk.tbuf) do if x < m then m = x end end
  clk.T0 = m
end

local function bar_time(n) return clk.T0 + n * clk.bar_s end

-- the ring frame where bar n was heard: told by the engine, or counted from
-- the nearest bar told
local function heardF(n)
  local F = clk.turnF[n]
  if not F then
    local best
    for m in pairs(clk.turnF) do
      if not best or math.abs(m - n) < math.abs(best - n) then best = m end
    end
    if not best then return nil end
    F = clk.turnF[best] + (n - best) * clk.base
  end
  return F + lat_frames()
end
local function heard(n)
  local F = heardF(n)
  return F and F / sr or -math.huge
end

-- where loop i is, 0-1, on the script's clock
local function loop_phase(i)
  local L = loops[i]
  if not (L and clk and clk.T0 and playing) then return nil end
  local b = (util.time() - clk.T0) / clk.bar_s
  local x = (b - L.n0) % L.k
  return x / L.k
end

-- ------------------------------------------------------------------------
-- the loops

local function db(x) return 10 ^ (x / 20) end

local function apply_level(i)
  local L = loops[i]
  if not L then return end
  local amp = L.muted and 0 or L.gain * db(params:get("l" .. i .. "_level"))
  engine.loop_level(i - 1, amp)
  engine.loop_pan(i - 1, params:get("l" .. i .. "_pan") / 100)
end

local function start_loop(i)
  local L = loops[i]
  apply_level(i)
  engine.loop(i - 1, clk.base, L.k, L.n0, 1)
end

local function stop_loop(i)
  engine.loop(i - 1, 256, 1, 0, 0)
  loops[i] = nil
end

local function count_loops()
  local n = 0
  for i = 1, NL do if loops[i] then n = n + 1 end end
  return n
end

-- a new clock: every loop starts from it
local function new_clock(base, bars, bpm, start_raw, cycle)
  engine.stop()
  clk = { base = base, bar_s = base / sr, bars = bars, beats = beats(), bpm = bpm, turnF = {}, tbuf = {} }
  engine.clock(start_raw or -1, base, cycle or base * bars, start_raw and lat_frames() or 0)
  playing = true
  demo.off = nil
end

local function let_go(keep_net)
  engine.stop()
  for i = 1, NL do loops[i] = nil end
  clk, playing = nil, false
  if not keep_net then pending, cast = nil, nil end
  demo.part = 1
end

-- what a loop plays at. The demo player's: as it was heard. The
-- microphone's: brought to a steady loudness (the mean of its outline),
-- its loudest kept under 0.9 -- with speakers, a layer that takes the
-- loops with it neither swells nor fades away
local LOUD = 0.13
local function loop_gain(peaks, src)
  if src then return src end
  local s, m = 0, 0
  for x = 1, 64 do
    local v = peaks[x] or 0
    s, m = s + v, math.max(m, v)
  end
  if m <= 0 then return 1 end
  return math.min(util.clamp(LOUD / (s / 64), 0.25, 8), 0.9 / m)
end

-- the demo player's level now, if it is what is heard
local function source()
  return input_demo() and params:get("demo_level") or nil
end

-- the loudest note heard from a to b
local function loudest(a, b)
  local m = 0
  for _, o in ipairs(C.within(onsets, a, b)) do if o.peak > m then m = o.peak end end
  return m
end

-- the gain of a loop before its outline is read: from the loudest note in
-- it, as the engine raised it (a take from the microphone comes back at
-- the demo's level)
local function guess_gain(m, lift)
  local src = source()
  if src then return src end
  if m <= 0 then return 1 end
  return util.clamp(0.3 / (m * (lift or 1)), 0.25, 8)
end

local function free_slot()
  for i = 1, NL do if not loops[i] then return i end end
  local best
  for i = 2, NL do if not best or loops[i].born < loops[best].born then best = i end end
  return best or 1
end

-- ------------------------------------------------------------------------
-- the notebook

local function book_slot()
  for j = 1, NB do if not book[j] then return j end end
  local best
  for j = 1, NB do
    local w = book[j].when or -math.huge
    if not best or w < (book[best].when or -math.huge) then best = j end
  end
  return best
end

local function book_add(i)
  local L = loops[i]
  if not L then return end
  local j = book_slot()
  book[j] = { bars = L.bars, beats = clk and clk.beats or beats(), bpm = L.bpm, len = L.len,
    peaks = L.peaks, gain = L.gain, src = L.src, when = util.time(), ready = false }
  L.page = j
  engine.book(j - 1, i - 1, math.ceil(L.len))
  sel_page = j
end

-- ------------------------------------------------------------------------
-- the catch

local function lengths()
  local b = params:get("bars")
  if b == 1 then return { 1, 2, 4, 8 } end
  return { ({ 1, 2, 4, 8 })[b - 1] }
end

local function ask_attack(F)
  next_id = next_id + 1
  attacks[next_id] = false
  engine.attack(next_id, raw_of(F))
  return next_id
end

local function await_attacks(ids, timeout)
  local t0 = util.time()
  while util.time() - t0 < timeout do
    local done = true
    for _, id in ipairs(ids) do if not attacks[id] then done = false end end
    if done then return end
    clock.sleep(0.01)
  end
end

local function send_catch(p)
  pending = p
  cast = { t0 = util.time(), a = p.F / sr, b = (p.F + p.len) / sr, slot = p.slot }
  engine.catch(p.slot - 1, raw_of(p.F), math.ceil(p.len), math.floor(XF * sr))
end

-- the first catch: a tempo, then the loop that closes best
local function catch_first(t_press)
  catching = { t0 = util.time(), what = "listening back" }
  -- a note played with the press is still on its way
  clock.sleep(0.3)
  local bpm = params:get("tempo")
  if bpm == TEMPO_HEARD then bpm = C.tempo(onsets, t_press + 0.3, 16) end
  if not bpm then
    catching = nil
    say(input_demo() and "let the demo play a little" or "play a little more first", 2)
    return
  end
  local f = C.find(onsets, t_press, bpm, { beats = beats(), lengths = lengths(), maxlen = MAXLEN, t_first = t_first() })
  if not f then
    catching = nil
    say("no loop in that: play it again", 2.2)
    return
  end
  -- the exact attacks at both ends
  local ids = { ask_attack(f.first.F) }
  local other = f.last
  if other then ids[2] = ask_attack(other.F) end
  await_attacks(ids, 0.6)
  local a = attacks[ids[1]] or f.first.F
  local len = f.len * sr
  if other and attacks[ids[2]] then
    local e = attacks[ids[2]]
    local exact = (other.rt > f.first.rt) and (e - a) or (a - e)
    if math.abs(exact / sr - f.len) < 0.08 then len = exact end
  end
  for _, id in ipairs(ids) do attacks[id] = nil end
  -- the loops that were there go (they are in the notebook)
  if clk then let_go(true) end
  catching.what = "caught"
  send_catch({ slot = 1, kind = "base", bars = f.bars, len = len, F = a,
    bpm = 60 * f.bars * beats() / (len / sr), loud = loudest(f.start, f.start + f.len), src = source(), rep = f.rep })
end

-- a layer: bars of the clock, ending on the bar line just heard
local function catch_layer(t_press)
  if not next(clk.turnF) then say("wait for a bar line", 1.4); return end
  catching = { t0 = util.time(), what = "listening back" }
  -- the next bar line is close: wait for it
  local n = clk.n_last or 0
  while heard(n + 1) <= rt_now() - 0.02 do n = n + 1 end
  local nxt = heard(n + 1)
  if nxt - t_press <= 0.35 then
    local t0 = util.time()
    while rt_now() < nxt + 0.06 and util.time() - t0 < 1 do clock.sleep(0.02) end
    n = n + 1
  end
  clock.sleep(0.05)
  local rep = replacing()
  local kmax = 1
  for i = 1, NL do if loops[i] then kmax = math.max(kmax, loops[i].k) end end
  local L = C.layer(onsets, heard, n, clk.bar_s, t_press, { lengths = rep and { kmax } or lengths(),
    maxlen = MAXLEN, since = last_catch_rt, k_pref = clk.bars, t_first = t_first() })
  if not L then
    catching = nil
    say("play over the loop, then K3", 2)
    return
  end
  local slot = rep and 1 or free_slot()
  if loops[slot] then
    engine.loop(slot - 1, 256, 1, 0, 0)
    loops[slot] = nil
    clock.sleep(0.08)
  end
  catching.what = "caught"
  send_catch({ slot = slot, kind = "layer", k = L.k, n0 = L.n, len = L.k * clk.base, F = heardF(L.n),
    bars = L.k, bpm = clk.bpm, replace = rep, loud = loudest(L.start, L.start + L.len), src = source() })
end

local function catch_now()
  if catching then return end
  if not listening() then say("not listening (params)", 1.6); return end
  local t = rt_now()
  if clk and playing then clock.run(catch_layer, t) else clock.run(catch_first, t) end
end

local function on_caught(a)
  local i = math.floor(a[1] + 0.5) + 1
  local p = pending
  if not (p and p.slot == i) then return end
  pending = nil
  catching = nil
  if p.loud then p.gain = guess_gain(p.loud, a[4]) end
  if p.kind == "base" or p.kind == "page_base" then
    let_go(true)
    if p.kind == "base" then
      new_clock(p.len / p.bars, p.bars, p.bpm, raw_of(p.F), p.len)
    else
      new_clock(p.len / p.bars, p.bars, p.bpm)
    end
    loops[i] = { k = p.bars, n0 = 0, len = p.len, bars = p.bars, bpm = p.bpm, gain = p.gain or 1,
      src = p.src, muted = false, born = util.time(), peaks = p.peaks, page = p.page }
  else
    if p.replace then
      for j = 1, NL do if j ~= i and loops[j] then stop_loop(j) end end
    end
    loops[i] = { k = p.k, n0 = p.n0, len = p.len, bars = p.k, bpm = clk.bpm, gain = p.gain or 1,
      src = p.src, muted = false, born = util.time(), peaks = p.peaks, page = p.page }
  end
  start_loop(i)
  sel_loop = i
  if p.kind == "base" or p.kind == "layer" then
    last_catch_rt = (p.F + p.len) / sr
    book_add(i)
    demo.part = math.min(demo.part + 1, 4)
    say((p.kind == "base") and string.format("%d bar%s, %.1f bpm", p.bars, p.bars > 1 and "s" or "", p.bpm)
      or string.format("layer: %d bar%s", p.k, p.k > 1 and "s" or ""), 2)
  else
    say("page " .. p.page .. " is back", 1.4)
  end
  engine.scan(0, i - 1, math.ceil(p.len))
end

-- a page of the notebook back among the loops: with the others if it fits
-- their clock, else it starts over with it
local function bring_back(j)
  local b = book[j]
  if not (b and b.ready) or pending or catching then return end
  if clk and playing then
    local k = b.len / clk.base
    local kr = math.floor(k + 0.5)
    if kr >= 1 and kr <= 16 and math.abs(k - kr) < 0.01 * kr then
      local slot = free_slot()
      if loops[slot] then
        engine.loop(slot - 1, 256, 1, 0, 0)
        loops[slot] = nil
      end
      pending = { slot = slot, kind = "page", k = kr, n0 = (clk.n_last or 0) + 1, len = kr * clk.base,
        page = j, peaks = b.peaks, gain = b.gain, src = b.src }
      clock.run(function() clock.sleep(0.08); engine.unbook(j - 1, slot - 1) end)
      return
    end
  end
  engine.stop()
  pending = { slot = 1, kind = "page_base", bars = b.bars, len = b.len, bpm = b.bpm, page = j, peaks = b.peaks,
    gain = b.gain, src = b.src }
  clock.run(function() clock.sleep(0.08); engine.unbook(j - 1, 0) end)
end

local function on_booked(a)
  local j = math.floor(a[1] + 0.5) + 1
  local b = book[j]
  if not b then return end
  b.ready = true
  if not b.peaks then engine.scan(1, j - 1, math.ceil(b.len)) end
end

local function on_wave(a)
  local kind, i, idx, pk = math.floor(a[1] + 0.5), math.floor(a[2] + 0.5), math.floor(a[3] + 0.5), a[4]
  local key = kind .. ":" .. i
  if idx <= 1 then scans[key] = {} end
  local s = scans[key]
  if not s or idx > 65 then return end
  s[idx - 1] = pk
  if idx == 65 then
    scans[key] = nil
    local m = 0
    for x = 1, 64 do m = math.max(m, s[x] or 0) end
    s.max = m
    if kind == 0 then
      local L = loops[i + 1]
      if L then
        L.peaks = s
        L.gain = loop_gain(s, L.src)
        apply_level(i + 1)
        if L.page and book[L.page] then book[L.page].peaks, book[L.page].gain = s, L.gain end
      end
    else
      local b = book[i + 1]
      if b then
        b.peaks = s
        b.gain = loop_gain(s, b.src)
      end
    end
  end
end

local function on_attack(a)
  local id = math.floor(a[1] + 0.5)
  if attacks[id] ~= nil then attacks[id] = unwrap(a[2]) end
end

local function on_ping(a)
  if lat_wait then lat_wait.F = unwrap(a[1]) end
end

local function osc_in(path, args)
  if path == "/filet/rms" then on_rms(args)
  elseif path == "/filet/on" then on_onset(args)
  elseif path == "/filet/turn" then on_turn(args)
  elseif path == "/filet/caught" then on_caught(args)
  elseif path == "/filet/booked" then on_booked(args)
  elseif path == "/filet/wave" then on_wave(args)
  elseif path == "/filet/attack" then on_attack(args)
  elseif path == "/filet/ping" then on_ping(args) end
end

-- ------------------------------------------------------------------------
-- the way back: a click, heard by the microphone

local function measure_latency()
  if input_demo() then say("the demo needs none", 1.5); return end
  if not listening() then say("not listening", 1.5); return end
  clock.run(function()
    lat_wait = { t0 = util.time() }
    quiet_until = util.time() + 0.8
    engine.ping()
    while util.time() - lat_wait.t0 < 0.8 and not lat_wait.heard do clock.sleep(0.02) end
    local w = lat_wait
    lat_wait = nil
    if not (w.F and w.heard) then
      say("not heard: speakers on?", 2)
      return
    end
    local id = ask_attack(w.heard)
    await_attacks({ id }, 0.5)
    local e = attacks[id] or w.heard
    attacks[id] = nil
    local ms = util.clamp(math.floor((e - w.F) / sr * 1000 + 0.5), 0, 300)
    params:set("latency", ms)
    say("the way back: " .. ms .. " ms", 2)
  end)
end

-- ------------------------------------------------------------------------
-- the demo player: a marimba riff, then a bass, then a reed over them, as
-- a player would lay them one after the other; on its own tempo until a
-- loop is caught, then on the loop's clock

local PARTS = {
  { voice = 0, bars = 2, notes = {
    { 0, 57, 1.0, 0.5 }, { 0.5, 64, 0.55, 0.4 }, { 1, 69, 0.75, 0.4 }, { 1.5, 64, 0.5, 0.4 },
    { 2, 72, 0.9, 0.5 }, { 2.75, 71, 0.6, 0.4 }, { 3.5, 64, 0.6, 0.4 },
    { 4, 55, 0.95, 0.5 }, { 4.5, 62, 0.55, 0.4 }, { 5, 67, 0.75, 0.4 }, { 5.5, 62, 0.5, 0.4 },
    { 6, 71, 0.9, 0.5 }, { 6.75, 69, 0.6, 0.4 }, { 7.5, 62, 0.6, 0.4 } } },
  { voice = 1, bars = 4, notes = {
    { 0, 45, 1.0, 0.9 }, { 1.5, 45, 0.55, 0.35 }, { 2, 52, 0.8, 0.5 }, { 3, 48, 0.7, 0.45 },
    { 4, 43, 1.0, 0.9 }, { 5.5, 43, 0.55, 0.35 }, { 6, 50, 0.8, 0.5 }, { 7, 47, 0.7, 0.45 },
    { 8, 45, 1.0, 0.9 }, { 9.5, 45, 0.55, 0.35 }, { 10, 52, 0.8, 0.5 }, { 11, 48, 0.7, 0.45 },
    { 12, 43, 1.0, 0.9 }, { 13, 47, 0.7, 0.4 }, { 14, 50, 0.8, 0.4 }, { 15, 52, 0.75, 0.4 },
    { 15.5, 44, 0.6, 0.3 } } },
  { voice = 2, bars = 4, notes = {
    { 0, 76, 0.8, 1.4 }, { 1.5, 74, 0.6, 0.45 }, { 2, 72, 0.75, 0.9 }, { 3, 71, 0.7, 0.9 },
    { 4, 71, 0.8, 1.4 }, { 5.5, 69, 0.6, 0.45 }, { 6, 67, 0.75, 1.8 },
    { 8, 69, 0.6, 0.45 }, { 8.5, 72, 0.65, 0.45 }, { 9, 76, 0.8, 0.9 }, { 10, 79, 0.85, 0.9 }, { 11, 76, 0.7, 0.9 },
    { 12, 74, 0.8, 1.4 }, { 13.5, 71, 0.6, 0.45 }, { 14, 69, 0.85, 1.8 } } },
}
-- the riff's second bar, now and then
local RUN = { { 4, 55, 0.95, 0.5 }, { 4.5, 62, 0.55, 0.4 }, { 5, 67, 0.75, 0.4 }, { 5.5, 69, 0.6, 0.4 },
  { 6, 71, 0.85, 0.4 }, { 6.5, 72, 0.7, 0.4 }, { 7, 74, 0.75, 0.4 }, { 7.5, 76, 0.8, 0.4 } }
-- warming up, at the very start
local WARM = { { { 0, 57, 0.7, 0.8 }, { 2, 72, 0.6, 0.8 } }, { { 0, 55, 0.7, 0.8 }, { 2, 71, 0.5, 0.5 }, { 3, 69, 0.4, 0.5 } } }
local PENTA = { 69, 72, 74, 76, 79, 81 }

-- the notes of its bar k: { beat in the bar, midi, vel, dur in beats }, a voice
local function demo_bar(k, rnd)
  local p = demo.part
  if k < 0 then return WARM[k + 3], 0 end
  if p > #PARTS then
    -- free phrases on the pentatonic, a bar of playing, a bar of rest
    if k % 2 == 1 then return {}, 2 end
    local out, b = {}, 0
    while b < 4 do
      if rnd() < 0.7 then
        out[#out + 1] = { b, PENTA[math.floor(rnd() * #PENTA) + 1], 0.55 + 0.3 * rnd(), 0.45 }
      end
      b = b + ((rnd() < 0.6) and 0.5 or 1)
    end
    return out, 2
  end
  local part = PARTS[p]
  local m = k % part.bars
  local rep = k // 2
  local src = part.notes
  if p == 1 and m == 1 and rep % 4 == 3 then src = RUN end
  local out = {}
  for _, e in ipairs(src) do
    local b = e[1] - m * 4
    if b >= 0 and b < 4 then out[#out + 1] = { b, e[2], e[3], e[4] } end
  end
  return out, part.voice
end

local function conductor()
  local rnd = rng_new(7)
  while true do
    if woke and input_demo() and listening() then
      demo.playing = true
      local t_bar, bar_s, k
      if clk and playing and clk.T0 then
        bar_s = clk.bar_s
        local from = demo.sched_until or util.time()
        local n = math.ceil((from - 0.05 - clk.T0) / bar_s)
        if bar_time(n) < util.time() then n = math.floor((util.time() - clk.T0) / bar_s) + 1 end
        t_bar = bar_time(n)
        -- its own bars go on counting across the change of clock
        if not demo.off then demo.off = math.max(demo.k_next, 0) - n end
        k = n + demo.off
      else
        demo.off = nil
        bar_s = 60 / DEMO_BPM * 4
        local su = demo.sched_until
        t_bar = (su and su > util.time()) and su or (util.time() + 0.1)
        k = demo.k_next
      end
      demo.k_next = k + 1
      local notes, voice = demo_bar(k, rnd)
      local beat = bar_s / 4
      for _, e in ipairs(notes) do
        local t = t_bar + e[1] * beat + (rnd() - 0.5) * 0.01
        local f, v, d = hz(e[2]), e[3] * (0.9 + 0.2 * rnd()), e[4] * beat
        sched(t, function() engine.note(voice, f, v, d) end)
      end
      demo.sched_until = t_bar + bar_s
      clock.sleep(math.max(0.01, demo.sched_until - LOOK - util.time()))
    else
      demo.playing = false
      demo.sched_until, demo.off = nil, nil
      clock.sleep(0.1)
    end
  end
end

-- ------------------------------------------------------------------------
-- the notebook on disk: only on request

local function ser(v, ind)
  ind = ind or ""
  local t = type(v)
  if t == "number" then return string.format("%.6g", v) end
  if t == "boolean" then return tostring(v) end
  if t == "string" then return string.format("%q", v) end
  if t ~= "table" then return "nil" end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = { "{" }
  for _, k in ipairs(keys) do
    local ks = (type(k) == "string" and k:match("^[%a_][%w_]*$")) and k or ("[" .. ser(k) .. "]")
    out[#out + 1] = ind .. "  " .. ks .. " = " .. ser(v[k], ind .. "  ") .. ","
  end
  out[#out + 1] = ind .. "}"
  return table.concat(out, "\n")
end

local function read_index()
  local f = io.open(DATA .. "notebook.lua", "r")
  if not f then return { version = 1, next = 1, pages = {} } end
  local src = f:read("*a")
  f:close()
  local ok, t = pcall(function() return load(src, "notebook", "t", {})() end)
  if ok and type(t) == "table" and type(t.pages) == "table" then
    t.next = tonumber(t.next) or (#t.pages + 1)
    return t
  end
  return { version = 1, next = 1, pages = {} }
end

local function keep(j)
  local b = book[j]
  if not (b and b.ready) then say("nothing on this page", 1.4); return end
  if b.kept then say("already kept: " .. b.kept, 1.6); return end
  util.make_dir(DATA)
  local idx = read_index()
  local name = string.format("loop-%03d.wav", idx.next)
  while util.file_exists(DATA .. name) do
    idx.next = idx.next + 1
    name = string.format("loop-%03d.wav", idx.next)
  end
  engine.keep(j - 1, math.ceil(b.len), DATA .. name)
  idx.pages[#idx.pages + 1] = { file = name, bars = b.bars, beats = b.beats, bpm = b.bpm, len = math.ceil(b.len), sr = sr,
    src = b.src }
  idx.next = idx.next + 1
  local f = io.open(DATA .. "notebook.lua", "w")
  if f then
    f:write("return " .. ser(idx) .. "\n")
    f:close()
  end
  b.kept = name
  say("kept: " .. name, 1.8)
end

-- the pages kept, back in the notebook at the start (the latest eight)
local function load_notebook()
  local idx = read_index()
  local first = math.max(1, #idx.pages - NB + 1)
  local j = 0
  for k = first, #idx.pages do
    local e = idx.pages[k]
    if type(e) == "table" and type(e.file) == "string" and tonumber(e.len) and util.file_exists(DATA .. e.file) then
      j = j + 1
      book[j] = { bars = tonumber(e.bars) or 1, beats = tonumber(e.beats) or 4, bpm = tonumber(e.bpm) or 100,
        len = tonumber(e.len), src = tonumber(e.src), kept = e.file, ready = false }
      engine.recall(j - 1, math.floor(tonumber(e.len)), DATA .. e.file)
    end
  end
  if j > 0 then sel_page = j end
end

-- ------------------------------------------------------------------------
-- the screen

local function view_state()
  local now = util.time()
  local d = { page = page, t = now, rt = rt_now(), listening = listening(), demo = input_demo(),
    level = level_now, hist = hist, onsets = onsets, playing = playing, woke = woke,
    sel_loop = sel_loop, sel_page = sel_page, book = book, nb = NB, k1 = k1,
    live_bpm = live_bpm, live_conf = live_conf, demo_on = demo.playing,
    replacing = replacing(), tempo_fixed = params:get("tempo") ~= TEMPO_HEARD and params:get("tempo") or nil,
    bars_opt = params:get("bars"), beats = beats() }
  if clk then
    d.clk = { bpm = clk.bpm, bars = clk.bars, beats = clk.beats }
    -- the bar lines heard lately, for the stream
    if clk.T0 and playing then
      local lines, n = {}, clk.n_last or 0
      for m = n - 12, n + 1 do
        local h = heard(m)
        if h > d.rt - 30 and h <= d.rt then lines[#lines + 1] = h end
      end
      d.bar_lines = lines
    end
  end
  d.loops = {}
  for i = 1, NL do
    local L = loops[i]
    if L then
      d.loops[i] = { k = L.k, bars = L.bars, muted = L.muted, peaks = L.peaks, phase = loop_phase(i),
        born = L.born, gain = L.gain, level = params:get("l" .. i .. "_level"), pan = params:get("l" .. i .. "_pan") }
    end
  end
  if cast then
    d.cast = { t = now - cast.t0, a = cast.a, b = cast.b, slot = cast.slot, waiting = pending ~= nil }
    if d.cast.t > 2.5 and not pending then cast = nil end
  end
  if catching then d.catching = { t = now - catching.t0, what = catching.what } end
  if msg and now < msg_until then d.msg = msg end
  return d
end

function redraw()
  if splashing() then
    Splash.draw(util.time() - splash_t0)
    screen.update()
    return
  end
  View.draw(view_state())
  screen.update()
end

-- ------------------------------------------------------------------------
-- the grid: eight rows, each of them two keys high on a grid of sixteen

local function grid_redraw()
  if not g then return end
  local cols, rows = grid_size()
  local h = math.max(1, rows // 8)
  local function led(x, row, l)
    for y = (row - 1) * h + 1, row * h do g:led(x, y, l) end
  end
  g:all(0)
  if splashing() then
    local t = util.time() - splash_t0
    for x = 1, cols do
      for y = 1, rows do
        -- drawn on sixteen by eight, whatever the grid's size
        local gx, gy = (x - 0.5) * 16 / cols + 0.5, (y - 0.5) * 8 / rows + 0.5
        local w = math.sin(gx * 0.7 - t * 5 + math.sin(gy * 0.9 + t)) * 0.5 + 0.5
        g:led(x, y, math.floor(w * w * 6 * util.clamp(Splash.DUR - t, 0, 1)))
      end
    end
  else
    for i = 1, NL do
      local L = loops[i]
      if L then
        local per = 64 // cols                 -- peaks to a key
        for x = 1, cols do
          local pk = 0.2
          if L.peaks then
            pk = 0
            for q = (x - 1) * per + 1, x * per, 4 do pk = math.max(pk, L.peaks[q] or 0) end
            pk = pk / math.max(L.peaks.max or 0, 1e-4)
          end
          led(x, i, L.muted and 1 or util.clamp(2 + math.floor(pk * 7), 2, 9))
        end
        local ph = loop_phase(i)
        if ph and not L.muted then led(math.floor(ph * cols) + 1, i, 15) end
      end
    end
    for j = 1, NB do
      if book[j] then led(j, 6, (j == sel_page) and 12 or (book[j].kept and 7 or 4)) end
    end
    local lv = catching and 15 or (pending and 10 or 3)
    for x = 1, cols do led(x, 8, lv) end
  end
  g:refresh()
end

local function toggle_mute(i)
  local L = loops[i]
  if not L then return end
  L.muted = not L.muted
  apply_level(i)
end

local function grid_key(x, y, z)
  if z == 1 and skip_splash() then return end
  if z ~= 1 then return end
  woke = true
  local _, rows = grid_size()
  local row = (y - 1) // math.max(1, rows // 8) + 1
  if row <= NL then toggle_mute(row)
  elseif row == 6 and x <= NB then sel_page = x; bring_back(x)
  elseif row == 8 then catch_now() end
end

-- ------------------------------------------------------------------------
-- keys and encoders

local function drop_last()
  local best
  for i = 1, NL do
    if loops[i] and (not best or loops[i].born > loops[best].born) then best = i end
  end
  if not best then return end
  if count_loops() == 1 then
    let_go()
    say("let go", 1.2)
  else
    stop_loop(best)
    say("loop " .. best .. " dropped", 1.2)
  end
end

local function stop_go()
  if not clk then
    if input_demo() and not woke then return end
    say("nothing caught yet: K3", 1.4)
    return
  end
  if playing then
    engine.stop()
    playing = false
    say("loops stopped", 1)
  else
    new_clock(clk.base, clk.bars, clk.bpm)
    for i = 1, NL do if loops[i] then start_loop(i) end end
    say("loops", 1)
  end
end

function key(n, z)
  if n == 1 then k1 = (z == 1); return end
  if z == 1 and skip_splash() then return end
  if z ~= 1 then return end
  local first = not woke
  woke = true
  if first and input_demo() then
    say("the demo plays: K3 when you like it", 2.6)
    return
  end
  if n == 2 then
    if k1 then drop_last() else stop_go() end
  elseif n == 3 then
    if page == 1 then
      if k1 then let_go(); say("let go", 1.2) else catch_now() end
    elseif page == 2 then
      if loops[sel_loop] then
        if k1 then
          if count_loops() == 1 then let_go() else stop_loop(sel_loop) end
          say("loop " .. sel_loop .. " dropped", 1.2)
        else
          toggle_mute(sel_loop)
        end
      end
    else
      if k1 then keep(sel_page) else bring_back(sel_page) end
    end
  end
end

function enc(n, d)
  if skip_splash() then return end
  woke = true
  if n == 1 then
    page = util.clamp(page + d, 1, 3)
    return
  end
  if page == 1 then
    if n == 2 then
      if k1 then
        params:delta("beats", d)
      else
        local t = params:get("tempo")
        if t == TEMPO_HEARD and d > 0 then
          params:set("tempo", math.floor(((clk and clk.bpm) or live_bpm or 100) + 0.5))
        else
          params:delta("tempo", d)
        end
      end
    elseif n == 3 then
      params:delta("bars", d)
    end
  elseif page == 2 then
    if n == 2 then
      sel_loop = util.clamp(sel_loop + d, 1, NL)
    elseif n == 3 then
      if k1 then params:delta("l" .. sel_loop .. "_pan", d) else params:delta("l" .. sel_loop .. "_level", d) end
    end
  else
    if n == 2 then sel_page = util.clamp(sel_page + d, 1, NB) end
  end
end

-- ------------------------------------------------------------------------
-- parameters

local function add_params()
  params:add_separator("filet", "filet")
  params:add_number("tempo", "tempo", TEMPO_HEARD, 240, TEMPO_HEARD, function(p)
    local v = p:get()
    return (v == TEMPO_HEARD) and "heard" or (v .. " bpm")
  end)
  params:add_number("beats", "beats a bar", 2, 9, 4)
  params:add_option("bars", "loop length", { "the best", "1 bar", "2 bars", "4 bars", "8 bars" }, 1)

  params:add_separator("filet_ear", "listening")
  params:add_option("listening", "listening", { "off", "on" }, 2)
  params:set_action("listening", function() update_listening() end)
  params:add_option("input", "listen to", { "the microphone", "the demo player" }, 1)
  params:set_action("input", function() update_listening() end)
  params:add_option("monitor", "you listen on", { "speakers", "headphones" }, 1)
  params:add_number("latency", "the way back (ms)", 0, 300, 30)
  params:add_trigger("latency_measure", "measure the way back")
  params:set_action("latency_measure", function() measure_latency() end)
  params:add_control("micgain", "mic gain", controlspec.new(0.25, 8, "exp", 0, 1, "x"))
  params:set_action("micgain", function(v) engine.micgain(v) end)
  params:add_control("sens", "sensitivity", controlspec.new(0, 100, "lin", 1, 60, "%"))
  params:set_action("sens", function(v) engine.thresh(0.6 - 0.45 * v / 100) end)
  params:add_control("demo_level", "demo player level", controlspec.new(0, 1.5, "lin", 0.01, 1))
  params:set_action("demo_level", function(v) engine.demo_level(v) end)

  params:add_separator("filet_loops", "loops")
  local PANS = { 0, -30, 30, 0 }
  for i = 1, NL do
    params:add_control("l" .. i .. "_level", "loop " .. i .. " level", controlspec.new(-30, 6, "lin", 0.5, 0, "dB", 0.5 / 36))
    params:set_action("l" .. i .. "_level", function() apply_level(i) end)
    params:add_control("l" .. i .. "_pan", "loop " .. i .. " pan", controlspec.new(-100, 100, "lin", 1, PANS[i], "", 2 / 200))
    params:set_action("l" .. i .. "_pan", function() apply_level(i) end)
  end

  params:add_separator("filet_fx", "effects")
  params:add_control("space", "reverb", controlspec.new(0, 1, "lin", 0.01, 0.25))
  params:set_action("space", function(v) engine.space(v) end)
  params:add_control("reverb_size", "reverb size", controlspec.new(0, 100, "lin", 1, 55, "%"))
  params:set_action("reverb_size", function(v) engine.fx("room", 0.05 + 0.9 * v / 100) end)
  params:add_control("comp", "compression", controlspec.new(0, 100, "lin", 1, 25, "%"))
  params:set_action("comp", function(v) engine.fx("comp", v / 100) end)
  params:add_control("bass_eq", "bass", controlspec.new(-12, 12, "lin", 0.5, 0, "dB"))
  params:set_action("bass_eq", function(v) engine.fx("bass", v) end)
  params:add_control("treble", "treble", controlspec.new(-12, 12, "lin", 0.5, 0, "dB"))
  params:set_action("treble", function(v) engine.fx("treble", v) end)
  params:add_control("level", "level", controlspec.new(0, 1.5, "lin", 0.01, 1))
  params:set_action("level", function(v) engine.level(v) end)
end

-- ------------------------------------------------------------------------

function init()
  splash_t0 = util.time()
  add_params()
  loading = true
  if util.file_exists(DATA .. "params.pset") then params:read(DATA .. "params.pset") end
  params:bang()
  loading = false
  update_listening()
  g.key = grid_key
  osc.event = osc_in
  clock.run(dispatcher)
  clock.run(conductor)
  clock.run(function()
    clock.sleep(0.3)
    load_notebook()
  end)
  clock.run(function()
    while true do
      clock.sleep(1 / 30)
      local ok, err = pcall(function()
        redraw()
        grid_redraw()
        -- the tempo heard, for the screen, before anything is caught
        local now = util.time()
        if not clk and now - live_at > 1 then
          live_at = now
          live_bpm, live_conf = C.tempo(onsets, rt_now(), 12)
        end
      end)
      if not ok then print("filet: " .. tostring(err)) end
    end
  end)
  say(input_demo() and "any key: the demo plays" or "listening... play, then K3", Splash.DUR + 4)
end

function cleanup()
  util.make_dir(DATA)
  params:write(DATA .. "params.pset")
  osc.event = nil
end
