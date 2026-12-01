-- Hospitals: check-in desks, beds, and getting in and out of them. The server picks the bed, bills the
-- player and heals them; this file shows it.

local getOutDict, getOutAnim = 'switch@franklin@bed', 'sleep_getup_rubeyes'
CanLeaveBed = true
local bedCam, bedObject, bedData = nil, nil, nil
local taken = {} -- ['h:b'] = true

local function bedKey(hospital, bed) return ('%s:%s'):format(hospital, bed) end

local function bedSpot(hospital, bed)
    if hospital == 'jail' then return Config.Locations['jailbeds'][bed] end
    local h = Config.Locations['hospital'][hospital]
    return h and h.beds[bed]
end

RegisterNetEvent('vanta-ambulancejob:client:SetBed', function(hospital, bed, isTaken)
    taken[bedKey(hospital, bed)] = isTaken or nil
end)

-- ── In bed ─────────────────────────────────────────────────────────────────

local function enterBed(spot)
    isInHospitalBed = true
    CanLeaveBed = false
    local ped = PlayerPedId()
    DoScreenFadeOut(1000)
    while not IsScreenFadedOut() do Wait(100) end
    if IsPedDeadOrDying(ped, true) or isDead then
        local pos = GetEntityCoords(ped, true)
        NetworkResurrectLocalPlayer(pos.x, pos.y, pos.z, GetEntityHeading(ped), true, false)
        ped = PlayerPedId()
    end
    bedObject = GetClosestObjectOfType(spot.coords.x, spot.coords.y, spot.coords.z, 1.0, spot.model, false, false, false)
    if bedObject ~= 0 then FreezeEntityPosition(bedObject, true) end
    SetEntityCoords(ped, spot.coords.x, spot.coords.y, spot.coords.z + 0.02, false, false, false, false)
    Wait(500)
    FreezeEntityPosition(ped, true)
    if Util.LoadAnimDict(inBedDict) then
        TaskPlayAnim(ped, inBedDict, inBedAnim, 8.0, 1.0, -1, 1, 0, false, false, false)
    end
    SetEntityHeading(ped, spot.coords.w)

    bedCam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    SetCamActive(bedCam, true)
    RenderScriptCams(true, false, 1, true, true)
    AttachCamToPedBone(bedCam, ped, 31085, 0, 1.0, 1.0, true)
    SetCamFov(bedCam, 90.0)
    local heading = GetEntityHeading(ped)
    heading = heading > 180 and heading - 180 or heading + 180
    SetCamRot(bedCam, -45.0, 0.0, heading, 2)
    DoScreenFadeIn(1000)
    Wait(1000)
    FreezeEntityPosition(ped, true)
end

local function leaveBed()
    local ped = PlayerPedId()
    exports['vanta-core']:HideText()
    FreezeEntityPosition(ped, false)
    SetEntityInvincible(ped, false)
    if bedData then SetEntityHeading(ped, bedData.coords.w + 90) end
    if Util.LoadAnimDict(getOutDict) then
        TaskPlayAnim(ped, getOutDict, getOutAnim, 100.0, 1.0, -1, 8, -1, false, false, false)
    end
    Wait(4000)
    ClearPedTasks(ped)
    TriggerServerEvent('vanta-ambulancejob:server:LeaveBed')
    RenderScriptCams(false, true, 200, true, true)
    if bedCam then DestroyCam(bedCam, false) end
    bedCam, bedObject, bedData = nil, nil, nil
    isInHospitalBed = false
    local meta = Core.Functions.GetPlayerData().metadata or {}
    if (tonumber(meta.injail) or 0) > 0 then TriggerEvent('prison:client:Enter', meta.injail) end
end

-- The server put us in a bed: `heal` means we're being treated (revived after a short wait)
RegisterNetEvent('vanta-ambulancejob:client:SendToBed', function(hospital, bed, heal)
    local spot = bedSpot(hospital, bed)
    if not spot then return end
    bedData = spot
    Util.Ui('death', { show = false })
    enterBed(spot)
    if heal then
        Util.Notify(Lang:t('success.being_helped'), 'success')
    else
        CanLeaveBed = true
    end
end)

