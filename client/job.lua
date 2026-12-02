-- The EMS job: duty, personal stash, vehicles and helicopter, the hospital elevator, and checking a
-- patient's injuries. Vehicles are spawned by the server (it checks the job, grade and garage);
-- menus are drawn by the page (no qb-menu).

local PlayerJob = {}
local onDuty = false

local function isEms()
    return PlayerJob and (PlayerJob.name == 'ambulance' or PlayerJob.type == 'ems')
end

local function refreshJob()
    local data = Core.Functions.GetPlayerData() or {}
    PlayerJob = data.job or {}
    onDuty = PlayerJob.onduty == true
end

RegisterNetEvent('Vanta:Client:OnPlayerLoaded', function() SetTimeout(1000, refreshJob) end)
RegisterNetEvent('Vanta:Client:OnJobUpdate', function(job) PlayerJob = job or {} onDuty = PlayerJob.onduty == true end)
RegisterNetEvent('Vanta:Client:SetDuty', function(duty) onDuty = duty == true end)
RegisterNetEvent('Vanta:Client:OnPlayerUpdated', function(key, val)
    if key == 'job' then PlayerJob = val or {} onDuty = PlayerJob.onduty == true
    elseif key == 'all' and val then PlayerJob = val.job or {} onDuty = PlayerJob.onduty == true end
end)
AddEventHandler('onClientResourceStart', function(resource)
    if resource == GetCurrentResourceName() and LocalPlayer.state.isLoggedIn then refreshJob() end
end)

-- ── Menus (drawn by the page) ──────────────────────────────────────────────

local menuCallback = nil

--- Opens a list menu. items = { { label, sub } }; onSelect(index) runs when one is picked.
function OpenMenu(title, items, onSelect)
    menuCallback = onSelect
    SetNuiFocus(true, true)
    Util.Ui('menu', { show = true, title = title, items = items })
end

local function closeMenu()
    menuCallback = nil
    SetNuiFocus(false, false)
    Util.Ui('menu', { show = false })
end

RegisterNUICallback('menuSelect', function(data, cb)
    local fn = menuCallback
    closeMenu()
    cb('ok')
    if fn and type(data) == 'table' and tonumber(data.index) then CreateThread(function() fn(tonumber(data.index)) end) end
end)

RegisterNUICallback('menuClose', function(_, cb)
    closeMenu()
    cb('ok')
end)

-- ── Vehicles ───────────────────────────────────────────────────────────────

local function setupVehicle(netId, model)
    local timeout = GetGameTimer() + 5000
    while not NetworkDoesNetworkIdExist(netId) and GetGameTimer() < timeout do Wait(10) end
    local veh = NetToVeh(netId)
    if veh == 0 then return end
    local settings = Config.VehicleSettings[model]
    if settings and settings.extras then Core.Shared.SetDefaultVehicleExtras(veh, settings.extras) end
    for _, fuel in ipairs({ 'vanta-fuel', 'LegacyFuel', 'cdn-fuel', 'ps-fuel', 'qb-fuel' }) do
        if GetResourceState(fuel) == 'started' then
            pcall(function() exports[fuel]:SetFuel(veh, 100.0) end)
            break
        end
    end
    TriggerEvent('vehiclekeys:client:SetOwner', Core.Functions.GetPlate(veh))
    SetVehicleEngineOn(veh, true, true, false)
end

