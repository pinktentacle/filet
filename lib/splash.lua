-- the opening: notes glint on a flowing stream; a net drops on them,
-- closes, and is hauled up; its knots fly off to become the title, and the
-- stream goes on under it. Silent; any key skips it.

local Title = include("lib/title")

local S = {}

S.DUR = 3.3
local WORD = "filet"
local SC = 3
local TY = 4                    -- the title's ascender line
local NX = 64                   -- the net's centre, across
local NR = 13                   -- its radius
local DROP0, DROP1 = 0.45, 1.1
local HAUL0, HAUL1 = 1.35, 1.85
local FLY0, FLY = 1.8, 0.45
local SUB0 = 2.35
local WATER = { 47, 53 }

local function ease(x) x = util.clamp(x, 0, 1); return 1 - (1 - x) ^ 3 end
local function lv(x) return util.clamp(math.floor(x + 0.5), 0, 15) end

-- the same scatter every time
local function hash(i, k)
  local h = math.sin(i * 12.9898 + k * 78.233) * 43758.5453
  return h - math.floor(h)
end

local cells, x0, knots, glints
local function layout()
  if cells then return end
  cells = Title.cell_list(WORD, SC)
  x0 = math.floor(64 - Title.cells(WORD) * SC / 2)
  -- the net's knots, on a diamond lattice, relative to its centre
  knots = {}
  for u = -6, 6 do
    for v = -6, 6 do
      local x, y = (u - v) * 3, (u + v) * 3
      if x * x + y * y <= (NR - 1) ^ 2 then knots[#knots + 1] = { x, y } end
    end
  end
  for n, c in ipairs(cells) do
    c.k = knots[(n * 7) % #knots + 1]
    c.t = FLY0 + (c[1] / (Title.cells(WORD) * SC)) * 0.25 + hash(n, 1) * 0.08
  end
  glints = {}
  for i = 1, 9 do
    local x = 14 + (i - 1) * 12.5 + hash(i, 2) * 5
    glints[i] = { x = x, t_on = 0.05 + hash(i, 3) * 0.4, caught = math.abs(x - NX) < NR - 2 }
  end
end

local function water_y(k, x, t, calm)
  return WATER[k] + math.sin(x * 0.075 + t * 3.2 + k * 1.7) * 1.6 * (1 - 0.6 * calm)
end

-- where the net is: its centre's height and how closed it is (0-1)
local function net_at(t)
  if t < DROP0 then return -20, 0 end
  if t < DROP1 then return -20 + (WATER[1] - 2 + 20) * ease((t - DROP0) / (DROP1 - DROP0)), 0 end
  if t < HAUL0 then return WATER[1] - 2, ease((t - DROP1) / (HAUL0 - DROP1)) end
  local u = ease((t - HAUL0) / (HAUL1 - HAUL0))
  return (WATER[1] - 2) + (TY + 12 - (WATER[1] - 2)) * u, 1
end

function S.draw(t)
  layout()
  screen.clear()
  screen.line_width(1)
  local fade = 1
  if t > S.DUR - 0.4 then fade = util.clamp((S.DUR - t) / 0.4, 0, 1) end
  local calm = util.clamp((t - SUB0) / 0.6, 0, 1)
  -- the stream
  for k = 1, 2 do
    screen.level(lv((k == 1 and 5 or 3) * fade))
    for x = 0, 128, 4 do
      local y = water_y(k, x, t, calm)
      if x == 0 then screen.move(x, y) else screen.line(x, y) end
    end
    screen.stroke()
  end
  local ny, close = net_at(t)
  local r = NR * (1 - 0.25 * close)
  local squeeze = 1 - 0.25 * close
  -- the notes glinting on it; the caught ones go up with the net
  for i, gl in ipairs(glints) do
    if t > gl.t_on then
      local x, y = gl.x, water_y(1, gl.x, t, calm) - 1.5
      local l = 6 + 9 * (0.5 + 0.5 * math.sin(t * 9 + i))
      if gl.caught and t > DROP1 then
        x = NX + (gl.x - NX) * squeeze
        y = math.min(y, ny + (y - (WATER[1] - 2)) * 0.6)
        if t > FLY0 then l = l * util.clamp(1 - (t - FLY0) / 0.3, 0, 1) end
      end
      screen.level(lv(l * fade))
      screen.rect(math.floor(x), math.floor(y), 2, 1)
      screen.fill()
    end
  end
  -- the net: a hoop and its mesh (its knots, until they fly)
  if ny > -18 and t < FLY0 + FLY then
    local nl = util.clamp(1 - (t - FLY0) / FLY, 0, 1)
    screen.level(lv(10 * nl * fade))
    screen.move(NX + r, ny)
    screen.circle(NX, ny, r)
    screen.stroke()
    -- the mesh: diagonals through the knots, clipped to the hoop
    screen.level(lv(3 * nl * fade))
    for k = -4, 4 do
      for sgn = -1, 1, 2 do
        local c = k * 6 * squeeze
        local dd = r * r * 2 - c * c
        if dd > 0 then
          local q = math.sqrt(dd)
          local y1, y2 = (-c * sgn - q) / 2, (-c * sgn + q) / 2
          screen.move(NX + c + sgn * y1, ny + y1)
          screen.line(NX + c + sgn * y2, ny + y2)
        end
      end
    end
    screen.stroke()
    screen.level(lv(8 * nl * fade))
    for _, kn in ipairs(knots) do
      local x, y = NX + kn[1] * squeeze, ny + kn[2] * squeeze
      screen.rect(math.floor(x), math.floor(y), 1, 1)
    end
    screen.fill()
    -- the rope
    screen.level(lv(3 * nl * fade))
    screen.move(NX, ny - r)
    screen.line(NX, 0)
    screen.stroke()
  end
  -- the knots fly to the title's cells
  for _, c in ipairs(cells) do
    local u = (t - c.t) / FLY
    if u > 0 then
      local e = ease(u)
      local _, cl = net_at(c.t)
      local sq = 1 - 0.25 * cl
      local hy = select(1, net_at(c.t))
      local fx, fy = NX + c.k[1] * sq, hy + c.k[2] * sq
      local tx, ty = x0 + c[1], TY + c[2]
      local x = fx + (tx - fx) * e
      local y = fy + (ty - fy) * e - math.sin(e * math.pi) * 6
      local sz = (u >= 1) and SC or math.max(1, math.floor(SC * e + 0.5))
      screen.level(lv(((u >= 1) and 15 or 9 + 6 * e) * fade))
      screen.rect(math.floor(x + 0.5), math.floor(y + 0.5), sz, sz)
      screen.fill()
    end
  end
  -- the line under it
  if t > SUB0 then
    screen.font_face(1)
    screen.font_size(8)
    screen.level(lv(util.clamp((t - SUB0) / 0.35, 0, 1) * 10 * fade))
    screen.move(64, 63)
    screen.text_center("nothing you play is lost")
  end
end

return S
