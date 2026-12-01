-- Magius agent bridge: a remote interface the agent drives over RCON.
-- Honest play model: every build/craft is paid for out of the agent character's
-- own inventory. Only the clicking is bypassed.

local A = {}

local function S() return game.surfaces[1] end

local function logev(kind, data)
  storage.events = storage.events or {}
  data.kind = kind
  data.t = game.tick
  storage.events[#storage.events + 1] = data
  if #storage.events > 5000 then table.remove(storage.events, 1) end
end

local function body()
  if storage.body and storage.body.valid then return storage.body end
  local s = S()
  local found = s.find_entities_filtered{ type = 'character', limit = 1 }
  if found[1] then storage.body = found[1]; return found[1] end
  for _, off in ipairs({ {0,0}, {4,0}, {0,4}, {-4,0}, {0,-4}, {8,8}, {-8,-8} }) do
    local pos = { x = off[1], y = off[2] }
    if s.can_place_entity{ name = 'character', position = pos } then
      local ok, c = pcall(s.create_entity, { name = 'character', position = pos, force = game.forces.player })
      if ok and c then storage.body = c; return c end
    end
  end
  return nil
end

local function inv()
  local c = body()
  if not c then return nil end
  return c.get_inventory(defines.inventory.character_main)
end

local function nearest(x, y, radius, filter)
  filter.position = { x = x, y = y }
  filter.radius = radius or 6
  local list = S().find_entities_filtered(filter)
  local best, bd = nil, nil
  for _, e in ipairs(list) do
    if e.valid and e.type ~= 'character' then
      local dx, dy = e.position.x - x, e.position.y - y
      local d = dx * dx + dy * dy
      if not bd or d < bd then best, bd = e, d end
    end
  end
  return best
end

local function contents_of(i)
  local out = {}
  if not i then return out end
  for _, s in ipairs(i.get_contents()) do
    out[s.name] = (out[s.name] or 0) + s.count
  end
  return out
end

--------------------------------------------------------------------------
-- perception
--------------------------------------------------------------------------

function A.state()
  local s = S()
  local f = game.forces.player
  local o = { tick = game.tick, speed = game.speed, surface = s.name }
  o.evolution_pct = math.floor(f.get_evolution_factor(s) * 1000) / 10
  o.pollution = math.floor(s.get_total_pollution())
  local names = { 'stone-furnace', 'steel-furnace', 'burner-mining-drill', 'electric-mining-drill',
    'lab', 'gun-turret', 'stone-wall', 'transport-belt', 'underground-belt', 'splitter',
    'small-electric-pole', 'medium-electric-pole', 'assembling-machine-1', 'assembling-machine-2',
    'steam-engine', 'boiler', 'offshore-pump', 'burner-inserter', 'inserter', 'wooden-chest',
    'iron-chest', 'solar-panel', 'accumulator', 'electric-furnace' }
  local c = {}
  for _, n in ipairs(names) do c[n] = s.count_entities_filtered{ name = n } end
  o.counts = c
  o.enemies = s.count_entities_filtered{ force = 'enemy' }
  o.nests = s.count_entities_filtered{ force = 'enemy', type = 'unit-spawner' }
  local b = body()
  if b then
    o.body = { x = math.floor(b.position.x * 10) / 10, y = math.floor(b.position.y * 10) / 10,
               health = math.floor(b.health) }
    o.hand = contents_of(inv())
    o.empty_stacks = inv() and inv().count_empty_stacks() or 0
  else
    o.body = 'none'
  end
  local e = nearest(b and b.position.x or 0, b and b.position.y or 0, 400, { force = 'enemy' })
  if e then o.nearest_enemy = { name = e.name, dist = math.floor(math.sqrt((e.position.x - (b and b.position.x or 0)) ^ 2 + (e.position.y - (b and b.position.y or 0)) ^ 2)) } end
  local r = f.current_research
  o.research = r and { name = r.name, progress = math.floor((f.research_progress or 0) * 1000) / 10 } or 'none'
  o.research_queue = {}
  for _, t in ipairs(f.research_queue or {}) do o.research_queue[#o.research_queue + 1] = t.name end
  o.players = {}
  for _, p in pairs(game.players) do
    if p.connected then
      o.players[#o.players + 1] = { name = p.name, x = p.position.x, y = p.position.y }
    end
  end
  return o
end

function A.counts()
  local s = S()
  local names = { 'stone-furnace', 'burner-mining-drill', 'lab', 'gun-turret', 'stone-wall',
    'transport-belt', 'small-electric-pole', 'burner-inserter', 'wooden-chest', 'assembling-machine-1' }
  local o = {}
  for _, n in ipairs(names) do o[n] = s.count_entities_filtered{ name = n } end
  return o
end

function A.slots()
  local i = inv()
  if not i then return { body = false } end
  return { body = true, empty_stacks = i.count_empty_stacks(), hand = contents_of(i) }
end

-- ASCII map, one char per step x step tiles. Origin top-left.
function A.scan(x, y, radius, step)
  x, y = x or 0, y or 0
  radius = radius or 64
  step = step or 4
  local s = S()
  local area = { { x - radius, y - radius }, { x + radius, y + radius } }
  local ents = s.find_entities_filtered{ area = area }
  local prio = {
    ['unit-spawner'] = 'S', ['character'] = 'o', ['lab'] = 'L', ['gun-turret'] = 'G',
    ['steam-engine'] = 'E', ['boiler'] = 'B', ['offshore-pump'] = 'p', ['solar-panel'] = 'v',
    ['accumulator'] = 'a', ['furnace'] = 'F', ['assembling-machine'] = 'A', ['mining-drill'] = 'D',
    ['inserter'] = 'I', ['transport-belt'] = 'b', ['splitter'] = 'b', ['underground-belt'] = 'b',
    ['wall'] = '#', ['gate'] = '#', ['container'] = 'C', ['electric-pole'] = 'P',
    ['pipe'] = '|', ['pipe-to-ground'] = '|', ['tree'] = 'T', ['cliff'] = '^',
    ['resource'] = 'R', ['unit'] = 'e', ['spitter'] = 'e', ['worm-turret'] = 'w',
    ['radar'] = 'r', ['straight-rail'] = '=', ['locomotive'] = '=', ['cargo-wagon'] = '=',
  }
  local grid, wid, hei = {}, 0, 0
  local n = math.floor(radius * 2 / step)
  for gy = 0, n do
    local row = {}
    for gx = 0, n do row[gx + 1] = '.' end
    grid[gy + 1] = row
  end
  wid, hei = n + 1, n + 1
  for _, e in ipairs(ents) do
    local ch = prio[e.type]
    local p = e.position
    local gx = math.floor((p.x - (x - radius)) / step)
    local gy = math.floor((p.y - (y - radius)) / step)
    if ch and gx >= 0 and gx < wid and gy >= 0 and gy < hei then
      local cur = grid[gy + 1][gx + 1]
      if cur == '.' or ch == 'o' then grid[gy + 1][gx + 1] = ch end
    end
  end
  local out = {}
  for gy = 0, hei - 1 do
    for gx = 0, wid - 1 do out[#out + 1] = grid[gy + 1][gx + 1] end
    out[#out + 1] = '\n'
  end
  return table.concat(out)
end

function A.events(n)
  storage.events = storage.events or {}
  local out = {}
  local total = #storage.events
  local from = math.max(1, total - (n or 30) + 1)
  for i = from, total do out[#out + 1] = storage.events[i] end
  return out
end

--------------------------------------------------------------------------
-- honest resource verbs
--------------------------------------------------------------------------

function A.mine(x, y, count)
  local s = S()
  count = count or 1
  local list = s.find_entities_filtered{ position = { x = x, y = y }, radius = 0.5 }
  local e = nil
  for _, c in ipairs(list) do
    if c.type ~= 'character' and c.type ~= 'item-entity' then e = c; break end
  end
  if not e then return { ok = false, err = 'nothing at that tile' } end
  local got, err = 0, nil
  local ci = inv()
  for _ = 1, count do
    if not e.valid then break end
    local ok, res = pcall(function() e.mine{ ignore_minable = true, inventory = ci } end)
    if not ok then err = tostring(res); break end
    got = got + 1
  end
  return { ok = got > 0, mined = got, target = e.valid and e.name or 'gone', err = err }
end

function A.mine_scan(x, y, radius, resource, limit)
  local s = S()
  local filter = { position = { x = x, y = y }, radius = radius or 60, type = 'resource' }
  if resource then filter.name = resource end
  local list = s.find_entities_filtered(filter)
  local rows = {}
  for i, e in ipairs(list) do
    local dx, dy = e.position.x - x, e.position.y - y
    rows[i] = { e = e, d = dx * dx + dy * dy }
  end
  table.sort(rows, function(a, b) return a.d < b.d end)
  local out = {}
  for i = 1, math.min(#rows, limit or 40) do
    local e = rows[i].e
    out[i] = { name = e.name, x = e.position.x, y = e.position.y, amount = e.amount,
               dist = math.floor(math.sqrt(rows[i].d)) }
  end
  return out
end

-- mine from the nearest resource tiles until `count` units land in the pack (one call)
function A.mine_many(x, y, radius, resource, count)
  local i = inv()
  if not i then return { ok = false, err = 'no body' } end
  count = count or 50
  local tiles = A.mine_scan(x, y, radius or 40, resource, 300)
  local before = i.get_item_count(resource)
  local got, tiles_touched, err, free = 0, 0, nil, i.count_empty_stacks()
  for _, t in ipairs(tiles) do
    if got >= count then break end
    if free <= 1 then err = 'inventory nearly full'; break end
    local ents = S().find_entities_filtered{ position = { x = t.x, y = t.y }, radius = 0.4 }
    local e = nil
    for _, c in ipairs(ents) do
      if c.type == 'resource' then e = c; break end
    end
    if e then
      tiles_touched = tiles_touched + 1
      local ok = pcall(function() e.mine{ ignore_minable = true, inventory = i } end)
      if not ok then err = 'mine failed at ' .. t.x .. ',' .. t.y; break end
      got = i.get_item_count(resource) - before
      free = i.count_empty_stacks()
    end
  end
  return { ok = got > 0, mined = got, tiles = tiles_touched, err = err,
           empty_stacks = free, at = { x = x, y = y } }
end


-- mine every entity of a type in an area into the pack (trees, rocks, wreckage)
function A.harvest(x, y, radius, etype, limit)
  local i = inv()
  if not i then return { ok = false, err = 'no body' } end
  local s = S()
  local list = s.find_entities_filtered{ position = { x = x, y = y }, radius = radius or 20 }
  local done, got = 0, {}
  for _, e in ipairs(list) do
    if e.valid and e.type == (etype or 'tree') and done < (limit or 100) then
      local before = contents_of(i)
      local ok = pcall(function() e.mine{ ignore_minable = true, inventory = i } end)
      if ok then
        done = done + 1
        local after = contents_of(i)
        for n, c in pairs(after) do if c > (before[n] or 0) then got[n] = (got[n] or 0) + (c - (before[n] or 0)) end end
      end
    end
  end
  return { ok = done > 0, mined = done, items = got }
end

function A.say(text)
  game.print(tostring(text))
  return { ok = true }
end

function A.collect_all(x, y, radius)
  local s = S()
  local i = inv()
  if not i then return { ok = false, err = 'no body' } end
  local piles = s.find_entities_filtered{ position = { x = x, y = y }, radius = radius or 12, type = 'item-entity' }
  local moved, left = 0, 0
  for _, p in ipairs(piles) do
    if p.valid then
      local ok, n = pcall(function()
        local st = p.stack
        if not st then return 0 end
        local cnt = st.count
        local ins = i.insert{ name = st.name, count = cnt, quality = st.quality }
        if ins > 0 then
          if ins >= cnt then p.destroy() else p.stack.count = cnt - ins end
        end
        return ins
      end)
      if ok then moved = moved + (n or 0) else left = left + 1 end
    end
  end
  return { ok = true, moved = moved, piles_left = left, empty_stacks = i.count_empty_stacks() }
end

function A.drop(item, count)
  local i = inv()
  local c = body()
  if not i or not c then return { ok = false, err = 'no body' } end
  count = math.min(count or 1, i.get_item_count(item))
  if count <= 0 then return { ok = false, err = 'none held' } end
  i.remove{ name = item, count = count }
  local s = S()
  if s.can_place_entity{ name = 'item-on-ground', position = c.position } then
    s.create_entity{ name = 'item-on-ground', position = c.position, stack = { name = item, count = count } }
  end
  return { ok = true, dropped = count }
end

--------------------------------------------------------------------------
-- honest crafting
--------------------------------------------------------------------------

local function recipe_of(name)
  local f = game.forces.player
  local r = f.recipes[name]
  if not r then return nil, 'no such recipe' end
  if not r.enabled then return nil, 'locked: ' .. name end
  return r
end

local function needs_of(r, count)
  local need = {}
  for _, ing in ipairs(r.ingredients) do
    if ing.type == 'item' then need[ing.name] = (need[ing.name] or 0) + ing.amount * count end
  end
  return need
end

local function make_one(r, i)
  local need = needs_of(r, 1)
  for n, a in pairs(need) do
    if i.get_item_count(n) < a then return false, 'missing ' .. n, need end
  end
  for n, a in pairs(need) do i.remove{ name = n, count = a } end
  for _, p in ipairs(r.products) do
    if p.type == 'item' then
      local amt = p.amount or 1
      if p.probability and p.probability < 1 then
        if math.random() > p.probability then amt = 0 end
      end
      if amt > 0 then
        local ins = i.insert{ name = p.name, count = amt }
        if ins < amt then
          S().create_entity{ name = 'item-on-ground', position = body().position, stack = { name = p.name, count = amt - ins } }
        end
      end
    end
  end
  return true
end

-- craft count units of a recipe, resolving missing intermediates up to depth
function A.craft(recipe, count, depth)
  local i = inv()
  if not i then return { ok = false, err = 'no body' } end
  count = count or 1
  depth = depth or 0
  local made = 0
  local last_err = nil
  for _ = 1, count do
    local r, err = recipe_of(recipe)
    if not r then return { ok = false, err = err, made = made } end
    local ok, e, need = make_one(r, i)
    if ok then
      made = made + 1
    else
      last_err = e
      if depth < 6 and need then
        -- try to make the missing intermediates first
        for n, a in pairs(need) do
          local have = i.get_item_count(n)
          if have < a then
            local sub = game.forces.player.recipes[n]
            if sub and sub.enabled then
              A.craft(n, a - have, depth + 1)
            end
          end
        end
        local ok2 = make_one(r, i)
        if ok2 then made = made + 1 end
      end
      if made < count and last_err then
        -- stop when even the deep attempt failed
        local r2 = game.forces.player.recipes[recipe]
        local need2 = needs_of(r2, 1)
        local blocked = nil
        for n, a in pairs(need2) do
          if i.get_item_count(n) < a then blocked = { item = n, need = a, have = i.get_item_count(n) }; break end
        end
        if blocked then return { ok = made > 0, made = made, blocked = blocked, err = last_err } end
      end
    end
  end
  return { ok = made > 0, made = made, err = last_err, hand = contents_of(i) }
end

--------------------------------------------------------------------------
-- building
--------------------------------------------------------------------------

local function place_one(item, name, x, y, dir)
  local s = S()
  local i = inv()
  if not i then return { ok = false, err = 'no body' } end
  item = item or name
  if not prototypes.entity[name] then return { ok = false, err = 'no such entity ' .. tostring(name) } end
  if i.get_item_count(item) < 1 then return { ok = false, err = 'no ' .. item .. ' in hand' } end
  local pos = { x = x, y = y }
  if not s.can_place_entity{ name = name, position = pos, direction = dir or 0, force = game.forces.player } then
    return { ok = false, err = 'cannot place here (collision or terrain)' }
  end
  i.remove{ name = item, count = 1 }
  local ok, e = pcall(s.create_entity, { name = name, position = pos, direction = dir or 0, force = game.forces.player })
  if ok and e then
    return { ok = true, name = e.name, x = e.position.x, y = e.position.y, unit = e.unit_number }
  end
  i.insert{ name = item, count = 1 }
  return { ok = false, err = 'create failed: ' .. tostring(e) }
end

function A.place(item, name, x, y, dir)
  return place_one(item, name, x, y, dir)
end

function A.place_many(list)
  local out = { placed = 0, failed = {} }
  for _, spec in ipairs(list) do
    local r = place_one(spec.item, spec.name, spec.x, spec.y, spec.dir)
    if r.ok then out.placed = out.placed + 1 else out.failed[#out.failed + 1] = { name = spec.name, x = spec.x, y = spec.y, err = r.err } end
  end
  return out
end

local function find_at(x, y)
  local list = S().find_entities_filtered{ position = { x = x, y = y }, radius = 0.75 }
  local resource = nil
  for _, e in ipairs(list) do
    if e.type ~= 'character' and e.type ~= 'item-entity' then
      if e.type == 'resource' then resource = resource or e else return e end
    end
  end
  return resource
end

function A.remove(x, y)
  local e = find_at(x, y)
  if not e then return { ok = false, err = 'nothing at that position' } end
  local name = e.name
  if e.minable then
    local ok = pcall(function() e.mine{ ignore_minable = true } end)
    if ok and not e.valid then return { ok = true, removed = name, mined = true } end
  end
  local ok2 = pcall(function() e.destroy{ raise_destroy = false } end)
  return { ok = true, removed = name, mined = false }
end

function A.clear_area(x, y, radius)
  local s = S()
  local list = s.find_entities_filtered{ area = { { x - radius, y - radius }, { x + radius, y + radius } } }
  local removed, kept = 0, 0
  for _, e in ipairs(list) do
    if e.valid and e.type ~= 'character' and e.type ~= 'item-entity' and e.force.name == 'player' then
      local done = false
      if e.minable then
        done = pcall(function() e.mine{ ignore_minable = true } end)
        done = done and not e.valid
      end
      if not done and e.valid then pcall(function() e.destroy{ raise_destroy = false } end) end
      if not e.valid then removed = removed + 1 else kept = kept + 1 end
    end
  end
  return { ok = true, removed = removed, kept = kept }
end

function A.set_recipe(x, y, recipe)
  local e = find_at(x, y)
  if not e then return { ok = false, err = 'nothing there' } end
  if not (e.type == 'assembling-machine' or e.type == 'furnace' or e.type == 'rocket-silo') then
    return { ok = false, err = 'not a recipe machine: ' .. e.name }
  end
  local ok, err = pcall(function() e.set_recipe(recipe) end)
  return { ok = ok, err = ok and nil or tostring(err), entity = e.name }
end

--------------------------------------------------------------------------
-- machine service
--------------------------------------------------------------------------

-- inventory kinds differ per machine type in 2.x; only names that exist here
local INVS = {
  fuel = { defines.inventory.fuel },
  input = { defines.inventory.crafter_input, defines.inventory.lab_input },
  result = { defines.inventory.crafter_output, defines.inventory.burnt_result },
  modules = { defines.inventory.crafter_modules, defines.inventory.mining_drill_modules,
              defines.inventory.beacon_modules },
  ammo = { defines.inventory.turret_ammo, defines.inventory.artillery_turret_ammo },
  chest = { defines.inventory.chest },
}
for k, v in pairs(INVS) do
  local clean = {}
  for _, idx in ipairs(v) do if idx then clean[#clean + 1] = idx end end
  INVS[k] = clean
end

local function resolve_inv(e, kind)
  for _, idx in ipairs(INVS[kind] or INVS.chest) do
    local ok, i = pcall(e.get_inventory, idx)
    if ok and i then return i end
  end
  return nil
end

-- put items into the machine at explicit coordinates
function A.put_into(x, y, item, count, kind)
  local e = find_at(x, y)
  if not e then return { ok = false, err = 'nothing there' } end
  local i = resolve_inv(e, kind or 'input')
  if not i then return { ok = false, err = e.name .. ' has no ' .. (kind or 'input') .. ' inventory' } end
  if not i.can_insert{ name = item, count = 1 } then
    return { ok = false, err = 'cannot insert ' .. item .. ' into ' .. e.name }
  end
  local n = i.insert{ name = item, count = count or 1 }
  return { ok = n > 0, inserted = n, into = e.name, held = i.get_item_count(item) }
end

-- put items into the nearest machine that can take them
function A.put(x, y, item, count, kind, radius)
  local list = S().find_entities_filtered{ position = { x = x, y = y }, radius = radius or 8 }
  local best, bd = nil, nil
  for _, e in ipairs(list) do
    if e.valid and e.type ~= 'character' and e.type ~= 'item-entity' then
      local i = resolve_inv(e, kind or 'input')
      if i and i.can_insert{ name = item, count = 1 } then
        local dx, dy = e.position.x - x, e.position.y - y
        local d = dx * dx + dy * dy
        if not bd or d < bd then best, bd = e, d end
      end
    end
  end
  if not best then return { ok = false, err = 'no machine nearby accepts ' .. item } end
  local i = resolve_inv(best, kind or 'input')
  local n = i.insert{ name = item, count = count or 1 }
  return { ok = n > 0, inserted = n, into = best.name, x = best.position.x, y = best.position.y }
end

function A.take(x, y, count, kind)
  local e = find_at(x, y)
  if not e then return { ok = false, err = 'nothing there' } end
  local i = resolve_inv(e, kind or 'result')
  local ci = inv()
  if not i or not ci then return { ok = false, err = 'no inventory' } end
  local moved = 0
  for _, s in ipairs(i.get_contents()) do
    local n = math.min(s.count, (count or 50) - moved)
    if n > 0 then
      local ins = ci.insert{ name = s.name, count = n }
      if ins > 0 then i.remove{ name = s.name, count = ins }; moved = moved + ins end
    end
    if moved >= (count or 50) then break end
  end
  return { ok = true, moved = moved, entity = e.name }
end

-- fuel, load and harvest every furnace in one call
function A.service_furnaces(x, y, radius, ore, plate_limit)
  local s = S()
  ore = ore or 'iron-ore'
  radius = radius or 20
  local ci = inv()
  if not ci then return { ok = false, err = 'no body' } end
  local furnaces = s.find_entities_filtered{ position = { x = x, y = y }, radius = radius, type = 'furnace' }
  local out = { furnaces = #furnaces, fuelled = 0, loaded = 0, plates = 0 }
  for _, e in ipairs(furnaces) do
    if e.valid then
      local fuel = resolve_inv(e, 'fuel')
      if fuel and fuel.can_insert{ name = 'coal', count = 1 } and fuel.get_item_count('coal') < 4 then
        local n = ci.get_item_count('coal')
        if n > 0 then
          local ins = fuel.insert{ name = 'coal', count = math.min(n, 5) }
          if ins > 0 then ci.remove{ name = 'coal', count = ins }; out.fuelled = out.fuelled + 1 end
        end
      end
      local input = resolve_inv(e, 'input')
      if input then
        local held = input.get_item_count(ore)
        if held < 12 then
          local n = ci.get_item_count(ore)
          if n > 0 then
            local ins = input.insert{ name = ore, count = math.min(n, 25 - held) }
            if ins > 0 then ci.remove{ name = ore, count = ins }; out.loaded = out.loaded + 1 end
          end
        end
      end
      local result = resolve_inv(e, 'result')
      if result and not result.is_empty() then
        for _, st in ipairs(result.get_contents()) do
          local space = plate_limit or 1000
          local n = math.min(st.count, space - out.plates)
          if n > 0 then
            local ins = ci.insert{ name = st.name, count = n }
            if ins > 0 then result.remove{ name = st.name, count = ins }; out.plates = out.plates + ins end
          end
        end
      end
    end
  end
  return out
end

function A.orient_inserter_to(x, y, tx, ty)
  local e = find_at(x, y)
  if not e or e.type ~= 'inserter' then return { ok = false, err = 'no inserter there' } end
  for dir = 0, 7 do
    local ok = pcall(function() e.direction = dir end)
    if ok then
      local p = e.pickup_position
      if math.floor(p.x) == math.floor(tx) and math.floor(p.y) == math.floor(ty) then
        return { ok = true, dir = dir, pickup = { x = p.x, y = p.y }, drop = { x = e.drop_position.x, y = e.drop_position.y } }
      end
    end
  end
  return { ok = false, err = 'no direction picks from that tile' }
end

function A.info(x, y)
  local e = find_at(x, y)
  if not e then return { ok = false, err = 'nothing there' } end
  local o = { ok = true, name = e.name, type = e.type, x = e.position.x, y = e.position.y,
              dir = e.direction, health = math.floor(e.health) }
  local ok2, st = pcall(function() return e.status end)
  if ok2 and st then o.status = st end
  if e.type == 'inserter' then o.pickup = { x = e.pickup_position.x, y = e.pickup_position.y }; o.drop = { x = e.drop_position.x, y = e.drop_position.y } end
  local ok3, r = pcall(function() return e.get_recipe() end)
  if ok3 and r then o.recipe = r.name end
  return o
end

--------------------------------------------------------------------------
-- sandbox controls
--------------------------------------------------------------------------

function A.move(x, y)
  local c = body()
  if not c then return { ok = false, err = 'no body' } end
  c.teleport({ x = x, y = y })
  return { ok = true, x = c.position.x, y = c.position.y }
end

function A.give(item, count)
  local i = inv()
  if not i then return { ok = false, err = 'no body' } end
  local n = i.insert{ name = item, count = count or 1 }
  return { ok = n > 0, inserted = n }
end

function A.speed(n)
  game.speed = n
  return { ok = true, speed = game.speed }
end

function A.research(tech)
  local f = game.forces.player
  local t = f.technologies[tech]
  if not t then return { ok = false, err = 'no such tech' } end
  if t.researched then return { ok = true, already = true } end
  -- a tech with zero research ingredients is never processed by a lab: grant it
  local okr, ing = pcall(function()
    local n = 0
    for _ in ipairs(t.prototype.research_unit_ingredients) do n = n + 1 end
    return n
  end)
  if okr and ing == 0 then t.researched = true; return { ok = true, granted = true } end
  local ok, err = pcall(function() f.add_research(t) end)
  if not ok then return { ok = false, err = tostring(err) } end
  return { ok = true, queued = tech, current = f.current_research and f.current_research.name or 'none' }
end

function A.recipes(filter)
  local out = {}
  for name, r in pairs(game.forces.player.recipes) do
    if r.enabled and (not filter or name:find(filter, 1, true)) then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

function A.techs(researched_only)
  local f = game.forces.player
  local out = {}
  for name, t in pairs(f.technologies) do
    if (not researched_only) or t.researched then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

--------------------------------------------------------------------------
-- wiring
--------------------------------------------------------------------------

script.on_init(function()
  storage.events = {}
  body()
end)

script.on_configuration_changed(function()
  storage.events = storage.events or {}
end)

local function on_dmg(ev)
  local e = ev.entity
  if not e or not e.valid then return end
  if e.force and e.force.name == 'player' then
    logev('damaged', { name = e.name, x = e.position.x, y = e.position.y, amount = ev.final_damage })
  end
end

local function on_died(ev)
  local e = ev.entity
  if not e or not e.valid then return end
  if e.force and e.force.name == 'player' then
    logev('lost', { name = e.name, x = e.position.x, y = e.position.y })
  elseif e.force and e.force.name == 'enemy' then
    logev('killed_enemy', { name = e.name, x = e.position.x, y = e.position.y })
  end
end

script.on_event(defines.events.on_entity_damaged, on_dmg)
script.on_event(defines.events.on_entity_died, on_died)

script.on_event(defines.events.on_player_joined_game, function(ev)
  logev('player_joined', { player = game.players[ev.player_index].name })
end)

script.on_event(defines.events.on_player_left_game, function(ev)
  logev('player_left', { player = game.players[ev.player_index].name })
end)

remote.add_interface('magius', A)
