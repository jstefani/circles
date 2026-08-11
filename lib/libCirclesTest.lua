-- `include` is not a standard part of Lua. It is provided by the norns runtime.
-- Resolve paths relative to this test file so it runs off-device.
local test_dir = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./")
if (_G["include"] == nil) then
  include = function(path)
    return dofile(test_dir .. "../" .. path .. ".lua")
  end
end

local libc = dofile(test_dir .. "libCircles.lua")

-- test default values
assert(libc ~= nil)
assert(libc.p.x == 64 and libc.p.y == 32)
assert(#libc._circles == 0)

-- test add circle with default values
libc.addCircle()
assert(#libc._circles == 1)
assert(libc._circles[1].r == 1)

-- test update
libc.updateCircles()
assert(libc._circles[1].r == 2)

-- test remove all circles
libc.removeAllCircles()
assert(#libc._circles == 0)

-- test add circle with given values
libc.addCircle(10, 20)
assert(#libc._circles == 1)
assert(libc._circles[1].x == 10)
assert(libc._circles[1].y == 20)

-- test reset
libc.handleCircleBurst = function(circle) end
assert(libc.handleCircleBurst ~= nil)
libc.reset()
assert(libc.p.x == 64 and libc.p.y == 32)
assert(#libc._circles == 0)
assert(libc.handleCircleBurst == nil)

-- test burst
libc.burst_type = 1
libc.p.x = 30
libc.addCircle()
libc.p.x = 40
libc.addCircle()
assert(#libc._circles == 2)
assert(libc._circles[1].r == 1)
assert(libc._circles[2].r == 1)

libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
assert(libc._circles[1].r == 4)
assert(libc._circles[2].r == 4)

-- a random circle will burst. we don't know which one. assert that only 1 of them has burst.
local burstCount = 0
libc.handleCircleBurst = function(circle)
  assert(circle.r == 5)
  burstCount = burstCount + 1
end
libc.updateCircles()
assert((libc._circles[1].r == 1 and libc._circles[2].r == 5) or (libc._circles[1].r == 5 and libc._circles[2].r == 1))
assert(burstCount == 1)
libc.reset()

-- test deterministic burst. bigger bubble should burst
libc.burst_type = libc.burst_types.deterministic
assert(#libc._circles == 0)
local c1Index = libc.addCircle(30, 0)
libc.updateCircles()
libc.addCircle(40, 0)
assert(#libc._circles == 2)
assert(libc._circles[1].r == 2)
assert(libc._circles[2].r == 1)

libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
burstCount = 0
libc.handleCircleBurst = function(circle)
  assert(circle == libc._circles[c1Index])
  assert(circle.r == 6)
  burstCount = burstCount + 1
end
libc.updateCircles()
assert(libc._circles[1].r == 1 and libc._circles[2].r == 5)
assert(burstCount == 1)
libc.reset()
libc.burst_type = libc.burst_types.random

-- test keeping cursor on screen: lower bound
libc.p.x = 0
libc.p.y = 0
libc.updateCursor(-1,-1)
assert(libc.p.x == 0)
assert(libc.p.y == 0)

-- test keeping cursor on screen: upper bound
libc.p.x = 128
libc.p.y = 64
libc.updateCursor(1,1)
assert(libc.p.x == 128-1)
assert(libc.p.y == 64-1)

-- test 3 circles colliding
libc.reset()
libc.addCircle(10, 32)
libc.addCircle(20, 32)
libc.addCircle(30, 32)
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
libc.forEachCircle(function(c)
  assert(c.r == 4)
end)

-- ensure that at least 2 of them burst
local burstCount = 0
libc.handleCircleBurst = function(circle)
  burstCount = burstCount + 1
end
libc.updateCircles()
assert(burstCount == 2, "expected burstCount of 2 but got " .. burstCount)
libc.reset()

-- test remove circle at
libc.addCircle(10, 10)
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
libc.updateCircles()
assert(libc._circles[1].r == 10)
local p = {}
p.x = 10
p.y = 10
assert(libc._isPointInCircle(p, libc._circles[1]))
p.x = 15
p.y = 10
assert(libc._isPointInCircle(p, libc._circles[1]))
p.x = 22
p.y = 10
assert(not libc._isPointInCircle(p, libc._circles[1]))
p.x = 22
p.y = 5
assert(not libc._isPointInCircle(p, libc._circles[1]))
p.x = 9
p.y = 4
assert(libc._isPointInCircle(p, libc._circles[1]))
p.x = 1
p.y = 1
assert(not libc._isPointInCircle(p, libc._circles[1]))
p.x = 20
p.y = 10
assert(libc._isPointInCircle(p, libc._circles[1]))
p.x = -1
p.y = 10
assert(not libc._isPointInCircle(p, libc._circles[1]))

-- test getState / setState (PSET persistence)
libc.reset()
libc.p.x = 12
libc.p.y = 34
libc.addCircle(10, 20)
libc.addCircle(50, 40)
libc._circles[1].r = 7
libc._circles[2].r = 3
local state = libc.getState()
assert(#state.circles == 2)
assert(state.circles[1].x == 10 and state.circles[1].y == 20 and state.circles[1].r == 7)
assert(state.circles[2].x == 50 and state.circles[2].y == 40 and state.circles[2].r == 3)
assert(state.cursor.x == 12 and state.cursor.y == 34)

libc.reset()
assert(#libc._circles == 0)
libc.setState(state)
assert(#libc._circles == 2)
assert(libc._circles[1].x == 10 and libc._circles[1].y == 20 and libc._circles[1].r == 7)
assert(libc._circles[2].x == 50 and libc._circles[2].y == 40 and libc._circles[2].r == 3)
assert(libc.p.x == 12 and libc.p.y == 34)

libc.setState(nil) -- no-op
assert(#libc._circles == 2)

-- test circleAt / randomCircle / wiggle / relocateFraction
libc.reset()
assert(libc.circleAt() == nil)
assert(libc.randomCircle() == nil)
assert(libc.relocateFraction(2/3) == 0)
assert(libc.circleCount() == 0)

libc.addCircle(10, 10)
libc._circles[1].r = 5
libc.p.x = 10
libc.p.y = 10
assert(libc.circleAt() == libc._circles[1])
libc.p.x = 100
assert(libc.circleAt() == nil)
assert(libc.randomCircle() == libc._circles[1])

local c = libc._circles[1]
local ox, oy = c.x, c.y
libc.wiggleCircle(c, 2)
assert(c.x >= 0 and c.x < libc.screen_width)
assert(c.y >= 0 and c.y < libc.screen_height)

libc.reset()
for i = 1, 6 do libc.addCircle(i * 10, 20) end
local before = {}
for i = 1, 6 do before[i] = { x = libc._circles[i].x, y = libc._circles[i].y } end
local moved = libc.relocateFraction(2/3)
assert(moved == 4) -- round(6 * 2/3) = 4
local changed = 0
for i = 1, 6 do
  if libc._circles[i].x ~= before[i].x or libc._circles[i].y ~= before[i].y then
    changed = changed + 1
  end
end
assert(changed == 4)

-- sticky subset: same pick relocates only those circles across calls
libc.reset()
for i = 1, 6 do libc.addCircle(i * 10, 20) end
local targets = libc.pickCirclesFraction(2/3)
assert(#targets == 4)
local protected = {}
for i = 1, 6 do
  local c = libc._circles[i]
  local is_target = false
  for j = 1, #targets do
    if targets[j] == c then is_target = true; break end
  end
  if not is_target then
    protected[#protected + 1] = { c = c, x = c.x, y = c.y }
  end
end
assert(#protected == 2)
libc.relocateCircles(targets)
libc.relocateCircles(targets)
for i = 1, #protected do
  assert(protected[i].c.x == protected[i].x)
  assert(protected[i].c.y == protected[i].y)
end

print("all tests passed!")
