-- Dead: after bleeding out (or a fatal hit while down). A timer runs, then holding E respawns you at
-- the nearest hospital for a bill. The server keeps its own timer and refuses an early respawn.

local deadAnimDict = 'dead'
local deadAnim = 'dead_a'
local HOLD_SECONDS = 3
deathTime = 0
emsNotified = false

local function weaponLabel(hash)
    local w = Core.Shared.Weapons and Core.Shared.Weapons[hash]
    return w and w.label or Lang:t('info.wep_unknown')
end

function OnDeath(killerPed, weapon)
    if isDead then return end
    isDead = true
    local killerId
    if killerPed and killerPed ~= 0 and IsEntityAPed(killerPed) and IsPedAPlayer(killerPed) then
        killerId = GetPlayerServerId(NetworkGetPlayerIndexFromPed(killerPed))
    end
    TriggerServerEvent('vanta-ambulancejob:server:Died', killerId, weaponLabel(weapon))

    local ped = PlayerPedId()
    while GetEntitySpeed(ped) > 0.5 or IsPedRagdoll(ped) do Wait(10) end
    if not isDead then return end
    ResurrectInPlace(ped)
    ped = PlayerPedId()
    SetEntityInvincible(ped, true)
    SetEntityHealth(ped, GetEntityMaxHealth(ped))
    if IsPedInAnyVehicle(ped, false) then
        Util.LoadAnimDict('veh@low@front_ps@idle_duck')
        TaskPlayAnim(ped, 'veh@low@front_ps@idle_duck', 'sit', 1.0, 1.0, -1, 1, 0, 0, 0, 0)
    else
        Util.LoadAnimDict(deadAnimDict)
        TaskPlayAnim(ped, deadAnimDict, deadAnim, 1.0, 1.0, -1, 1, 0, 0, 0, 0)
    end
end

-- Counts down, then waits for E to be held to respawn
function DeathTimer()
    CreateThread(function()
        local held = 0
        while isDead do
            if deathTime > 0 then deathTime -= 1 end
            if isInHospitalBed then
                Util.Ui('death', { show = false })
            elseif deathTime > 0 then
                Util.Ui('death', { show = true, state = 'dead', seconds = deathTime })
            else
                held = IsControlPressed(0, 38) and held + 1 or 0
                Util.Ui('death', { show = true, state = 'respawn', hold = held, holdNeeded = HOLD_SECONDS, cost = Config.BillCost })
                if held >= HOLD_SECONDS then
                    held = 0
                    TriggerServerEvent('vanta-ambulancejob:server:Respawn')
                    TriggerEvent('police:client:DeEscort')
                end
            end
            Wait(1000)
        end
        Util.Ui('death', { show = false })
    end)
end

-- Going down and dying come from the game's damage event
AddEventHandler('gameEventTriggered', function(event, data)
    if event ~= 'CEventNetworkEntityDamage' then return end
    local victim, attacker, victimDied, weapon = data[1], data[2], data[4], data[7]
    if not IsEntityAPed(victim) or not victimDied then return end
    if NetworkGetPlayerIndexFromPed(victim) ~= PlayerId() or not IsEntityDead(PlayerPedId()) then return end
    if not InLaststand then
        SetLaststand(true)
    elseif not isDead then
        SetLaststand(false)
        deathTime = Config.DeathTime
        OnDeath(attacker, weapon)
        DeathTimer()
    end
end)

-- Controls and animations while down or dead
CreateThread(function()
    while true do
        if isDead or InLaststand then
            local ped = PlayerPedId()
            if IsPauseMenuActive() then SetFrontendActive(false) end
            DisableAllControlActions(0)
            for _, control in ipairs({ 0, 1, 2, 38, 46, 47, 213, 245, 249, 288, 322 }) do
                EnableControlAction(0, control, true)
            end

            if isDead then
                local dict, clip = deadAnimDict, deadAnim
                if IsPedInAnyVehicle(ped, false) then
                    dict, clip = 'veh@low@front_ps@idle_duck', 'sit'
                elseif isInHospitalBed then
                    dict, clip = inBedDict, inBedAnim
                end
                if not IsEntityPlayingAnim(ped, dict, clip, 3) then
                    Util.LoadAnimDict(dict)
                    TaskPlayAnim(ped, dict, clip, 1.0, 1.0, -1, 1, 0, 0, 0, 0)
                end
                SetCurrentPedWeapon(ped, `WEAPON_UNARMED`, true)
            else
                -- last stand: G calls for help once the timer allows it
                if LaststandTime <= Config.MinimumRevive and not emsNotified and IsControlJustPressed(0, 47) then
                    emsNotified = true
                    TriggerServerEvent('vanta-ambulancejob:server:RequestHelp')
                end
                local dict, clip = lastStandDict, lastStandAnim
                if IsPedInAnyVehicle(ped, false) then dict, clip = 'veh@low@front_ps@idle_duck', 'sit' end
                if isEscorted then
                    if IsEntityPlayingAnim(ped, dict, clip, 3) then StopAnimTask(ped, dict, clip, 3) end
                elseif not IsEntityPlayingAnim(ped, dict, clip, 3) then
                    Util.LoadAnimDict(dict)
                    TaskPlayAnim(ped, dict, clip, 1.0, 1.0, -1, 1, 0, 0, 0, 0)
                end
            end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

-- After a relog: a character that was down or dead stays that way
local function restoreState()
    local state, armor = Core.Functions.TriggerCallback('vanta-ambulancejob:server:LoadState')
    SetPedArmour(PlayerPedId(), tonumber(armor) or 0)
    if state == 'dead' then
        deathTime = Config.DeathTime
        OnDeath()
        DeathTimer()
    elseif state == 'laststand' then
        SetLaststand(true)
    end
end

RegisterNetEvent('Vanta:Client:OnPlayerLoaded', function()
    -- dying is handled here: stop spawnmanager respawning us as a random character
    if GetResourceState('spawnmanager') == 'started' then exports.spawnmanager:setAutoSpawn(false) end
    CreateThread(function()
        Wait(5000)
        local ped, player = PlayerPedId(), PlayerId()
        SetEntityMaxHealth(ped, 200)
        SetEntityHealth(ped, 200)
        SetPlayerHealthRechargeMultiplier(player, 0.0)
        SetPlayerHealthRechargeLimit(player, 0.0)
        restoreState()
    end)
end)

-- Resource restarted while playing
AddEventHandler('onClientResourceStart', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    if GetResourceState('spawnmanager') == 'started' then exports.spawnmanager:setAutoSpawn(false) end
    if LocalPlayer.state.isLoggedIn then CreateThread(restoreState) end
end)
