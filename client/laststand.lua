-- Last stand: badly hurt but not dead yet. You lie on the ground, can call for help, and bleed out after
-- Config.ReviveInterval seconds. The server is told when you go down, so it can check revives against it.

InLaststand = false
LaststandTime = 0
lastStandDict = 'combat@damage@writhe'
lastStandAnim = 'writhe_loop'
isEscorted = false
local isEscorting = false

local function resurrectInPlace(ped)
    local pos = GetEntityCoords(ped)
    local heading = GetEntityHeading(ped)
    if IsPedInAnyVehicle(ped, false) then
        local veh = GetVehiclePedIsIn(ped, false)
        for seat = -1, GetVehicleModelNumberOfSeats(GetEntityModel(veh)) - 2 do
            if GetPedInVehicleSeat(veh, seat) == ped then
                NetworkResurrectLocalPlayer(pos.x, pos.y, pos.z + 0.5, heading, true, false)
                SetPedIntoVehicle(ped, veh, seat)
                return
            end
        end
    end
    NetworkResurrectLocalPlayer(pos.x, pos.y, pos.z + 0.5, heading, true, false)
end
ResurrectInPlace = resurrectInPlace

function SetLaststand(down)
    local ped = PlayerPedId()
    if down then
        Wait(1000)
        while GetEntitySpeed(ped) > 0.5 or IsPedRagdoll(ped) do Wait(10) end
        LaststandTime = Config.ReviveInterval
        resurrectInPlace(ped)
        ped = PlayerPedId()
        SetEntityHealth(ped, 150)
        if IsPedInAnyVehicle(ped, false) then
            Util.LoadAnimDict('veh@low@front_ps@idle_duck')
            TaskPlayAnim(ped, 'veh@low@front_ps@idle_duck', 'sit', 1.0, 8.0, -1, 1, -1, false, false, false)
        else
            Util.LoadAnimDict(lastStandDict)
            TaskPlayAnim(ped, lastStandDict, lastStandAnim, 1.0, 8.0, -1, 1, -1, false, false, false)
        end
        InLaststand = true
        TriggerServerEvent('vanta-ambulancejob:server:Downed')
        CreateThread(function()
            while InLaststand do
                LaststandTime -= 1
                Util.Ui('death', {
                    show = true,
                    state = 'down',
                    seconds = math.max(0, LaststandTime),
                    canCall = LaststandTime <= Config.MinimumRevive,
                    minimumRevive = Config.MinimumRevive,
                    called = emsNotified,
                })
                if LaststandTime <= 0 then
                    Util.Notify(Lang:t('error.bled_out'), 'error')
                    SetLaststand(false)
                    local killer, weapon = NetworkGetEntityKillerOfPlayer(PlayerId())
                    deathTime = 0
                    OnDeath(killer, weapon)
                    DeathTimer()
                    break
                end
                Wait(1000)
            end
        end)
    else
        StopAnimTask(ped, lastStandDict, lastStandAnim, 1.0)
        InLaststand = false
        LaststandTime = 0
    end
end

-- Escort state from police resources (being carried stops the writhe animation)
RegisterNetEvent('hospital:client:SetEscortingState', function(escorting) isEscorting = escorting == true end)
RegisterNetEvent('hospital:client:isEscorted', function(escorted) isEscorted = escorted == true end)

-- ── Helping someone who is down (first aid kit, or EMS) ───────────────────

local helpingNow = false

--- Starts a revive or treatment on the closest player. The server checks distance, job and items,
--- times it, and applies it when the bar finishes.
function HelpClosest(kind)
    if helpingNow or isEscorting then return Util.Notify(Lang:t('error.impossible'), 'error') end
    local _, serverId = Util.ClosestPlayer(Config.ReviveDistance)
    if not serverId then return Util.Notify(Lang:t('error.no_player'), 'error') end
    local res = Core.Functions.TriggerCallback('vanta-ambulancejob:server:StartHelp', serverId, kind)
    if not res or res.error then return Util.Notify(Lang:t('error.' .. ((res and res.error) or 'impossible')), 'error') end
    helpingNow = true
    Util.Progress({
        name = 'hospital_' .. kind,
        label = Lang:t(kind == 'revive' and 'progress.revive' or 'progress.healing'),
        duration = res.duration,
        anim = { dict = healAnimDict, clip = healAnim, flags = 1 },
    }, function()
        helpingNow = false
        TriggerServerEvent('vanta-ambulancejob:server:FinishHelp', true)
    end, function()
        helpingNow = false
        TriggerServerEvent('vanta-ambulancejob:server:FinishHelp', false)
        Util.Notify(Lang:t('error.canceled'), 'error')
    end)
end

RegisterNetEvent('vanta-ambulancejob:client:HelpClosest', function(kind) CreateThread(function() HelpClosest(kind) end) end)
RegisterNetEvent('vanta-ambulancejob:client:HelpClosestRevive', function() CreateThread(function() HelpClosest('revive') end) end)
RegisterNetEvent('vanta-ambulancejob:client:HelpClosestTreat', function() CreateThread(function() HelpClosest('treat') end) end)
