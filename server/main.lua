-- vanta-ambulancejob server. Decides who is down or dead, the respawn timer, hospital beds, check-in,
-- revives and treatment (with distance, job and item checks), item use, the EMS stash and vehicles, and
-- bills. Clients only ask; they can't revive or heal anyone else, skip the respawn timer, or get free
-- treatment.

Core = exports['vanta-core']:GetCoreObject()
AddEventHandler('Vanta:Server:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

local function inventory() return exports[Core.Config.Integrations.Inventory] end
local function itemBox(src, name, kind)
    local item = Core.Shared.Items[name]
    if item then TriggerClientEvent(Core.Config.Integrations.Inventory .. ':client:ItemBox', src, item, kind) end
end
local function notify(src, text, kind) TriggerClientEvent('Vanta:Notify', src, text, kind) end
local function now() return GetGameTimer() end

local function coordsOf(src)
    local ped = GetPlayerPed(src)
    return ped ~= 0 and GetEntityCoords(ped) or nil
end

local function distance(a, b)
    if not a or not b then return math.huge end
    return #(vector3(a.x, a.y, a.z) - vector3(b.x, b.y, b.z))
end

local function isEms(Player, needDuty)
    local job = Player and Player.PlayerData.job
    return job and (job.name == 'ambulance' or job.type == 'ems') and (not needDuty or job.onduty) or false
end

local lastAction = {}
local function rateLimit(src, kind, seconds)
    local t = lastAction[src] or {}
    if t[kind] and now() - t[kind] < seconds * 1000 then return false end
    t[kind] = now()
    lastAction[src] = t
    return true
end

-- ── Life state ─────────────────────────────────────────────────────────────

local life = {} -- [src] = { state = 'alive' | 'laststand' | 'dead', since = ms }

local function stateOf(src) return life[src] and life[src].state or 'alive' end

local function setState(src, state)
    life[src] = { state = state, since = now() }
    local Player = Core.Functions.GetPlayer(src)
    if Player then
        Player.Functions.SetMetaData('inlaststand', state == 'laststand')
        Player.Functions.SetMetaData('isdead', state == 'dead')
    end
end

local function resetNeeds(src)
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return end
    Player.Functions.SetMetaData('hunger', 100)
    Player.Functions.SetMetaData('thirst', 100)
    TriggerClientEvent('hud:client:UpdateNeeds', src, 100, 100)
end

--- Revives a player (server side) and tells their client.
local function revive(src)
    setState(src, 'alive')
    TriggerClientEvent('hospital:client:Revive', src)
end

-- ── EMS alerts and doctors ─────────────────────────────────────────────────

local function onDutyEms()
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        local Player = Core.Functions.GetPlayer(tonumber(id))
        if isEms(Player, true) then list[#list + 1] = Player.PlayerData.source end
    end
    return list
end

local function alertEms(coords, text)
    if not coords then return end
    for _, emsSrc in ipairs(onDutyEms()) do
        TriggerClientEvent('hospital:client:ambulanceAlert', emsSrc, coords, text)
    end
end

-- The doctor count is worked out from real job data (clients used to report it themselves)
local lastDoctorCount = -1
CreateThread(function()
    while true do
        local count = #onDutyEms()
        if count ~= lastDoctorCount then
            lastDoctorCount = count
            TriggerClientEvent('hospital:client:SetDoctorCount', -1, count)
        end
        Wait(10000)
    end
end)

-- ── Going down and dying (reported by the player's own client) ─────────────

RegisterNetEvent('vanta-ambulancejob:server:Downed', function()
    local src = source
    if not Core.Functions.GetPlayer(src) or stateOf(src) ~= 'alive' then return end
    setState(src, 'laststand')
    if rateLimit(src, 'downAlert', 60) then alertEms(coordsOf(src), Lang:t('info.civ_down')) end
end)

RegisterNetEvent('vanta-ambulancejob:server:Died', function(killerId, weaponLabel)
    local src = source
    local Player = Core.Functions.GetPlayer(src)
    if not Player or stateOf(src) == 'dead' then return end
    local before = life[src]
    setState(src, 'dead')
    -- bled out after the whole last stand: the respawn wait is already served
    if before and before.state == 'laststand' and now() - before.since >= (Config.ReviveInterval - 5) * 1000 then
        life[src].since = now() - Config.DeathTime * 1000
    end
    if rateLimit(src, 'deadAlert', 60) then alertEms(coordsOf(src), Lang:t('info.civ_died')) end
    killerId = tonumber(killerId)
    local killerName = killerId and GetPlayerName(killerId) and ('%s (%d)'):format(GetPlayerName(killerId), killerId) or Lang:t('info.self_death')
    local playerName = ('%s (%d)'):format(GetPlayerName(src) or '?', src)
    TriggerEvent('qb-log:server:CreateLog', 'death', Lang:t('logs.death_log_title', { playername = GetPlayerName(src) or '?', playerid = src }), 'red',
        Lang:t('logs.death_log_message', { killername = killerName, playername = playerName, weaponlabel = tostring(weaponLabel or '?'):sub(1, 40), weaponname = '' }))
end)

-- Revived by something else (an admin tool, another resource's event): keep the state in step
RegisterNetEvent('vanta-ambulancejob:server:Revived', function()
    local src = source
    if stateOf(src) ~= 'alive' then setState(src, 'alive') end
end)

RegisterNetEvent('vanta-ambulancejob:server:RequestHelp', function()
    local src = source
    if stateOf(src) ~= 'laststand' then return end
    if not rateLimit(src, 'helpAlert', 60) then return end
    alertEms(coordsOf(src), Lang:t('info.civ_down'))
end)

-- The client asks for its saved state after loading a character (dead players stay dead after a relog)
Core.Functions.CreateCallback('vanta-ambulancejob:server:LoadState', function(source, cb)
    local Player = Core.Functions.GetPlayer(source)
    if not Player then return cb('alive') end
    local meta = Player.PlayerData.metadata or {}
    local state = meta.isdead and 'dead' or (meta.inlaststand and 'laststand' or 'alive')
    life[source] = { state = state, since = now() }
    cb(state, meta.armor or 0)
end)

-- ── Beds ───────────────────────────────────────────────────────────────────

local taken = {} -- ['h:b'] or ['jail:b'] = src

local function bedKey(hospital, bed) return ('%s:%s'):format(hospital, bed) end

local function freeBedOf(src)
    for key, owner in pairs(taken) do
        if owner == src then
            taken[key] = nil
            local h, b = key:match('^(.-):(%d+)$')
            TriggerClientEvent('vanta-ambulancejob:client:SetBed', -1, h == 'jail' and 'jail' or tonumber(h), tonumber(b), false)
        end
    end
end

local function bedsOf(hospital)
    if hospital == 'jail' then return Config.Locations['jailbeds'] end
    return Config.Locations['hospital'][hospital] and Config.Locations['hospital'][hospital]['beds'] or {}
end

--- Puts a player in a bed. `heal` revives/heals them after a short wait.
local function sendToBed(src, hospital, bed, heal)
    freeBedOf(src)
    taken[bedKey(hospital, bed)] = src
    TriggerClientEvent('vanta-ambulancejob:client:SetBed', -1, hospital, bed, true)
    TriggerClientEvent('vanta-ambulancejob:client:SendToBed', src, hospital, bed, heal)
    if heal then
        SetTimeout(Config.AIHealTimer * 1000, function()
            if taken[bedKey(hospital, bed)] == src then revive(src) end
        end)
    end
end

local function firstFreeBed(hospital)
    for i = 1, #bedsOf(hospital) do
        if not taken[bedKey(hospital, i)] then return i end
    end
    return 1
end

local function nearestHospital(coords)
    local best, bestDist = 1, math.huge
    if not Config.RespawnAtNearestHospital or not coords then return best end
    for i, h in ipairs(Config.Locations['hospital']) do
        local d = distance(coords, h.location)
        if d < bestDist then best, bestDist = i, d end
    end
    return best
end

local function bill(src, hospitalName)
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return end
    Player.Functions.RemoveMoney('bank', Config.BillCost, 'hospital-bill')
    if Config.Society and GetResourceState(Config.BankingResource) == 'started' then
        pcall(function() exports[Config.BankingResource]:AddMoney(Config.Society, Config.BillCost, 'Patient treatment') end)
    end
    if GetResourceState('vanta-phone') == 'started' then
        local number = Player.PlayerData.charinfo and Player.PlayerData.charinfo.phone
        if number then
            exports['vanta-phone']:SendText(hospitalName or 'Hospital', number, Lang:t('mail.text', { costs = Config.BillCost }))
        end
    end
end

RegisterNetEvent('vanta-ambulancejob:server:LeaveBed', function()
    freeBedOf(source)
end)

-- Respawn at the hospital, once the death timer has run out (timed here, not by the client)
RegisterNetEvent('vanta-ambulancejob:server:Respawn', function()
    local src = source
    local Player = Core.Functions.GetPlayer(src)
    local entry = life[src]
    if not Player or not entry or entry.state ~= 'dead' then return end
    if now() - entry.since < (Config.DeathTime - 2) * 1000 then return end

    local inJail = (tonumber(Player.PlayerData.metadata and Player.PlayerData.metadata.injail) or 0) > 0
    local hospital = inJail and 'jail' or nearestHospital(coordsOf(src))
    local hospitalName = inJail and Lang:t('info.prison_infirmary') or Config.Locations['hospital'][hospital]['name']

    if Config.WipeInventoryOnRespawn then
        pcall(function() inventory():ClearInventory(src) end)
        notify(src, Lang:t('error.possessions_taken'), 'error')
    end
    bill(src, hospitalName)
    resetNeeds(src)
    TriggerEvent('police:server:UnCuffOnRespawn', src) -- for police resources that listen for it
    sendToBed(src, hospital, firstFreeBed(hospital), true)
end)

-- Check in at a hospital desk: treated in a bed for a bill, or a doctor is called if enough are on duty
local doctorCalled = false
RegisterNetEvent('vanta-ambulancejob:server:CheckIn', function()
    local src = source
    local Player = Core.Functions.GetPlayer(src)
    if not Player or stateOf(src) == 'dead' then return end
    if not rateLimit(src, 'checkin', 5) then return end
    local here = coordsOf(src)
    local hospital
    for i, h in ipairs(Config.Locations['hospital']) do
        if distance(here, h.location) <= 4.0 then hospital = i end
    end
    if not hospital then return end
    local name = Config.Locations['hospital'][hospital]['name']

    if #onDutyEms() >= Config.MinimalDoctors then
        if doctorCalled then return notify(src, Lang:t('error.doctor_already_called'), 'error') end
        doctorCalled = true
        SetTimeout(Config.DocCooldown * 60000, function() doctorCalled = false end)
        for _, emsSrc in ipairs(onDutyEms()) do notify(emsSrc, Lang:t('info.dr_needed', { hospital = name }), 'ambulance') end
        return notify(src, Lang:t('info.doctor_called'), 'primary')
    end

    bill(src, name)
    sendToBed(src, hospital, firstFreeBed(hospital), true)
end)

-- Lie down in a free bed (no treatment)
RegisterNetEvent('vanta-ambulancejob:server:LayInBed', function(hospital, bed)
    local src = source
    hospital, bed = tonumber(hospital), tonumber(bed)
    local beds = hospital and bedsOf(hospital)
    local spot = beds and bed and beds[bed]
    if not spot or taken[bedKey(hospital, bed)] then return end
    if distance(coordsOf(src), spot.coords) > 3.0 or stateOf(src) == 'dead' then return end
    sendToBed(src, hospital, bed, false)
end)

Core.Functions.CreateCallback('vanta-ambulancejob:server:Beds', function(_, cb)
    local list = {}
    for key in pairs(taken) do list[#list + 1] = key end
    cb(list)
end)

-- ── Helping others: revive and treat (two steps: start, then finish after the progress bar) ──

local helping = {} -- [src] = { kind, target, started, duration, item }

local function canHelp(src, target, kind)
    local Helper, Patient = Core.Functions.GetPlayer(src), Core.Functions.GetPlayer(target)
    if not Helper or not Patient or src == target then return nil, 'no_player' end
    if stateOf(src) ~= 'alive' then return nil, 'impossible' end
    if distance(coordsOf(src), coordsOf(target)) > Config.ReviveDistance then return nil, 'no_player' end
    local ems = isEms(Helper, true)
    local state = stateOf(target)
    if kind == 'revive' then
        if state == 'alive' then return nil, 'cant_help' end
        if not ems then
            -- others can only help someone who is down (not dead), once they're close to bleeding out
            local entry = life[target]
            if state ~= 'laststand' or now() - entry.since < (Config.ReviveInterval - Config.MinimumRevive) * 1000 then return nil, 'cant_help' end
        end
        if not inventory():HasItem(src, 'firstaid', 1) then return nil, 'no_firstaid' end
        local duration = ems and Config.EmsReviveTime or math.random(Config.CivilianReviveTime[1], Config.CivilianReviveTime[2])
        return { kind = kind, target = target, duration = duration * 1000, item = 'firstaid' }
    elseif kind == 'treat' then
        if not ems then return nil, 'not_ems' end
        if not inventory():HasItem(src, 'bandage', 1) then return nil, 'no_bandage' end
        return { kind = kind, target = target, duration = Config.TreatTime * 1000, item = 'bandage' }
    end
    return nil, 'impossible'
end

Core.Functions.CreateCallback('vanta-ambulancejob:server:StartHelp', function(source, cb, target, kind)
    target = tonumber(target)
    local job, err = canHelp(source, target or -1, kind)
    if not job then return cb({ error = err }) end
    job.started = now()
    helping[source] = job
    cb({ duration = job.duration })
end)

RegisterNetEvent('vanta-ambulancejob:server:FinishHelp', function(completed)
    local src = source
    local job = helping[src]
    helping[src] = nil
    if not job or not completed then return end
    if now() - job.started < job.duration - 1000 then return end
    -- still close, still needed, still has the item
    if not canHelp(src, job.target, job.kind) then return notify(src, Lang:t('error.cant_help'), 'error') end
    if not inventory():RemoveItem(src, job.item, 1, false, 'vanta-ambulancejob:' .. job.kind) then return end
    itemBox(src, job.item, 'remove')
    if job.kind == 'revive' then
        revive(job.target)
        notify(src, Lang:t('success.revived'), 'success')
    else
        TriggerClientEvent('hospital:client:HealInjuries', job.target, 'full')
        notify(src, Lang:t('success.helped_player'), 'success')
    end
end)

-- ── Using medical items on yourself ────────────────────────────────────────

local using = {} -- [src] = { item, started, duration }

local ITEM_TIMES = { ifaks = 3000, bandage = 4000, painkillers = 3000 }

for item, duration in pairs(ITEM_TIMES) do
    Core.Functions.CreateUseableItem(item, function(source)
        if stateOf(source) ~= 'alive' then return end
        using[source] = { item = item, started = now(), duration = duration }
        TriggerClientEvent('vanta-ambulancejob:client:UseItem', source, item, duration)
    end)
end

RegisterNetEvent('vanta-ambulancejob:server:FinishItem', function(completed)
    local src = source
    local use = using[src]
    using[src] = nil
    if not use or not completed or now() - use.started < use.duration - 1000 then return end
    if not inventory():RemoveItem(src, use.item, 1, false, 'vanta-ambulancejob:use-' .. use.item) then return end
    itemBox(src, use.item, 'remove')
    TriggerClientEvent('vanta-ambulancejob:client:ItemEffect', src, use.item)
    if use.item == 'ifaks' and GetResourceState('vanta-hud') == 'started' then
        exports['vanta-hud']:RelieveStress(src, math.random(12, 24))
    end
end)

-- A first aid kit is used on the closest person who is down
Core.Functions.CreateUseableItem('firstaid', function(source)
    TriggerClientEvent('vanta-ambulancejob:client:HelpClosest', source, 'revive')
end)

-- ── Injuries (shown to EMS checking a patient) ─────────────────────────────

local injuries, weaponWounds = {}, {}

RegisterNetEvent('hospital:server:SyncInjuries', function(data)
    if type(data) ~= 'table' or type(data.limbs) ~= 'table' then return end
    local limbs = {}
    for part, v in pairs(data.limbs) do
        if type(part) == 'string' and #part <= 16 and type(v) == 'table' then
            limbs[part] = { label = tostring(v.label or part):sub(1, 32), isDamaged = v.isDamaged == true, severity = math.floor(tonumber(v.severity) or 0) }
        end
    end
    injuries[source] = { limbs = limbs, isBleeding = math.max(0, math.min(4, math.floor(tonumber(data.isBleeding) or 0))) }
end)

RegisterNetEvent('hospital:server:SetWeaponDamage', function(list)
    if type(list) ~= 'table' then return end
    local clean = {}
    for i = 1, math.min(#list, 30) do
        if tonumber(list[i]) then clean[#clean + 1] = tonumber(list[i]) end
    end
    weaponWounds[source] = clean
end)

RegisterNetEvent('hospital:server:RestoreWeaponDamage', function()
    weaponWounds[source] = nil
end)

Core.Functions.CreateCallback('hospital:GetPlayerStatus', function(source, cb, target)
    target = tonumber(target)
    local Medic = Core.Functions.GetPlayer(source)
    if not target or not isEms(Medic, true) or distance(coordsOf(source), coordsOf(target)) > 5.0 then return cb(nil) end
    local result = { WEAPONWOUNDS = {} }
    local data = injuries[target]
    if data then
        if data.isBleeding > 0 then result.BLEED = data.isBleeding end
        for part, v in pairs(data.limbs) do
            if v.isDamaged then result[part] = v end
        end
    end
    for i, hash in ipairs(weaponWounds[target] or {}) do result.WEAPONWOUNDS[i] = hash end
    cb(result)
end)

-- ── Armour (kept across relogs) ────────────────────────────────────────────

RegisterNetEvent('hospital:server:SetArmor', function(amount)
    local src = source
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return end
    -- never more than the ped really has
    local actual = GetPedArmour(GetPlayerPed(src))
    Player.Functions.SetMetaData('armor', math.max(0, math.min(100, math.floor(tonumber(amount) or 0), actual)))
end)

-- ── EMS: stash and vehicles ────────────────────────────────────────────────

local function near(src, list, maxDist)
    local here = coordsOf(src)
    for i, spot in ipairs(list or {}) do
        if distance(here, spot) <= maxDist then return i end
    end
end

RegisterNetEvent('vanta-ambulancejob:server:OpenStash', function()
    local src = source
    local Player = Core.Functions.GetPlayer(src)
    if not isEms(Player, true) or not near(src, Config.Locations['stash'], 3.0) then return end
    inventory():OpenInventory(src, 'ambulancestash_' .. Player.PlayerData.citizenid)
end)

local function allowedVehicles(grade)
    local list = {}
    for minGrade, vehicles in pairs(Config.AuthorizedVehicles) do
        if grade >= minGrade then
            for model, label in pairs(vehicles) do list[model] = label end
        end
    end
    return list
end

Core.Functions.CreateCallback('vanta-ambulancejob:server:Garage', function(source, cb)
    local Player = Core.Functions.GetPlayer(source)
    if not isEms(Player, true) then return cb(nil) end
    cb(allowedVehicles(Player.PlayerData.job.grade and Player.PlayerData.job.grade.level or 0))
end)

local function spawnFor(src, model, spot, platePrefix)
    local veh = Core.Functions.SpawnVehicle(src, model, spot, true)
    if not veh or not DoesEntityExist(veh) then return nil end
    local plate = platePrefix .. tostring(math.random(1000, 9999))
    SetVehicleNumberPlateText(veh, plate)
    -- keys come from the server (vanta-vehiclekeys refuses keys a client asks for on its own)
    for _, keys in ipairs({ 'vanta-vehiclekeys', 'qb-vehiclekeys' }) do
        if GetResourceState(keys) == 'started' then
            pcall(function() exports[keys]:GiveKeys(src, plate) end)
            break
        end
    end
    return NetworkGetNetworkIdFromEntity(veh)
end

Core.Functions.CreateCallback('vanta-ambulancejob:server:TakeVehicle', function(source, cb, model)
    local Player = Core.Functions.GetPlayer(source)
    if not isEms(Player, true) or not rateLimit(source, 'vehicle', 5) then return cb(nil) end
    local garage = near(source, Config.Locations['vehicle'], 10.0)
    if not garage or type(model) ~= 'string' then return cb(nil) end
    if not allowedVehicles(Player.PlayerData.job.grade and Player.PlayerData.job.grade.level or 0)[model] then return cb(nil) end
    cb(spawnFor(source, model, Config.Locations['vehicle'][garage], Lang:t('info.amb_plate')))
end)

Core.Functions.CreateCallback('vanta-ambulancejob:server:TakeHelicopter', function(source, cb)
    local Player = Core.Functions.GetPlayer(source)
    if not isEms(Player, true) or not rateLimit(source, 'vehicle', 5) then return cb(nil) end
    local pad = near(source, Config.Locations['helicopter'], 10.0)
    if not pad then return cb(nil) end
    cb(spawnFor(source, Config.Helicopter, Config.Locations['helicopter'][pad], Lang:t('info.heli_plate')))
end)

-- ── Commands ───────────────────────────────────────────────────────────────

Core.Commands.Add('911e', Lang:t('info.ems_report'), { { name = 'message', help = Lang:t('info.message_sent') } }, false, function(source, args)
    if not rateLimit(source, '911e', 30) then return notify(source, Lang:t('error.slow_down'), 'error') end
    local message = args[1] and table.concat(args, ' '):sub(1, 200) or Lang:t('info.civ_call')
    alertEms(coordsOf(source), message)
end)

local function emsCommand(name, label, clientEvent)
    Core.Commands.Add(name, label, {}, false, function(source)
        if not isEms(Core.Functions.GetPlayer(source), true) then return notify(source, Lang:t('error.not_ems'), 'error') end
        TriggerClientEvent(clientEvent, source)
    end)
end
emsCommand('status', Lang:t('info.check_health'), 'vanta-ambulancejob:client:CheckStatus')
emsCommand('heal', Lang:t('info.heal_player'), 'vanta-ambulancejob:client:HelpClosestTreat')
emsCommand('revivep', Lang:t('info.revive_player'), 'vanta-ambulancejob:client:HelpClosestRevive')

local function targetOf(source, args)
    local id = tonumber(args[1]) or source
    if id == 0 or not Core.Functions.GetPlayer(id) then
        if source ~= 0 then notify(source, Lang:t('error.not_online'), 'error') end
        return nil
    end
    return id
end

Core.Commands.Add('revive', Lang:t('info.revive_player_a'), { { name = 'id', help = Lang:t('info.player_id') } }, false, function(source, args)
    local id = targetOf(source, args)
    if id then revive(id) end
end, 'admin')

Core.Commands.Add('aheal', Lang:t('info.heal_player_a'), { { name = 'id', help = Lang:t('info.player_id') } }, false, function(source, args)
    local id = targetOf(source, args)
    if not id then return end
    if stateOf(id) ~= 'alive' then revive(id) end
    resetNeeds(id)
    TriggerClientEvent('hospital:client:adminHeal', id)
end, 'admin')

Core.Commands.Add('kill', Lang:t('info.kill'), { { name = 'id', help = Lang:t('info.player_id') } }, false, function(source, args)
    local id = targetOf(source, args)
    if id then TriggerClientEvent('hospital:client:KillPlayer', id) end
end, 'admin')

Core.Commands.Add('setpain', Lang:t('info.pain_level'), { { name = 'id', help = Lang:t('info.player_id') } }, false, function(source, args)
    local id = targetOf(source, args)
    if id then TriggerClientEvent('hospital:client:SetPain', id) end
end, 'admin')

-- txAdmin's heal button (admin only, from the monitor resource)
AddEventHandler('txAdmin:events:healedPlayer', function(eventData)
    if GetInvokingResource() ~= 'monitor' or type(eventData) ~= 'table' or type(eventData.id) ~= 'number' then return end
    local targets = eventData.id == -1 and GetPlayers() or { eventData.id }
    for _, id in ipairs(targets) do
        id = tonumber(id)
        if Core.Functions.GetPlayer(id) then
            revive(id)
            TriggerClientEvent('hospital:client:HealInjuries', id, 'full')
        end
    end
end)

-- ── Cleanup and exports ────────────────────────────────────────────────────

AddEventHandler('playerDropped', function()
    local src = source
    freeBedOf(src)
    life[src], helping[src], using[src], injuries[src], weaponWounds[src], lastAction[src] = nil, nil, nil, nil, nil, nil
end)

AddEventHandler('Vanta:Server:OnPlayerUnload', function(src)
    freeBedOf(src)
    life[src] = nil
end)

exports('GetDoctorCount', function() return #onDutyEms() end)
exports('Revive', function(src) if Core.Functions.GetPlayer(src) then revive(src) end end)
exports('IsDown', function(src) return stateOf(src) ~= 'alive' end)
exports('GetState', stateOf)
