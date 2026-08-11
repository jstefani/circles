-- libCircles.lua by @jakecarter
-- libCircles is a circle sequencer. Clients can add circles to the system, when two circles touch a random one is chosen to burst. When it bursts it calls a handler that the client sets.
-- Public API:
--  Properties:
--   p - cursor position. contains x and y properties. defaults to center of screen
--   shouldBurstOnScreenEdge - bool flag indicating whether a circle should burst if it touches a screen edge. defaults to false
--   handleCircleBurst - function handler that is called when a circle bursts. defaults to nil
--  Functions:
--   addCircle(x, y) - adds a circle to the system and returns its index. x and y are optional. if they are omitted, a cirlce will be added at p.x, p.y
--   removeCircle(index) - removes the circle at the given index. index is optional. if it is omitted, the last circle will be removed
--   removeCircleAt(p) - removes circle at the given point, where point is any point inside the circle. p is optional, defaults to the cursor position 
--   removeAllCircles() - removes all circles
--   forEachCirlce(handler) - iterates through each circle calling the handler passing in the current circle
--   updateCircles() - increments each circle's size and runs collision detection
--   updateCursor(dx, dy) - updates p with the given x, y deltas
--   getState() - serializable snapshot of circles + cursor (for PSET save)
--   setState(state) - restore from getState() snapshot (for PSET load)
--   circleAt(p) - first circle containing p (default cursor), or nil
--   randomCircle() - random circle, or nil if empty
--   circleCount() - number of circles
--   wiggleCircle(c, amount) - random position nudge for one circle (clamped on screen)
--   pickCirclesFraction(fraction) - pick that fraction of circles (refs); rest stay protected
--   relocateCircles(list) - move given circle refs to new random positions; returns count moved
--   relocateFraction(fraction) - pick + relocate once (no sticky subset)

local math_helpers = include("lib/math_helpers")
math.randomseed(os.time())

local libCircles = {}

libCircles.p = {}
libCircles.burst_types = { random = 1, deterministic = 2 }
libCircles.shouldBurstOnScreenEdge = false
libCircles.burst_type = libCircles.burst_types.random
libCircles.screen_width = 128
libCircles.screen_height = 64


function libCircles.reset()
  libCircles._circles = {}
  
  libCircles.p = {}
  libCircles.p.x = libCircles.screen_width/2
  libCircles.p.y = libCircles.screen_height/2
  
  libCircles.handleCircleBurst = nil
end
libCircles.reset()
  
--- adds a new circle at x, y and returns its index
-- @param x the x position. optional, defaults to p.x
-- @param y the y position. optional, defaults to p.y
function libCircles.addCircle(x, y)
  x = x or libCircles.p.x
  y = y or libCircles.p.y
  
  local c = {}
  c.x = x
  c.y = y
  c.r = 1
  table.insert(libCircles._circles, c)
  
  return #libCircles._circles
end	

--- removes the circle at the given index and returns the circle it removes
-- @param index the index of the circle to remove. optional, defaults to the index of the last circle that was added
function libCircles.removeCircle(index)
  index = index or #libCircles._circles
  
  return table.remove(libCircles._circles, index)
end

-- removes the first circle found that contains p and returns the circle it removes
-- @param p point contained within the circle to remove
function libCircles.removeCircleAt(p)
  p = p or libCircles.p
  local removedCircle = nil
  
  for i=1,#libCircles._circles do
    local c = libCircles._circles[i]
    if libCircles._isPointInCircle(p, c) then
      removedCircle = libCircles.removeCircle(i)
      break
    end
  end
  
  return removedCircle
end

--- removes all circles
function libCircles.removeAllCircles()
  libCircles._circles = {}
end

--- iterates over each circle calling handler
-- @param handler the handler to call. handler will be passed a circle which contains x, y and r properties
function libCircles.forEachCircle(handler)
  if handler ~= nil then
    for i=1,#libCircles._circles do
      local c = libCircles._circles[i]
      handler(c)
    end
  end
end

--- updates the circles and performs collision detection
function libCircles.updateCircles()
  libCircles._growCircles()
  local circlesToBurst = libCircles._detectCollisions()
  for k,v in pairs(circlesToBurst) do
    libCircles._notifyOfCircleBurst(k)
    k.r = 1
  end
end

--- updates the cursor using the x and y deltas. these values are clamped to ensure the cursor stays on screen
-- @param dx The x delta that is added to p.x
-- @param dy The y delta that is added to p.y
function libCircles.updateCursor(dx, dy)
  libCircles.p.x = math_helpers.clamp(libCircles.p.x + dx, 0, libCircles.screen_width-1)
  libCircles.p.y = math_helpers.clamp(libCircles.p.y + dy, 0, libCircles.screen_height-1)
end

--- returns a serializable snapshot of circles + cursor (for PSET save)
function libCircles.getState()
  local circles = {}
  for i = 1, #libCircles._circles do
    local c = libCircles._circles[i]
    circles[i] = { x = c.x, y = c.y, r = c.r }
  end
  return {
    circles = circles,
    cursor = { x = libCircles.p.x, y = libCircles.p.y }
  }
end

--- restores circles + cursor from a getState() snapshot (for PSET load)
-- @param state table from getState(), or nil to no-op
function libCircles.setState(state)
  if state == nil then return end

  libCircles._circles = {}
  if state.circles then
    for i = 1, #state.circles do
      local c = state.circles[i]
      table.insert(libCircles._circles, {
        x = c.x,
        y = c.y,
        r = c.r or 1
      })
    end
  end

  if state.cursor then
    libCircles.p.x = state.cursor.x or libCircles.p.x
    libCircles.p.y = state.cursor.y or libCircles.p.y
  end
