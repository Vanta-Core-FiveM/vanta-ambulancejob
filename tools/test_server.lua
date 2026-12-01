-- Security and behaviour tests for vanta-ambulancejob's server code, run with stock Lua 5.4 against
-- fake FiveM natives, a fake Vanta Core and a fake inventory.
-- Usage (from the repo root): lua tools/test_server.lua
local failures, passes = 0, 0
local realPrint = print
local function check(name, cond, detail)
    if cond then passes = passes + 1 else
        failures = failures + 1
        realPrint('FAIL ' .. name .. (detail ~= nil and (': ' .. tostring(detail)) or ''))
    end
end
print = function() end

local function loadFile(path)
    local f = assert(io.open(path, 'rb'))
    local src = f:read('a'):gsub('`([^`\n]*)`', "joaat('%1')"):gsub('([%w_%.%[%]\'"]+)%s*([%+%-%*/])=%s*', '%1 = %1 %2 ')
    f:close()
    assert(load(src, '@' .. path, 't'))()
end
function joaat(s) return #s end

-- ── vectors ──
local V = {}
V.__index = function(v, k)
    if k == 'xyz' then return vector3(v.x, v.y, v.z) end
end
V.__sub = function(a, b) return vector3(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
function vector3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
function vector4(x, y, z, w) return setmetatable({ x = x, y = y, z = z, w = w }, V) end
vec3 = vector3

-- ── natives ──
local now, timeouts = 0, {}
function GetGameTimer() return now end
function SetTimeout(ms, fn) timeouts[#timeouts + 1] = { at = now + ms, fn = fn } end
local function advance(ms)
    now = now + ms
    for i = #timeouts, 1, -1 do if timeouts[i].at <= now then table.remove(timeouts, i).fn() end end
end
function CreateThread() end
function Wait() end
function GetConvar(_, d) return d end
function GetResourceState() return 'missing' end
function GetInvokingResource() return nil end
function GetPlayerName(src) return 'P' .. src end
local positions, armour = {}, {}
function GetPlayerPed(src) return positions[src] and src or 0 end
function GetEntityCoords(ped) return positions[ped] end
function GetPedArmour(ped) return armour[ped] or 0 end
function GetPlayers() local l = {} for src in pairs(positions) do l[#l + 1] = tostring(src) end return l end
function DoesEntityExist(e) return e ~= nil end
function SetVehicleNumberPlateText() end
function NetworkGetNetworkIdFromEntity(e) return e end
local sent = {}
function TriggerClientEvent(name, target, ...) sent[#sent + 1] = { name = name, target = target, args = { ... } } end
local net, localH = {}, {}
function RegisterNetEvent(name, fn) net[name] = fn end
function AddEventHandler(name, fn) localH[name] = localH[name] or {} table.insert(localH[name], fn) end
function TriggerEvent(name, ...) for _, fn in ipairs(localH[name] or {}) do fn(...) end end
local function from(src, name, ...) _G.source = src; net[name](...); _G.source = nil end
local function lastSent(name, target)
    for i = #sent, 1, -1 do if sent[i].name == name and (not target or sent[i].target == target) then return sent[i] end end
end
local function count(name, target)
    local n = 0
    for _, e in ipairs(sent) do if e.name == name and (not target or e.target == target) then n = n + 1 end end
    return n
end

-- ── fake inventory and core ──
local items = {}
local inv = {}
function inv:HasItem(src, item, n) return (items[src] and items[src][item] or 0) >= (n or 1) end
function inv:RemoveItem(src, item, n)
    if not inv:HasItem(src, item, n) then return false end
    items[src][item] = items[src][item] - (n or 1)
    return true
end
local cleared, stashOpened = {}, {}
function inv:ClearInventory(src) cleared[src] = true end
function inv:OpenInventory(src, name) stashOpened[src] = name end

local players, callbacks, useable, commands, spawned = {}, {}, {}, {}, {}
local Core = {
    Config = { Integrations = { Inventory = 'vanta-inventory' } },
    Shared = { Items = setmetatable({}, { __index = function(_, k) return { name = k } end }) },
    Functions = {}, Commands = {},
}
function Core.Functions.GetPlayer(src) return players[src] end
function Core.Functions.CreateCallback(name, fn) callbacks[name] = fn end
function Core.Functions.CreateUseableItem(name, fn) useable[name] = fn end
function Core.Functions.SpawnVehicle(src, model, spot) spawned[#spawned + 1] = { src = src, model = model } return 500 + #spawned end
function Core.Commands.Add(name, _, _, _, fn, perm) commands[name] = { fn = fn, perm = perm } end
exports = setmetatable({}, {
    __call = function() end,
    __index = function(_, name)
        if name == 'vanta-core' then return { GetCoreObject = function() return Core end } end
        if name == 'vanta-inventory' then return inv end
    end,
})
local function cb(src, name, ...)
    local result
    _G.source = src
    callbacks[name](src, function(r) result = r end, ...)
    _G.source = nil
    return result
end

local function newPlayer(src, pos, job, duty)
    local p = { PlayerData = { source = src, citizenid = 'C' .. src, charinfo = { phone = '555' .. src }, metadata = { hunger = 10, thirst = 10 },
        job = { name = job or 'unemployed', onduty = duty ~= false, grade = { level = 0 } }, money = { bank = 5000 } }, Functions = {} }
    function p.Functions.SetMetaData(k, v) p.PlayerData.metadata[k] = v end
    function p.Functions.RemoveMoney(kind, n) p.PlayerData.money[kind] = p.PlayerData.money[kind] - n return true end
    players[src] = p
    positions[src] = pos
    items[src] = {}
    return p
end

if io.open('../vanta-core/shared/locale.lua') then loadFile('../vanta-core/shared/locale.lua') else
    Locale = { new = function() return { t = function(_, k) return k end } end }
end
loadFile('locales/en.lua')
loadFile('config.lua')
loadFile('server/main.lua')

local HOSPITAL = Config.Locations['hospital'][1].location
local function at(dx) return vector3(HOSPITAL.x + dx, HOSPITAL.y, HOSPITAL.z) end
local FAR = vector3(2000, 2000, 30)

-- ── dying and respawning ──
local A = newPlayer(1, FAR)
from(1, 'vanta-ambulancejob:server:Downed')
check('going down: last stand', A.PlayerData.metadata.inlaststand == true and exports == exports)
from(1, 'vanta-ambulancejob:server:Died')
check('dying: dead (kept for relogs)', A.PlayerData.metadata.isdead == true and A.PlayerData.metadata.inlaststand == false)
sent = {}
from(1, 'vanta-ambulancejob:server:Respawn')
check('respawn straight away is refused', lastSent('vanta-ambulancejob:client:SendToBed') == nil)
advance(Config.DeathTime * 1000)
from(1, 'vanta-ambulancejob:server:Respawn')
local bed = lastSent('vanta-ambulancejob:client:SendToBed', 1)
check('respawn after the timer: in a hospital bed', bed and bed.args[3] == true)
check('respawn bills the bank', A.PlayerData.money.bank == 5000 - Config.BillCost)
check('respawn keeps the inventory by default', cleared[1] == nil)
check('respawn refills hunger and thirst', A.PlayerData.metadata.hunger == 100 and A.PlayerData.metadata.thirst == 100)
advance(Config.AIHealTimer * 1000)
check('healed in bed after the wait', A.PlayerData.metadata.isdead == false and lastSent('hospital:client:Revive', 1) ~= nil)
sent = {}
from(1, 'vanta-ambulancejob:server:Respawn')
check('respawn while alive does nothing', lastSent('vanta-ambulancejob:client:SendToBed') == nil)
from(1, 'vanta-ambulancejob:server:LeaveBed')

-- bled out after the whole last stand: respawn right away
from(1, 'vanta-ambulancejob:server:Downed')
advance(Config.ReviveInterval * 1000)
from(1, 'vanta-ambulancejob:server:Died')
sent = {}
from(1, 'vanta-ambulancejob:server:Respawn')
check('bled out fully: no second wait', lastSent('vanta-ambulancejob:client:SendToBed', 1) ~= nil)
advance(Config.AIHealTimer * 1000)
from(1, 'vanta-ambulancejob:server:LeaveBed')

-- ── check-in ──
local B = newPlayer(2, FAR)
sent = {}
now = now + 10000
from(2, 'vanta-ambulancejob:server:CheckIn')
check('check-in far from a desk does nothing', lastSent('vanta-ambulancejob:client:SendToBed') == nil and B.PlayerData.money.bank == 5000)
positions[2] = at(1)
now = now + 10000
from(2, 'vanta-ambulancejob:server:CheckIn')
check('check-in at the desk: bed and bill', lastSent('vanta-ambulancejob:client:SendToBed', 2) ~= nil and B.PlayerData.money.bank == 5000 - Config.BillCost)
from(2, 'vanta-ambulancejob:server:LeaveBed')
-- with enough doctors on duty, a doctor is called instead
newPlayer(10, FAR, 'ambulance', true)
newPlayer(11, FAR, 'ambulance', true)
sent = {}
now = now + 10000
from(2, 'vanta-ambulancejob:server:CheckIn')
check('doctors on duty: they are called, no bed', lastSent('vanta-ambulancejob:client:SendToBed') == nil and count('Vanta:Notify', 10) == 1)
players[10], players[11], positions[10], positions[11] = nil, nil, nil, nil

-- ── beds ──
local spot = Config.Locations['hospital'][1].beds[2].coords
local C = newPlayer(3, FAR)
sent = {}
from(3, 'vanta-ambulancejob:server:LayInBed', 1, 2)
check('lying in a bed from far away is refused', lastSent('vanta-ambulancejob:client:SendToBed') == nil)
positions[3] = vector3(spot.x, spot.y, spot.z)
from(3, 'vanta-ambulancejob:server:LayInBed', 1, 2)
check('lying in a free bed', lastSent('vanta-ambulancejob:client:SendToBed', 3) ~= nil)
positions[2] = vector3(spot.x, spot.y, spot.z)
sent = {}
from(2, 'vanta-ambulancejob:server:LayInBed', 1, 2)
check('a taken bed is refused', lastSent('vanta-ambulancejob:client:SendToBed') == nil)
from(3, 'vanta-ambulancejob:server:LeaveBed')

-- ── reviving and treating others ──
local medic = newPlayer(20, vector3(0, 0, 0), 'ambulance', true)
local civ = newPlayer(21, vector3(1, 0, 0))
local patient = newPlayer(22, vector3(0.5, 0, 0))
local stranger = newPlayer(23, vector3(500, 0, 0))
items[20] = { firstaid = 2, bandage = 2 }
items[21] = { firstaid = 1 }

check('reviving someone who is fine is refused', cb(20, 'vanta-ambulancejob:server:StartHelp', 22, 'revive').error == 'cant_help')
from(22, 'vanta-ambulancejob:server:Downed')
check('reviving from across the map is refused', (function() items[23] = { firstaid = 1 } return cb(23, 'vanta-ambulancejob:server:StartHelp', 22, 'revive').error end)() == 'no_player')
check('a civilian can\'t help right after someone goes down', cb(21, 'vanta-ambulancejob:server:StartHelp', 22, 'revive').error == 'cant_help')
items[21] = {}
advance((Config.ReviveInterval - Config.MinimumRevive) * 1000)
check('a civilian without a first aid kit is refused', cb(21, 'vanta-ambulancejob:server:StartHelp', 22, 'revive').error == 'no_firstaid')
items[21] = { firstaid = 1 }
local job = cb(21, 'vanta-ambulancejob:server:StartHelp', 22, 'revive')
check('a civilian with a kit can help once it is allowed', job and job.duration and job.duration >= Config.CivilianReviveTime[1] * 1000)
from(21, 'vanta-ambulancejob:server:FinishHelp', true)
check('finishing early does nothing', patient.PlayerData.metadata.inlaststand == true and items[21].firstaid == 1)
job = cb(21, 'vanta-ambulancejob:server:StartHelp', 22, 'revive')
advance(job.duration)
from(21, 'vanta-ambulancejob:server:FinishHelp', true)
check('revive: kit used, patient up', items[21].firstaid == 0 and patient.PlayerData.metadata.inlaststand == false and lastSent('hospital:client:Revive', 22) ~= nil)
from(21, 'vanta-ambulancejob:server:FinishHelp', true)
check('the same revive can\'t be finished twice', items[21].firstaid == 0)

from(22, 'vanta-ambulancejob:server:Downed')
from(22, 'vanta-ambulancejob:server:Died')
check('a civilian can\'t revive the dead', (function() items[21] = { firstaid = 1 } return cb(21, 'vanta-ambulancejob:server:StartHelp', 22, 'revive').error end)() == 'cant_help')
job = cb(20, 'vanta-ambulancejob:server:StartHelp', 22, 'revive')
check('EMS can revive the dead', job and job.duration == Config.EmsReviveTime * 1000)
patient.PlayerData.metadata.isdead = true
positions[22] = vector3(50, 0, 0) -- carried away during the revive
advance(job.duration)
from(20, 'vanta-ambulancejob:server:FinishHelp', true)
check('the patient moved away: no revive', patient.PlayerData.metadata.isdead == true and items[20].firstaid == 2)
positions[22] = vector3(0.5, 0, 0)

check('treating wounds needs the EMS job', cb(21, 'vanta-ambulancejob:server:StartHelp', 20, 'treat').error == 'not_ems')
job = cb(20, 'vanta-ambulancejob:server:StartHelp', 21, 'treat')
advance(job.duration)
sent = {}
from(20, 'vanta-ambulancejob:server:FinishHelp', true)
check('EMS treatment heals and uses a bandage', lastSent('hospital:client:HealInjuries', 21) ~= nil and items[20].bandage == 1)
medic.PlayerData.job.onduty = false
check('off-duty EMS is treated like anyone else', cb(20, 'vanta-ambulancejob:server:StartHelp', 21, 'treat').error == 'not_ems')
medic.PlayerData.job.onduty = true

-- ── items on yourself ──
items[21] = { bandage = 1 }
sent = {}
from(21, 'vanta-ambulancejob:server:FinishItem', true)
check('finishing an item use that never started does nothing', items[21].bandage == 1 and lastSent('vanta-ambulancejob:client:ItemEffect') == nil)
useable['bandage'](21)
from(21, 'vanta-ambulancejob:server:FinishItem', true)
check('finishing an item use early does nothing', items[21].bandage == 1)
useable['bandage'](21)
advance(4000)
from(21, 'vanta-ambulancejob:server:FinishItem', true)
check('bandage: used up, effect applied', items[21].bandage == 0 and lastSent('vanta-ambulancejob:client:ItemEffect', 21) ~= nil)

-- ── status, stash, vehicles, armour ──
check('patient status: not for civilians', cb(21, 'hospital:GetPlayerStatus', 20) == nil)
check('patient status: not from far away', cb(20, 'hospital:GetPlayerStatus', 23) == nil)
check('patient status: EMS next to them', type(cb(20, 'hospital:GetPlayerStatus', 21)) == 'table')

local stash = Config.Locations['stash'][1]
from(21, 'vanta-ambulancejob:server:OpenStash')
check('EMS stash: not for civilians', stashOpened[21] == nil)
from(20, 'vanta-ambulancejob:server:OpenStash')
check('EMS stash: not away from the locker', stashOpened[20] == nil)
positions[20] = vector3(stash.x, stash.y, stash.z)
from(20, 'vanta-ambulancejob:server:OpenStash')
check('EMS stash at the locker', stashOpened[20] == 'ambulancestash_C20')

local garage = Config.Locations['vehicle'][1]
check('vehicle: not away from the garage', cb(20, 'vanta-ambulancejob:server:TakeVehicle', 'ambulance') == nil)
positions[20] = vector3(garage.x, garage.y, garage.z)
now = now + 10000
check('vehicle: a model not allowed for the grade is refused', cb(20, 'vanta-ambulancejob:server:TakeVehicle', 'rhino') == nil)
now = now + 10000
check('vehicle: an allowed one is spawned', cb(20, 'vanta-ambulancejob:server:TakeVehicle', 'ambulance') ~= nil and spawned[#spawned].model == 'ambulance')
positions[21] = vector3(garage.x, garage.y, garage.z)
check('vehicle: civilians get nothing', cb(21, 'vanta-ambulancejob:server:TakeVehicle', 'ambulance') == nil)

armour[21] = 40
from(21, 'hospital:server:SetArmor', 100)
check('saved armour can\'t be more than the ped has', civ.PlayerData.metadata.armor == 40)

-- ── alerts ──
sent = {}
from(21, 'vanta-ambulancejob:server:RequestHelp')
check('calling for help only works when down', count('hospital:client:ambulanceAlert') == 0)
from(21, 'vanta-ambulancejob:server:Downed')
local alerts = count('hospital:client:ambulanceAlert', 20)
from(21, 'vanta-ambulancejob:server:RequestHelp')
from(21, 'vanta-ambulancejob:server:RequestHelp')
check('help requests are rate limited', count('hospital:client:ambulanceAlert', 20) - alerts <= 1)

-- ── admin ──
check('admin commands need admin', commands['revive'].perm == 'admin' and commands['kill'].perm == 'admin' and commands['aheal'].perm == 'admin')
commands['revive'].fn(0, { '21' })
check('/revive [id] from the console', civ.PlayerData.metadata.inlaststand == false)

-- ── losing items on respawn, when the server turns it on ──
Config.WipeInventoryOnRespawn = true
newPlayer(9, FAR)
from(9, 'vanta-ambulancejob:server:Downed')
from(9, 'vanta-ambulancejob:server:Died')
advance(Config.DeathTime * 1000)
from(9, 'vanta-ambulancejob:server:Respawn')
check('with WipeInventoryOnRespawn, respawn takes the inventory', cleared[9] == true)
Config.WipeInventoryOnRespawn = false

realPrint(('%d passed, %d failed'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
