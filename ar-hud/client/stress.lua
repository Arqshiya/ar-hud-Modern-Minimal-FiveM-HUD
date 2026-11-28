-- Stress: an esx_status status ('stress', 0..1000000 like hunger/thirst), so
-- esx_status saves it with the others. Rises from shooting and speeding, falls
-- slowly on its own and with the RemoveStress item (client/controls.lua).
-- Driven by the main loop (MHud.stressTick); no thread of its own.

local hud = MHud
hud.stress = 0

-- Off for now: no status, no gain, no effects, and the HUD hides the stress icon.
local ENABLED = false
hud.stressEnabled = ENABLED

if not ENABLED then
    function MHud.stressTick() end
    return
end

local PER_PERCENT = 10000            -- esx_status points per 1%

local DECAY = 0.05                   -- % lost per esx_status tick (1 s): 100% -> 0 in ~33 min
local SHOT_STRESS = 0.5              -- % per shot fired
local SPEED_LIMIT = 160              -- km/h; driving faster raises stress
local SPEED_STRESS = 0.2             -- % per second above the limit
local SHAKE_FROM = 60                -- % from which the camera shakes now and then
local BLUR_FROM = 90                 -- % from which the screen also blurs briefly

-- Jobs that shoot for work get no stress from it.
local NO_SHOT_STRESS_JOBS = { police = true, sheriff = true }

-- Weapons whose ammo runs down without being a gunshot.
local NOT_A_GUNSHOT = {
    [GetHashKey('WEAPON_UNARMED')] = true,
    [GetHashKey('WEAPON_STUNGUN')] = true,
    [GetHashKey('WEAPON_FIREEXTINGUISHER')] = true,
    [GetHashKey('WEAPON_PETROLCAN')] = true,
    [GetHashKey('WEAPON_HAZARDCAN')] = true,
    [GetHashKey('WEAPON_FLARE')] = true,
    [GetHashKey('WEAPON_SNOWBALL')] = true,
    [GetHashKey('WEAPON_BALL')] = true,
}

-- ============================
--   esx_status registration
-- ============================
-- esx_status calls the tick callback every second; it lives in this resource,
-- so the status is unregistered when ar-hud stops (a dead callback would break
-- esx_status's tick loop, hunger/thirst included).
local registered = false

local function registerStress()
    if registered then return end
    registered = true
    TriggerEvent('esx_status:registerStatus', 'stress', 0, '#b45ce0', function()
        return true
    end, function(status)
        status.remove(DECAY * PER_PERCENT)
    end)
end

-- Fired by esx_status right before it applies the saved values.
AddEventHandler('esx_status:loaded', registerStress)

AddEventHandler('esx:onPlayerLogout', function()
    registered = false
end)

-- ar-hud (re)started while the player is already loaded: esx_status has its
-- statuses, so register stress now (starts at 0 until the next login).
CreateThread(function()
    TriggerEvent('esx_status:getStatus', 'hunger', function()
        registerStress()
    end)
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and registered then
        TriggerEvent('esx_status:unregisterStatus', 'stress')
    elseif name == 'esx_status' then
        -- Its statuses are gone; register again on its next esx_status:loaded.
        registered = false
    end
end)

-- ============================
--   Job (for NO_SHOT_STRESS_JOBS)
-- ============================
local jobName

RegisterNetEvent('esx:playerLoaded', function(xPlayer)
    jobName = xPlayer and xPlayer.job and xPlayer.job.name
end)

RegisterNetEvent('esx:setJob', function(job)
    jobName = job and job.name
end)

CreateThread(function()
    local ok, ESX = pcall(function() return exports.es_extended:getSharedObject() end)
    local job = ok and ESX and ESX.PlayerData and ESX.PlayerData.job
    if job and not jobName then jobName = job.name end
end)

-- ============================
--   Gain + effects (called from the main loop)
-- ============================
local lastWeapon, lastAmmo = 0, -1
local pending = 0.0                  -- % gained since the last flush
local nextSecond = 0
local nextEffect = 0

local function playEffect(stress)
    ShakeGameplayCam('SMALL_EXPLOSION_SHAKE', 0.04 + (stress - SHAKE_FROM) / 100 * 0.12)
    if stress >= BLUR_FROM then
        CreateThread(function()
            TriggerScreenblurFadeIn(700)
            Wait(1200)
            TriggerScreenblurFadeOut(700)
        end)
    end
end

function MHud.stressTick(ped, vehicle)
    -- Shots = ammo going down on the same weapon (reloads only add ammo).
    local weapon = GetSelectedPedWeapon(ped)
    local ammo = GetAmmoInPedWeapon(ped, weapon)
    if weapon == lastWeapon and ammo < lastAmmo and not NOT_A_GUNSHOT[weapon]
        and not NO_SHOT_STRESS_JOBS[jobName or ''] then
        pending = pending + math.min(lastAmmo - ammo, 10) * SHOT_STRESS
    end
    lastWeapon, lastAmmo = weapon, ammo

    local now = GetGameTimer()
    if now < nextSecond then return end
    nextSecond = now + 1000

    if vehicle ~= 0 and GetPedInVehicleSeat(vehicle, -1) == ped
        and not IsPedInAnyHeli(ped) and not IsPedInAnyPlane(ped)
        and GetEntitySpeed(vehicle) * 3.6 > SPEED_LIMIT then
        pending = pending + SPEED_STRESS
    end

    if pending > 0 then
        TriggerEvent('esx_status:add', 'stress', math.floor(pending * PER_PERCENT))
        hud.stress = math.min(100, hud.stress + pending)
        pending = 0.0
    end

    -- Higher stress = more frequent effects (every 25 s at 60%, ~9 s at 100%).
    if hud.stress >= SHAKE_FROM and now >= nextEffect and not IsEntityDead(ped) then
        nextEffect = now + math.floor(25000 - (hud.stress - SHAKE_FROM) * 400)
        playEffect(hud.stress)
    end
end