local function storeOrOpen(spawnHeli)
    local ped = PlayerPedId()
    if IsPedInAnyVehicle(ped, false) then
        return Core.Functions.DeleteVehicle(GetVehiclePedIsIn(ped, false))
    end
    if spawnHeli then
        local netId = Core.Functions.TriggerCallback('vanta-ambulancejob:server:TakeHelicopter')
        if netId then setupVehicle(netId, Config.Helicopter) end
        return
    end
    local allowed = Core.Functions.TriggerCallback('vanta-ambulancejob:server:Garage')
    if not allowed then return end
    local models, items = {}, {}
    for model, label in pairs(allowed) do
        models[#models + 1] = model
        items[#items + 1] = { label = label, sub = model }
    end
    OpenMenu(Lang:t('menu.amb_vehicles'), items, function(index)
        local model = models[index]
        local netId = model and Core.Functions.TriggerCallback('vanta-ambulancejob:server:TakeVehicle', model)
        if netId then setupVehicle(netId, model) end
    end)
end

-- ── Elevator (roof ↔ main floor, at the same hospital) ─────────────────────

local function teleport(coords)
    local ped = PlayerPedId()
    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do Wait(10) end
    SetEntityCoords(ped, coords.x, coords.y, coords.z, false, false, false, false)
    SetEntityHeading(ped, type(coords) == 'vector4' and coords.w or GetEntityHeading(ped))
    Wait(100)
    DoScreenFadeIn(1000)
end

local function nearestIndex(list)
    local here, best, bestDist = GetEntityCoords(PlayerPedId()), nil, math.huge
    for i, v in ipairs(list) do
        local d = #(here - vector3(v.x, v.y, v.z))
        if d < bestDist then best, bestDist = i, d end
    end
    return best
end

-- ── Patient status ─────────────────────────────────────────────────────────

RegisterNetEvent('vanta-ambulancejob:client:CheckStatus', function()
    local _, serverId = Util.ClosestPlayer(5.0)
    if not serverId then return Util.Notify(Lang:t('error.no_player'), 'error') end
    local result = Core.Functions.TriggerCallback('hospital:GetPlayerStatus', serverId)
    if not result then return Util.Notify(Lang:t('error.no_player'), 'error') end
    local items = {}
    if result.BLEED and result.BLEED > 0 then
        items[#items + 1] = { label = Lang:t('info.is_status', { status = Config.BleedingStates[result.BLEED].label }) }
    end
    for part, v in pairs(result) do
        if part ~= 'BLEED' and part ~= 'WEAPONWOUNDS' then
            items[#items + 1] = { label = ('%s (%s)'):format(v.label, Config.WoundStates[v.severity] or '?') }
        end
    end
    for _, hash in ipairs(result.WEAPONWOUNDS or {}) do
        local w = Core.Shared.Weapons[hash]
        if w and w.damagereason then items[#items + 1] = { label = w.damagereason } end
    end
    if #items == 0 then return Util.Notify(Lang:t('success.healthy_player'), 'success') end
    items[#items + 1] = { label = Lang:t('menu.treat'), sub = Lang:t('menu.treat_sub') }
    OpenMenu(Lang:t('menu.status'), items, function(index)
        if index == #items then HelpClosest('treat') end
    end)
end)

-- ── Duty ───────────────────────────────────────────────────────────────────

local function toggleDuty()
    TriggerServerEvent('Vanta:ToggleDuty')
end

-- ── Zones ──────────────────────────────────────────────────────────────────

local prompt = nil

CreateThread(function()
    while true do
        if prompt and isEms() and not isDead and not InLaststand then
            if IsControlJustPressed(0, 38) then
                local action = prompt
                CreateThread(action)
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

local function zone(center, size, textFn, action, needDuty)
    Zones.AddBox(center, size, size, { minZ = center.z - 2, maxZ = center.z + 2 }, function()
        if not isEms() or (needDuty and not onDuty) then return end
        prompt = action
        exports['vanta-core']:DrawText(textFn(), 'left')
    end, function()
        prompt = nil
        exports['vanta-core']:HideText()
    end)
end

local function target(name, center, size, label, icon, action, needDuty, distance)
    exports['vanta-target']:AddBoxZone(name, vector3(center.x, center.y, center.z), size, size, { name = name, heading = -20, minZ = center.z - 2, maxZ = center.z + 2 }, {
        options = { {
            icon = icon,
            label = label,
            action = function() CreateThread(action) end,
            canInteract = function() return isEms() and (not needDuty or onDuty) end,
        } },
        distance = distance or 2.0,
    })
end

CreateThread(function()
    if Config.UseTarget then while GetResourceState('vanta-target') ~= 'started' do Wait(100) end end -- target points need it running
    local L = Config.Locations
    for i, v in ipairs(L['duty']) do
        if Config.UseTarget then target('vanta_ems_duty' .. i, v, 1.5, Lang:t('text.duty'), 'fas fa-clipboard', toggleDuty, false)
        else zone(v, 1.5, function() return onDuty and Lang:t('text.offduty_button') or Lang:t('text.onduty_button') end, toggleDuty, false) end
    end
    for i, v in ipairs(L['stash']) do
        local open = function() TriggerServerEvent('vanta-ambulancejob:server:OpenStash') end
        if Config.UseTarget then target('vanta_ems_stash' .. i, v, 1.0, Lang:t('text.pstash'), 'fas fa-box', open, true)
        else zone(v, 1.0, function() return Lang:t('text.pstash_button') end, open, true) end
    end
    -- garage spots: target the spot on foot to take one out, or from the driver's seat to store it
    for i, v in ipairs(L['vehicle']) do
        local action = function() storeOrOpen(false) end
        if Config.UseTarget then target('vanta_ems_vehicle' .. i, v, 5.0, Lang:t('text.veh'), 'fas fa-truck-medical', action, true, 4.0)
        else zone(v, 5.0, function() return Lang:t('text.veh_button') end, action, true) end
    end
    for i, v in ipairs(L['helicopter']) do
        local action = function() storeOrOpen(true) end
        if Config.UseTarget then target('vanta_ems_heli' .. i, v, 5.0, Lang:t('text.heli'), 'parachute', action, true, 4.0)
        else zone(v, 5.0, function() return Lang:t('text.heli_button') end, action, true) end
    end
    for _, v in ipairs(L['roof']) do
        local down = function() local i = nearestIndex(L['roof']) if L['main'][i] then teleport(L['main'][i]) end end
        if Config.UseTarget then target('vanta_ems_roof' .. _, v, 2.0, Lang:t('text.elevator'), 'fas fa-hand-point-down', down, true)
        else zone(v, 2.0, function() return Lang:t('text.elevator_main') end, down, true) end
    end
    for _, v in ipairs(L['main']) do
        local up = function() local i = nearestIndex(L['main']) if L['roof'][i] then teleport(L['roof'][i]) end end
        if Config.UseTarget then target('vanta_ems_main' .. _, v, 1.5, Lang:t('text.elevator'), 'fas fa-hand-point-up', up, true)
        else zone(v, 1.5, function() return Lang:t('text.elevator_roof') end, up, true) end
    end
end)
