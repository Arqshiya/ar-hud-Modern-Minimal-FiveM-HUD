-- Gameplay controls kept from the previous HUD (same command names, so
-- players' existing key binds still work): seatbelt, cruise, engine,
-- /cinematic, show IDs, and the ox_inventory RemoveStress item export.

local hud = MHud

local function notify(text, kind)
    lib.notify({ description = text, type = kind or 'inform', duration = 1500 })
end

-- ============================
--   Seatbelt (B) — sun carhud seatbelt_client.lua logic, ar-hud UI/key
-- ============================
-- unbelted: a hard crash (> 19.25 m/s, losing > 25.5 % speed in one tick) throws you out of the
-- windscreen; belted: can't get out; alarm above 100 km/h unbelted; nobody shoots backwards
-- out of a car (sun default "blacklist" applies to every car).
local speedBuffer, velBuffer = {}, {}

local function IsCar(veh)
    local vc = GetVehicleClass(veh)
    return (vc >= 0 and vc <= 7) or (vc >= 9 and vc <= 12) or (vc >= 15 and vc <= 20)
end

local function Fwv(entity)
    local hr = GetEntityHeading(entity) + 90.0
    if hr < 0.0 then hr = 360.0 + hr end
    hr = hr * 0.0174533
    return { x = math.cos(hr) * 2.0, y = math.sin(hr) * 2.0 }
end

function MHud.setBelt(state)
    state = state == true
    if hud.seatbelt == state then return end
    hud.seatbelt = state
    speedBuffer, velBuffer = {}, {}
    notify(state and 'کمربند شما بسته شد!' or 'کمربند شما باز شد!', state and 'success' or 'inform')
    PlaySoundFrontend(-1, state and 'Hack_Success' or 'Hack_Failed', 'DLC_HEIST_BIOLAB_PREP_HACKING_SOUNDS', true)
end

RegisterNetEvent('seatbelt:beband', function() MHud.setBelt(true) end)

CreateThread(function()
    -- the game's own windscreen ejection is off; sun's crash check below does it
    SetPedConfigFlag(PlayerPedId(), 32, false)
end)

local LOOK_BACK_CONTROLS = { 25, 24, 69, 70, 68, 66, 67, 257, 92, 114, 142, 331 }

lib.onCache('vehicle', function(vehicle)
    if not vehicle or not IsCar(vehicle) then return end
    speedBuffer, velBuffer = {}, {}

    -- belt -> no exit; looking back (cam heading outside -140..100) -> no shooting
    CreateThread(function()
        while cache.vehicle == vehicle do
            local cam = GetGameplayCamRelativeHeading()
            if cam < -140.0 or cam > 100.0 then
                for i = 1, #LOOK_BACK_CONTROLS do DisableControlAction(0, LOOK_BACK_CONTROLS[i], true) end
                Wait(0)
            elseif hud.seatbelt then
                DisableControlAction(0, 75, true)
                DisableControlAction(27, 75, true)
                Wait(0)
            else
                Wait(100)
            end
        end
    end)

    -- seatbelt alarm = status circle (1 unbelted, 4 = unbelted above 100 km/h + beep every 20 s)
    CreateThread(function()
        local level, nextBeep = -1, 0
        while cache.vehicle == vehicle do
            local fast = GetEntitySpeed(vehicle) * 3.6 > 100
            local want = hud.seatbelt and 0 or (fast and 4 or 1)
            if want ~= level then
                -- fastened: green for 1 s (NUI), then hidden
                if want == 0 and level > 0 and hud.seatbelt then
                    SendNUIMessage({ type = 'seatbelt', buckled = true })
                else
                    SendNUIMessage({ type = 'seatbelt', level = want })
                end
                level = want
            end
            if want == 4 and GetGameTimer() >= nextBeep then
                PlaySoundFrontend(-1, 'Beep_Red', 'DLC_HEIST_HACKING_SNAKE_SOUNDS', true)
                nextBeep = GetGameTimer() + 20000
            end
            Wait(500)
        end
        SendNUIMessage({ type = 'seatbelt', level = 0 })
    end)

    -- crash ejection
    CreateThread(function()
        local ped = PlayerPedId()
        while cache.vehicle == vehicle do
            local speed = GetEntitySpeed(vehicle)
            if hud.seatbelt or (speed < 17.0 and not speedBuffer[1]) then
                -- belted, or slow with no fast sample before (a crash is a drop FROM > 19.25 m/s): check rarely
                speedBuffer, velBuffer = {}, {}
                Wait(hud.seatbelt and 500 or 200)
            elseif speed < 17.0 and (speedBuffer[1] or 0) < 17.0 then
                -- slowed down normally: back to the slow check
                speedBuffer, velBuffer = {}, {}
                Wait(200)
            else
                speedBuffer[2] = speedBuffer[1]
                speedBuffer[1] = speed
                if speedBuffer[2] and velBuffer[2]
                    and GetEntitySpeedVector(vehicle, true).y > 1.0
                    and speedBuffer[1] > 19.25
                    and (speedBuffer[2] - speedBuffer[1]) > (speedBuffer[1] * 0.255) then
                    local co = GetEntityCoords(ped)
                    local fw = Fwv(ped)
                    SetEntityCoords(ped, co.x + fw.x, co.y + fw.y, co.z - 0.47, true, true, true, false)
                    SetEntityVelocity(ped, velBuffer[2].x, velBuffer[2].y, velBuffer[2].z)
                    Wait(1)
                    SetPedToRagdoll(ped, 1000, 1000, 0, false, false, false)
                    break
                end
                velBuffer[2] = velBuffer[1]
                velBuffer[1] = GetEntityVelocity(vehicle)
                Wait(10)
            end
        end
    end)
end)

RegisterCommand('seatbelt', function()
    local ped = PlayerPedId()
    if not IsPedInAnyVehicle(ped, false) or IsPedOnAnyBike(ped) then return end
    MHud.setBelt(not hud.seatbelt)
end, false)
RegisterKeyMapping('seatbelt', 'کمربند ایمنی', 'keyboard', 'B')

exports('ToggleSeatbelt', function() MHud.setBelt(not hud.seatbelt) end)
exports('SetSeatbelt', function(state) MHud.setBelt(state == true) end)
exports('IsSeatbeltOn', function() return hud.seatbelt end)

-- ============================
--   Cruise control (X)
-- ============================
local cruiseVehicle = 0

local function stopCruise()
    if cruiseVehicle ~= 0 and DoesEntityExist(cruiseVehicle) then
        SetEntityMaxSpeed(cruiseVehicle, GetVehicleHandlingFloat(cruiseVehicle, 'CHandlingData', 'fInitialDriveMaxFlatVel'))
    end
    cruiseVehicle = 0
    hud.cruise = false
end

RegisterCommand('cruise', function()
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped then return end

    if hud.cruise then
        stopCruise()
        notify('کروز کنترل خاموش شد')
    else
        SetEntityMaxSpeed(vehicle, GetEntitySpeed(vehicle))
        cruiseVehicle = vehicle
        hud.cruise = true
        notify('کروز کنترل روشن شد', 'success')
    end
end, false)
RegisterKeyMapping('cruise', 'کروز کنترل', 'keyboard', 'X')

-- Called by client/main.lua whenever the player's vehicle changes.
function MHud.onVehicleChanged(vehicle)
    if hud.cruise and vehicle ~= cruiseVehicle then stopCruise() end
    if vehicle == 0 and hud.seatbelt then MHud.setBelt(false) end
end

-- ============================
--   Engine toggle (O)
-- ============================
RegisterCommand('nn_engine', function()
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped then return end
    -- Starting needs the vehicle key (assest client/cl_carkey.lua).
    if not GetIsVehicleEngineRunning(vehicle) and GetResourceState('assest') == 'started' then
        TriggerEvent('assest:carkey:startEngine', vehicle)
        return
    end
    SetVehicleEngineOn(vehicle, not GetIsVehicleEngineRunning(vehicle), false, true)
end, false)
RegisterKeyMapping('nn_engine', 'روشن / خاموش کردن موتور', 'keyboard', 'O')

-- ============================
--   /cinematic (hide the whole HUD + minimap)
-- ============================
RegisterCommand('cinematic', function()
    hud.hidden = not hud.hidden
    MHud.applyRadar()
end, false)

-- ============================
--   Show IDs (hold I)
-- ============================
local showingIds = false

local function draw3DText(coords, text, myCoords)
    local onScreen, x, y = World3dToScreen2d(coords.x, coords.y, coords.z)
    if not onScreen then return end
    local scale = (1 / math.max(#(myCoords - coords), 0.5)) * 1.1
    SetTextScale(0.0, 0.55 * scale)
    SetTextFont(0)
    SetTextProportional(true)
    SetTextColour(255, 255, 255, 255)
    SetTextEdge(2, 0, 0, 0, 150)
    SetTextDropShadow()
    SetTextOutline()
    SetTextCentre(true)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(x, y)
end

local function startShowIds()
    if showingIds then return end
    showingIds = true

    local players = {}
    CreateThread(function()
        while showingIds do
            local list = {}
            for _, p in pairs(lib.getNearbyPlayers(GetEntityCoords(PlayerPedId()), 10, true)) do
                list[#list + 1] = { ped = p.ped, text = tostring(GetPlayerServerId(p.id)) }
            end
            players = list
            Wait(1000)
        end
    end)

    CreateThread(function()
        while showingIds do
            local me = PlayerPedId()
            local myCoords = GetEntityCoords(me)
            for i = 1, #players do
                local p = players[i]
                if DoesEntityExist(p.ped) and (p.ped == me or (IsEntityVisible(p.ped) and HasEntityClearLosToEntity(me, p.ped, 17))) then
                    draw3DText(GetPedBoneCoords(p.ped, 65068, 0.35, 0.0, 0.0), p.text, myCoords)
                end
            end
            Wait(0)
        end
    end)
end

-- Same command name the previous HUD's keybind used.
RegisterCommand('+prphud_m_hud_toggle_ids', startShowIds, false)
RegisterCommand('-prphud_m_hud_toggle_ids', function() showingIds = false end, false)
RegisterKeyMapping('+prphud_m_hud_toggle_ids', 'نمایش آیدی بازیکنان اطراف', 'keyboard', 'I')

-- ============================
--   F1 panel open: hover text on the status circles
-- ============================
-- The cursor belongs to m_charinfo's page (F1), so this page gets no mouse events.
-- While F1 is open the cursor position is sent here every 50 ms and the page
-- works out which circle is under it. Nothing runs with F1 closed.
-- (Ran while the chat was open until 2026-11-05; moved to F1 on request.)
local panelOpen = false

AddEventHandler('m_charinfo:opened', function()
    if panelOpen then return end
    panelOpen = true
    CreateThread(function()
        Wait(100)   -- F1 takes NUI focus right after this event
        while panelOpen and IsNuiFocused() do
            local x, y = GetNuiCursorPosition()
            SendNUIMessage({ type = 'cursorPos', x = x, y = y })
            Wait(50)
        end
        panelOpen = false
        SendNUIMessage({ type = 'cursorPos' })
    end)
end)

AddEventHandler('m_charinfo:closed', function()
    panelOpen = false
end)

-- ============================
--   ox_inventory item export (items.lua: export = 'ar-hud.RemoveStress')
-- ============================
-- Lowers the stress status registered in client/stress.lua (1% = 10000 points).
exports('RemoveStress', function(data)
    exports.ox_inventory:useItem(data, function(used)
        if not used then return end
        local amount = tonumber(data and data.client and data.client.stress) or 0
        if amount > 0 then
            TriggerEvent('esx_status:remove', 'stress', math.min(amount, 100) * 10000)
        end
    end)
end)