end

--- number of active circles
function libCircles.circleCount()
  return #libCircles._circles
end

--- returns true if c is still in the circle list
function libCircles.hasCircle(c)
  if c == nil then return false end
  for i = 1, #libCircles._circles do
    if libCircles._circles[i] == c then return true end
  end
  return false
end

--- first circle that contains p (default: cursor), or nil
function libCircles.circleAt(p)
  p = p or libCircles.p
  for i = 1, #libCircles._circles do
    local c = libCircles._circles[i]
    if libCircles._isPointInCircle(p, c) then
      return c
    end
  end
  return nil
end

--- a random circle, or nil if none
function libCircles.randomCircle()
  local n = #libCircles._circles
  if n == 0 then return nil end
  return libCircles._circles[math.random(n)]
end

--- random on-screen nudge of one circle's position (radius unchanged)
-- @param c circle table
-- @param amount max pixels per axis (default 3)
function libCircles.wiggleCircle(c, amount)
  if c == nil then return end
  amount = amount or 3
  if amount < 1 then amount = 1 end
  c.x = math_helpers.clamp(
    c.x + math.random(-amount, amount),
    0,
    libCircles.screen_width - 1
  )
  c.y = math_helpers.clamp(
    c.y + math.random(-amount, amount),
    0,
    libCircles.screen_height - 1
  )
end

--- pick about `fraction` of circles (returns list of circle refs).
-- used to lock a movable subset for the duration of a modifier hold.
-- @param fraction 0..1 (e.g. 2/3)
function libCircles.pickCirclesFraction(fraction)
  local n = #libCircles._circles
  if n == 0 then return {} end

  fraction = fraction or (2 / 3)
  local n_move = math.floor(n * fraction + 0.5)
  if n_move < 1 then n_move = 1 end
  if n_move > n then n_move = n end

  local idx = {}
  for i = 1, n do idx[i] = i end
  for i = n, 2, -1 do
    local j = math.random(i)
    idx[i], idx[j] = idx[j], idx[i]
  end

  local picked = {}
  for i = 1, n_move do
    picked[i] = libCircles._circles[idx[i]]
  end
  return picked
end

--- move given circle refs to new random on-screen positions (skips removed).
-- @param list array of circle tables
-- @return number moved
function libCircles.relocateCircles(list)
  if list == nil then return 0 end
  local moved = 0
  for i = 1, #list do
    local c = list[i]
    if libCircles.hasCircle(c) then
      c.x = math.random(0, libCircles.screen_width - 1)
      c.y = math.random(0, libCircles.screen_height - 1)
      moved = moved + 1
    end
  end
  return moved
end

--- pick + relocate about `fraction` of circles once (no sticky subset).
-- @param fraction 0..1 (e.g. 2/3)
function libCircles.relocateFraction(fraction)
  return libCircles.relocateCircles(libCircles.pickCirclesFraction(fraction))
end

--[[ 
Private Helpers
--]]

function libCircles._growCircles()
  for i=1,#libCircles._circles do
    local c = libCircles._circles[i]
    c.r = c.r + 1
  end	
end

function libCircles._detectCollisions()
  local circlesToBurst = {}
  
  for i=1,#libCircles._circles do
    local c1 = libCircles._circles[i]
    if libCircles._isCircleTooBig(c1) then
      circlesToBurst[c1] = true
    else
      for j=i+1,#libCircles._circles do
        local c2 = libCircles._circles[j]
        
        if libCircles._isCircleTooBig(c2) then
          circlesToBurst[c2] = true
        elseif libCircles._areCirclesTouching(c1, c2) then
          if libCircles.burst_type == libCircles.burst_types.random then
            if math.random(2) == 1 and circlesToBurst[c1] ~= true then
              circlesToBurst[c1] = true
            else
              circlesToBurst[c2] = true
            end
          elseif libCircles.burst_type == libCircles.burst_types.deterministic then
            if c1.r > c2.r then
              circlesToBurst[c1] = true
            else
              circlesToBurst[c2] = true
            end
          end
        end
      end 
    end    
  end
  
  return circlesToBurst
end

function libCircles._notifyOfCircleBurst(c)
  if libCircles.handleCircleBurst ~= nil then
    libCircles.handleCircleBurst(c)
  end
end

function libCircles._isCircleTooBig(c)
  if libCircles.shouldBurstOnScreenEdge then
    local top = c.y - c.r
    local right = c.x + c.r
    local bottom = c.y + c.r
    local left = c.x - c.r
    
    return top < 0 or right > libCircles.screen_width or bottom > libCircles.screen_height or left < 0
  else 
    return c.r > libCircles.screen_height
  end
end

function libCircles._areCirclesTouching(c1, c2)
  local distSq = (c1.x - c2.x) * (c1.x - c2.x) + (c1.y - c2.y) * (c1.y - c2.y)
  local radSumSq = (c1.r + c2.r) * (c1.r + c2.r)
  
  if distSq == radSumSq then
    return true
  elseif distSq > radSumSq then
    return false
  else
    return true
  end
end

function libCircles._isPointInCircle(p, c)
  local d = (p.x - c.x)^2 + (p.y - c.y)^2
  return d <= (c.r^2)
end

return libCircles
