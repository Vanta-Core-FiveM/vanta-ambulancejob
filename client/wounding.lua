local prevPos = nil
onPainKillers = false
local painkillerAmount = 0

-- Functions

local function DoBleedAlert()
    if not isDead and tonumber(isBleeding) > 0 then
        Util.Notify(Lang:t('info.bleed_alert', { bleedstate = Config.BleedingStates[tonumber(isBleeding)].label }), 'error', 5000)
    end
end

local function RemoveBleed(level)
    if isBleeding ~= 0 then
        if isBleeding - level < 0 then
            isBleeding = 0
        else
            isBleeding = isBleeding - level
        end
        DoBleedAlert()
    end
end

local function ApplyBleed(level)
    if isBleeding ~= 4 then
        if isBleeding + level > 4 then
            isBleeding = 4
        else
            isBleeding = isBleeding + level
        end
        DoBleedAlert()
    end
end

-- Events

-- Medical items on yourself: the server starts the use and takes the item when the bar finishes;
-- the effect is applied here once it has (vanta-ambulancejob:client:ItemEffect).
local ITEM_USE = {
    ifaks = { label = 'progress.ifaks', anim = { dict = 'mp_suicide', clip = 'pill', flags = 49 } },
    bandage = { label = 'progress.bandage', anim = { dict = 'anim@amb@business@weed@weed_inspecting_high_dry@', clip = 'weed_inspecting_high_base_inspector', flags = 49 } },
    painkillers = { label = 'progress.painkillers', anim = { dict = 'mp_suicide', clip = 'pill', flags = 49 } },
}

RegisterNetEvent('vanta-ambulancejob:client:UseItem', function(item, duration)
    local use = ITEM_USE[item]
    if not use then return end
    Util.Progress({ name = 'use_' .. item, label = Lang:t(use.label), duration = duration, anim = use.anim }, function()
        TriggerServerEvent('vanta-ambulancejob:server:FinishItem', true)
    end, function()
        TriggerServerEvent('vanta-ambulancejob:server:FinishItem', false)
        Util.Notify(Lang:t('error.canceled'), 'error')
    end)
end)

RegisterNetEvent('vanta-ambulancejob:client:ItemEffect', function(item)
    local ped = PlayerPedId()
    if item == 'ifaks' then
        SetEntityHealth(ped, math.min(GetEntityMaxHealth(ped), GetEntityHealth(ped) + 10))
        if painkillerAmount < 3 then painkillerAmount = painkillerAmount + 1 end
        CreateThread(PainKillerLoop)
        if math.random(1, 100) < 50 then RemoveBleed(1) end
    elseif item == 'bandage' then
        SetEntityHealth(ped, math.min(GetEntityMaxHealth(ped), GetEntityHealth(ped) + 10))
        if math.random(1, 100) < 50 then RemoveBleed(1) end
        if math.random(1, 100) < 7 then ResetPartial() end
    elseif item == 'painkillers' then
        if painkillerAmount < 3 then painkillerAmount = painkillerAmount + 1 end
        CreateThread(PainKillerLoop)
    end
end)

-- Threads

function PainKillerLoop(pkAmount)
    if not onPainKillers then
        if pkAmount then
            painkillerAmount = pkAmount
        end
        onPainKillers = true
        while onPainKillers do
            Wait(1)
            painkillerAmount = painkillerAmount - 1
            Wait(Config.PainkillerInterval * 1000)
            if painkillerAmount <= 0 then
                painkillerAmount = 0
                onPainKillers = false
            end
        end
    end
end

exports('PainKillerLoop', PainKillerLoop)

CreateThread(function()
    while true do
        if #injured > 0 then
            local level = 0
            for _, v in pairs(injured) do
                if v.severity > level then
                    level = v.severity
                end
            end
            SetPedMoveRateOverride(PlayerPedId(), Config.MovementRate[level])
            Wait(5)
        else
            Wait(1000)
        end
    end
end)

CreateThread(function()
    Wait(2500)
    prevPos = GetEntityCoords(PlayerPedId(), true)
    while true do
        Wait(1000)
        if isBleeding > 0 and not onPainKillers then
            local player = PlayerPedId()
            if bleedTickTimer >= Config.BleedTickRate and not isInHospitalBed then
                if not isDead and not InLaststand then
                    if isBleeding > 0 then
                        if fadeOutTimer + 1 == Config.FadeOutTimer then
                            if blackoutTimer + 1 == Config.BlackoutTimer then
                                SetFlash(0, 0, 100, 7000, 100)

                                DoScreenFadeOut(500)
                                while not IsScreenFadedOut() do
                                    Wait(0)
                                end

                                if not IsPedRagdoll(player) and IsPedOnFoot(player) and not IsPedSwimming(player) then
                                    ShakeGameplayCam('SMALL_EXPLOSION_SHAKE', 0.08) -- change this float to increase/decrease camera shake
                                    SetPedToRagdollWithFall(player, 7500, 9000, 1, GetEntityForwardVector(player), 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
                                end

                                Wait(1500)
                                DoScreenFadeIn(1000)
                                blackoutTimer = 0
                            else
                                DoScreenFadeOut(500)
                                while not IsScreenFadedOut() do
                                    Wait(0)
                                end
                                DoScreenFadeIn(500)

                                if isBleeding > 3 then
                                    blackoutTimer = blackoutTimer + 2
                                else
                                    blackoutTimer = blackoutTimer + 1
                                end
                            end

                            fadeOutTimer = 0
                        else
                            fadeOutTimer = fadeOutTimer + 1
                        end

                        local bleedDamage = tonumber(isBleeding) * Config.BleedTickDamage
                        ApplyDamageToPed(player, bleedDamage, false)
                        DoBleedAlert()
                        playerHealth = playerHealth - bleedDamage
                        local randX = math.random() + math.random(-1, 1)
                        local randY = math.random() + math.random(-1, 1)
                        local coords = GetOffsetFromEntityInWorldCoords(player, randX, randY, 0)
                        TriggerServerEvent('evidence:server:CreateBloodDrop', Core.Functions.GetPlayerData().citizenid, Core.Functions.GetPlayerData().metadata['bloodtype'], coords)

                        if advanceBleedTimer >= Config.AdvanceBleedTimer then
                            ApplyBleed(1)
                            advanceBleedTimer = 0
                        else
                            advanceBleedTimer = advanceBleedTimer + 1
                        end
                    end
                end
                bleedTickTimer = 0
            else
                if math.floor(bleedTickTimer % (Config.BleedTickRate / 10)) == 0 then
                    local currPos = GetEntityCoords(player, true)
                    local moving = #(vector2(prevPos.x, prevPos.y) - vector2(currPos.x, currPos.y))
                    if (moving > 1 and not IsPedInAnyVehicle(player)) and isBleeding > 2 then
                        advanceBleedTimer = advanceBleedTimer + Config.BleedMovementAdvance
                        bleedTickTimer = bleedTickTimer + Config.BleedMovementTick
                        prevPos = currPos
                    else
                        bleedTickTimer = bleedTickTimer + 1
                    end
                end
                bleedTickTimer = bleedTickTimer + 1
            end
        end
    end
end)