-- E gets out of bed once you're allowed to
CreateThread(function()
    local shown = false
    while true do
        if isInHospitalBed and CanLeaveBed then
            if not shown then
                exports['vanta-core']:DrawText(Lang:t('text.bed_out'), 'left')
                shown = true
            end
            if IsControlJustReleased(0, 38) then
                shown = false
                leaveBed()
            end
            Wait(0)
        else
            if shown then exports['vanta-core']:HideText() shown = false end
            Wait(500)
        end
    end
end)

-- ── Check-in desks and beds you can lie in ─────────────────────────────────

local function checkIn()
    if isDead then return end
    if DoctorCount >= Config.MinimalDoctors then
        return TriggerServerEvent('vanta-ambulancejob:server:CheckIn') -- calls a doctor instead
    end
    Util.Progress({
        name = 'hospital_checkin',
        label = Lang:t('progress.checking_in'),
        duration = 2000,
        disableMovement = true,
        disableCarMovement = true,
        anim = { dict = 'missheistdockssetup1clipboard@base', clip = 'base', flags = 33 },
        prop = { model = 'prop_notepad_01', bone = 18905, coords = vec3(0.1, 0.02, 0.05), rotation = vec3(10.0, 0.0, 0.0) },
    }, function()
        TriggerServerEvent('vanta-ambulancejob:server:CheckIn')
    end)
end

local function layInBed(hospital, bed)
    if taken[bedKey(hospital, bed)] then return Util.Notify(Lang:t('error.beds_taken'), 'error') end
    TriggerServerEvent('vanta-ambulancejob:server:LayInBed', hospital, bed)
end

-- A prompt while standing in a zone; E runs the action
local prompt = nil
CreateThread(function()
    while true do
        if prompt and not isInHospitalBed and not isDead and not InLaststand then
            if IsControlJustPressed(0, 38) then
                local action = prompt.action
                CreateThread(action)
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

local function showPrompt(text, action)
    prompt = { action = action }
    exports['vanta-core']:DrawText(text, 'left')
end

local function hidePrompt()
    prompt = nil
    exports['vanta-core']:HideText()
end

CreateThread(function()
    if Config.UseTarget then while GetResourceState('vanta-target') ~= 'started' do Wait(100) end end -- target points need it running
    Core.Functions.TriggerCallback('vanta-ambulancejob:server:Beds', function(list)
        for _, key in ipairs(list or {}) do taken[key] = true end
    end)

    for i, v in ipairs(Config.Locations['checking']) do
        if Config.UseTarget then
            exports['vanta-target']:AddBoxZone('vanta_checkin' .. i, v, 3.5, 2, { name = 'vanta_checkin' .. i, heading = -72, minZ = v.z - 2, maxZ = v.z + 2 }, {
                options = { { icon = 'fas fa-clipboard', label = Lang:t('text.check'), action = function() CreateThread(checkIn) end } },
                distance = 1.5,
            })
        else
            Zones.AddBox(v, 3.5, 2, { heading = -72, minZ = v.z - 2, maxZ = v.z + 2 }, function()
                showPrompt(DoctorCount >= Config.MinimalDoctors and Lang:t('text.call_doc') or Lang:t('text.check_in'), checkIn)
            end, hidePrompt)
        end
    end

    for h, hospital in ipairs(Config.Locations['hospital']) do
        for b, spot in ipairs(hospital.beds) do
            if Config.UseTarget then
                exports['vanta-target']:AddBoxZone(('vanta_bed_%d_%d'):format(h, b), spot.coords.xyz, 2.5, 2.3, { name = ('vanta_bed_%d_%d'):format(h, b), heading = -20, minZ = spot.coords.z - 1, maxZ = spot.coords.z + 1 }, {
                    options = { { icon = 'fas fa-bed', label = Lang:t('text.lie_bed_target'), action = function() layInBed(h, b) end } },
                    distance = 1.5,
                })
            else
                Zones.AddBox(spot.coords.xyz, 2.5, 2.3, { heading = -20, minZ = spot.coords.z - 1, maxZ = spot.coords.z + 1 }, function()
                    if not isInHospitalBed then showPrompt(Lang:t('text.lie_bed'), function() layInBed(h, b) end) end
                end, hidePrompt)
            end
        end
    end
end)
