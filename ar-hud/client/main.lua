-- ar-hud: status, voice, vehicle HUD and minimap.
-- Based on Munlay HUD 2.0.0 (Desktop\hood hud); money/job panel removed.
-- Everything runs in one adaptive loop (200 ms on foot, 100 ms in a vehicle)
-- plus events; nothing runs every frame.

MHud = {
    inVehicle = false,
    seatbelt  = false,     -- set by client/controls.lua
    cruise    = false,     -- set by client/controls.lua
    hidden    = false,     -- /cinematic
    hunger    = 100,
    thirst    = 100,
}

local hud = MHud

local function percent(v)
    v = math.max(0.0, math.min(100.0, (tonumber(v) or 0) + 0.0))
    if v >= 99.0 then return 100 end
    return math.floor(v + 0.5)
end

-- Hunger/thirst: 0 only when really empty, so the HUD's last level flips
-- together with esx_status's weakness (which starts at exactly 0).
local function needPercent(v)
    v = tonumber(v) or 0
    if v <= 0 then return 0 end
    return math.max(1, percent(v))
end

-- Sends only the keys whose value changed since the last send of that type.
local lastSent = { updateHUD = {}, updateVehicle = {} }

local function sendDiff(msgType, data)
    local last = lastSent[msgType]
    local msg, changed = nil, false
    for k, v in pairs(data) do
        if last[k] ~= v then
            last[k] = v
            msg = msg or { type = msgType }
            msg[k] = v
            changed = true
        end
    end
    if changed then SendNUIMessage(msg) end
end

-- ============================
--   Minimap (always on; /mapa hides it, /cinematic hides everything)
-- ============================
local radarOn = true
local minimapMovie = 0

-- Minimap design of the old HUD (hud-old/old/m-hud/client/lib.lua): streamed
-- stream/minimap.gfx + minimap.ytd, shaped by the mask in stream/nano_minimap.ytd.
-- Base positions from there: map 0.1638 x 0.183 at scale 1.04, mask and blur
-- -0.01, 0.025, 0.262 x 0.3. 'L','B': x = left edge, y = bottom edge,
-- negative = up.
-- TUNE moves/scales that layout (/hudmap), the notifications (/hudnotify) and
-- moves the info resource's ID/REF/time lines (/hudinfo, no size):
-- x/y in 1920x1080 pixels (+x right, +y up), size 1.0 = original. The mask and
-- blur move and scale with the map about its bottom-left corner, so they keep
-- lining up.
-- mapY was -75, which put the radar 7 px above the bottom edge and left no
-- room for the health/armour dock the NUI now draws under it. -25 lifts the
-- radar 50 px so the dock fits above the safezone line; the mask and blur
-- follow it (applyMinimapPosition) and nothing else about the radar changes.
local DEFAULT_TUNE = {
    mapX = 1, mapY = -25, mapSize = 1.0,   -- owner layout, lifted for the dock
    notifyX = 0, notifyY = 0, notifySize = 1.0,
    infoX = 0, infoY = 80,
    lineX = 420, lineY = 80,   -- sun info line (/hudline), set by the owner 2026-11-01
}

local TUNE = {}
for k, v in pairs(DEFAULT_TUNE) do TUNE[k] = v end

local MAP_SCALE = 1.04
local BASE_W, BASE_H = 0.1638, 0.183
local MAP_W0, MAP_H0 = BASE_W * MAP_SCALE, BASE_H * MAP_SCALE
local MAP_X0 = -((MAP_W0 - BASE_W) / 2.0)
local MAP_Y0 = -0.067 - 0.001 - ((MAP_H0 - BASE_H) / 2.0)
local MASK_X0, MASK_Y0, MASK_W0, MASK_H0 = -0.01, 0.025, 0.262, 0.3

local MAP_W, MAP_H, MAP_Y

local function updateMapSize()
    MAP_W, MAP_H = MAP_W0 * TUNE.mapSize, MAP_H0 * TUNE.mapSize
    MAP_Y = MAP_Y0 - TUNE.mapY / 1080
end

-- Live tuning is kept per client (KVP) until the values are hard-coded in TUNE.
-- Versioned key: the v1 entry still holds the old mapY, which would keep the
-- radar too low for the dock on clients that had tuned it.
local KVP_TUNE = 'mhud_tune2'

do
    local ok, saved = pcall(json.decode, GetResourceKvpString(KVP_TUNE) or '')
    if ok and type(saved) == 'table' then
        for k in pairs(TUNE) do
            if tonumber(saved[k]) then TUNE[k] = tonumber(saved[k]) end
        end
    end
    updateMapSize()
end

local MASK_TXD = 'nano_minimap'

-- Rounded corners: assets/radarmask_round.png is nano_minimap's mask (same
-- tilt, fill and soft edge) with rounded corners, loaded as a runtime texture.
-- Off: in game the runtime texture gave hard square edges instead of the mask
-- shape. Use the PNG inside stream/nano_minimap.ytd (CodeWalker) instead.
local ROUNDED_CORNERS = false
local ROUND_TXD, ROUND_PNG = 'mhud_minimap_round', 'assets/radarmask_round.png'

-- Shifts the minimap left on screens wider than 16:9 (as the old HUD did).
local function aspectOffset()
    local w, h = GetActiveScreenResolution()
    local aspect = w / h
    if aspect <= 16 / 9 then return 0.0 end
    return (16 / 9 - aspect) / 3.6 - 0.008
end

local function mapX()
    return aspectOffset() + MAP_X0 + TUNE.mapX / 1920
end

-- The streamed dictionary must be loaded before it replaces the radar mask.
local function loadMinimapMask()
    RequestStreamedTextureDict(MASK_TXD)
    local timeout = GetGameTimer() + 5000
    while not HasStreamedTextureDictLoaded(MASK_TXD) and GetGameTimer() < timeout do Wait(1) end
    if not HasStreamedTextureDictLoaded(MASK_TXD) then
        print('[ar-hud] nano_minimap.ytd did not load; keeping the default radar mask')
        return
    end
    SetMinimapClipType(0)

    local txd, tex = MASK_TXD, 'radarmasksm'
    if ROUNDED_CORNERS then
        local runtime = CreateRuntimeTxd(ROUND_TXD)
        if runtime and CreateRuntimeTextureFromImage(runtime, 'radarmasksm', ROUND_PNG) then
            txd = ROUND_TXD
        else
            print('[ar-hud] radarmask_round.png did not load; using the nano_minimap mask')
        end
    end

    AddReplaceTexture('platform:/textures/graphics', 'radarmasksm', txd, tex)
    AddReplaceTexture('platform:/textures/graphics', 'radarmask1g', txd, tex)
end

local function applyMinimapPosition()
    local x, k = mapX(), TUNE.mapSize
    local maskX = x + (MASK_X0 - MAP_X0) * k
    local maskY = MAP_Y + (MASK_Y0 - MAP_Y0) * k
    SetMinimapClipType(0)
    SetMinimapComponentPosition('minimap', 'L', 'B', x, MAP_Y, MAP_W, MAP_H)
    SetMinimapComponentPosition('minimap_mask', 'L', 'B', maskX, maskY, MASK_W0 * k, MASK_H0 * k)
    SetMinimapComponentPosition('minimap_blur', 'L', 'B', maskX, maskY, MASK_W0 * k, MASK_H0 * k)
end

-- Big map on/off makes the game rebuild the minimap render targets with the
-- new mask and positions (the old HUD waited 50 ms each way).
local function refreshMinimap()
    SetBigmapActive(true, false)
    Wait(50)
    SetBigmapActive(false, false)
    Wait(50)
end

-- Minimap rectangle as screen fractions (x of width, y from the bottom of
-- height), sent to the NUI so the frame, status row and voice box line up with
-- it at any resolution / safezone. X values are in 16:9 space.
local lastLayout = {}

local LAYOUT_KEYS = {
    'left', 'width', 'bottom', 'height', 'safeBottom',
    'notifyX', 'notifyY', 'notifySize', 'infoX', 'infoY', 'lineX', 'lineY',
}

-- One table, reused: sendLayout runs about once a second and does not need a
-- fresh table (and a fresh GC object) every time.
local layout = {
    type = 'setLayout',
    left = 0, width = 0, bottom = 0, height = 0, safeBottom = 0,
    notifyX = 0, notifyY = 0, notifySize = 1,
    infoX = 0, infoY = 0, lineX = 0, lineY = 0,
}

local function sendLayout(force)
    local margin = (1.0 - GetSafeZoneSize()) / 2
    local xScale = (16 / 9) / GetAspectRatio(false)
    layout.left       = margin + mapX() * xScale
    layout.width      = MAP_W * xScale
    layout.bottom     = margin - MAP_Y
    layout.height     = MAP_H
    layout.safeBottom = margin
    layout.notifyX    = TUNE.notifyX
    layout.notifyY    = TUNE.notifyY
    layout.notifySize = TUNE.notifySize
    layout.infoX      = TUNE.infoX
    layout.infoY      = TUNE.infoY
    layout.lineX      = TUNE.lineX
    layout.lineY      = TUNE.lineY
    MHud.rect = layout

    -- Only push to the NUI when a value really changed (no per-second string
    -- allocation, no redundant messages).
    local changed = force == true
    for i = 1, #LAYOUT_KEYS do
        local key = LAYOUT_KEYS[i]
        if lastLayout[key] ~= layout[key] then
            lastLayout[key] = layout[key]
            changed = true
        end
    end
    if changed then SendNUIMessage(layout) end
end

-- /hudmap <x> <y> <size>     minimap offset (px at 1080p, +x right, +y up) and size
-- /hudnotify <x> <y> <size>  same for the notifications
-- /hudinfo <x> <y>           same for the info lines (ID/REF/time), no size
-- /hudline <x> <y>           same for the sun info line under the map, no size
-- No arguments = back to DEFAULT_TUNE. Saved for your own client; send the
-- printed line to have it hard-coded in DEFAULT_TUNE.
local function printTune()
    local line = ('[ar-hud] TUNE: mapX = %d, mapY = %d, mapSize = %.2f, notifyX = %d, notifyY = %d, notifySize = %.2f, infoX = %d, infoY = %d, lineX = %d, lineY = %d')
        :format(TUNE.mapX, TUNE.mapY, TUNE.mapSize, TUNE.notifyX, TUNE.notifyY, TUNE.notifySize, TUNE.infoX, TUNE.infoY, TUNE.lineX, TUNE.lineY)
    print(line)
    TriggerEvent('chat:addMessage', { args = { 'ar-hud', line:sub(9) } })
end

local function setTune(prefix, args)
    local x, y, size = tonumber(args[1]), tonumber(args[2]), tonumber(args[3])
    TUNE[prefix .. 'X'] = math.floor(x or DEFAULT_TUNE[prefix .. 'X'])
    TUNE[prefix .. 'Y'] = math.floor(y or DEFAULT_TUNE[prefix .. 'Y'])
    if DEFAULT_TUNE[prefix .. 'Size'] then
        TUNE[prefix .. 'Size'] = math.max(0.5, math.min(2.5, size or DEFAULT_TUNE[prefix .. 'Size']))
    end
    SetResourceKvp(KVP_TUNE, json.encode(TUNE))
end

RegisterCommand('hudmap', function(_, args)
    setTune('map', args)
    updateMapSize()
    applyMinimapPosition()
    refreshMinimap()
    sendLayout(true)
    printTune()
end, false)

-- Shows a sample so the new spot is visible right away.
RegisterCommand('hudnotify', function(_, args)
    setTune('notify', args)
    sendLayout(true)
    printTune()
    SendNUIMessage({ type = 'notify', description = 'نمونه‌ی نوتیف', kind = 'info', duration = 4000 })
end, false)

-- The info resource reads the offset through GetMinimapRect (about once a second).
RegisterCommand('hudinfo', function(_, args)
    setTune('info', args)
    sendLayout(true)   -- the health/armor column under the info lines follows
    printTune()
end, false)

-- /hudline <x> <y>   the sun info line under the minimap (px at 1080p, +x right, +y up)
RegisterCommand('hudline', function(_, args)
    setTune('line', args)
    sendLayout(true)
    printTune()
end, false)

-- North blip and zoom owner, like the previous HUD. The VonsLSMinimap check
-- lives in a flag kept by the resource start/stop events instead of a
-- GetResourceState call every second.
local hasVonsMinimap = GetResourceState('VonsLSMinimap') == 'started'

AddEventHandler('onClientResourceStart', function(name)
    if name == 'VonsLSMinimap' then hasVonsMinimap = true end
end)

AddEventHandler('onClientResourceStop', function(name)
    if name == 'VonsLSMinimap' then hasVonsMinimap = false end
end)

local function minimapExtras()
    local north = GetNorthRadarBlip()
    if DoesBlipExist(north) then SetBlipAlpha(north, 0) end
end

-- Golf style = no native health/armour bars under the minimap. The game only
-- resets this on spawn, pause menu and big-map toggles, so it is re-applied on
-- those and once a second as a safety net instead of every frame.
local function hideNativeBars()
    if minimapMovie == 0 or not HasScaleformMovieLoaded(minimapMovie) then
        -- Not loaded yet: request it, the main loop's 1 s retry applies it.
        minimapMovie = RequestScaleformMovie('minimap')
        if not HasScaleformMovieLoaded(minimapMovie) then return end
    end
    BeginScaleformMovieMethod(minimapMovie, 'SETUP_HEALTH_ARMOUR')
    ScaleformMovieMethodAddParamInt(3)
    EndScaleformMovieMethod()
end

function MHud.applyRadar()
    local show = radarOn and not hud.hidden
    DisplayRadar(show)
    SetRadarBigmapEnabled(false, false)
    if show then hideNativeBars() end
end

RegisterCommand('mapa', function()
    radarOn = not radarOn
    MHud.applyRadar()
end, false)

-- Keeps the minimap on, on foot and in vehicles. es_extended's loading-sky
-- intro hides the radar, ar-hud shows it on esx:onPlayerSpawn while the intro
-- is still running, then the intro ends and restores its saved "hidden" state,
-- so the minimap stayed off. Re-shown only when no other script owns the
-- screen (scripted camera, DisplayHud(false), fade, player switch), so the
-- phone camera, computers, shops and char creator can still hide it.
local function canShowRadar()
    return radarOn and not hud.hidden
        and GetRenderingCam() == -1
        and not IsHudHidden()
        and not IsScreenFadedOut()
        and not IsPlayerSwitchInProgress()
end

function MHud.ensureRadar()
    if canShowRadar() and IsRadarHidden() then
        DisplayRadar(true)
        hideNativeBars()
    end
end

-- Watches for a while after spawn / character load (the sky intro can last
-- several seconds after the spawn events).
local watchUntil = 0

local function watchRadar(ms)
    local running = GetGameTimer() < watchUntil
    watchUntil = math.max(watchUntil, GetGameTimer() + ms)
    if running then return end
    CreateThread(function()
        while GetGameTimer() < watchUntil do
            Wait(1000)
            MHud.ensureRadar()
        end
    end)
end

local function onSpawn()
    MHud.applyRadar()
    watchRadar(60000)
end

AddEventHandler('playerSpawned', onSpawn)
AddEventHandler('esx:onPlayerSpawn', onSpawn)
RegisterNetEvent('esx:playerLoaded', onSpawn)

-- m-appearance hides / shows the HUD around its menu.
AddEventHandler('mHud:HideHud', function()
    hud.hidden = true
    MHud.applyRadar()
end)

AddEventHandler('mHud:ShowHud', function()
    hud.hidden = false
    MHud.applyRadar()
    watchRadar(5000)
end)

-- ============================
--   Hunger / thirst (esx_status, event driven)
-- ============================
AddEventHandler('esx_status:onTick', function(statuses)
    if type(statuses) ~= 'table' then return end
    for _, s in pairs(statuses) do
        if type(s) == 'table' and tonumber(s.percent) then
            if s.name == 'hunger' or s.name == 'food' then
                hud.hunger = tonumber(s.percent)
            elseif s.name == 'thirst' then
                hud.thirst = tonumber(s.percent)
            elseif s.name == 'stress' then
                hud.stress = tonumber(s.percent)
            end
        end
    end
end)

-- orbit-growl played the stomach growl: wobble the low hunger/thirst circle(s).
AddEventHandler('orbit-growl:growled', function(names)
    if type(names) ~= 'table' then return end
    SendNUIMessage({ type = 'growl', names = names })
end)

-- ============================
--   Voice range (pma-voice state bag, event driven)
-- ============================
local function sendVoiceRange(prox)
    local index = type(prox) == 'table' and tonumber(prox.index) or 2
    -- pma-voice's `mode` is a label ("Whisper"), the index is 1..n.
    SendNUIMessage({ type = 'setVoiceRange', range = math.max(1, math.min(3, index)) })
end

-- ============================
--   Vehicle data
-- ============================
local function fuelPercent(vehicle)
    local fuel = GetVehicleFuelLevel(vehicle)
    -- Without a fuel resource the native returns litres, not percent.
    local tank = GetVehicleHandlingFloat(vehicle, 'CHandlingData', 'fPetrolTankVolume')
    if tank and tank > 0 and fuel <= tank + 0.5 then
        return percent(fuel / tank * 100)
    end
    return percent(fuel)
end

-- Fuel changes slowly: read the tank once a second instead of every 100 ms.
local fuelCache, nextFuelCheck = 0, 0

local function readVehicle(vehicle, now)
    local _, lightsOn, highBeams = GetVehicleLightsState(vehicle)
    local lights = 0
    if lightsOn == 1 or lightsOn == true then
        lights = (highBeams == 1 or highBeams == true) and 2 or 1
    end

    if now >= nextFuelCheck then
        nextFuelCheck = now + 1000
        fuelCache = fuelPercent(vehicle)
    end

    sendDiff('updateVehicle', {
        speed         = math.floor(GetEntitySpeed(vehicle) * 3.6),
        fuel          = fuelCache,
        engineOn      = GetIsVehicleEngineRunning(vehicle) and true or false,
        lights        = lights,
        seatbelt      = hud.seatbelt,
        cruiseControl = hud.cruise,
    })
end

-- ============================
--   NUI resync
-- ============================
-- Messages sent before the page finished loading are lost (that left the
-- player ID empty), so the page reports `ready` and everything is resent.
local ui = { visible = nil, talking = nil, frame = nil }

RegisterNUICallback('ready', function(_, cb)
    cb('ok')
    lastSent.updateHUD, lastSent.updateVehicle = {}, {}
    ui.visible, ui.talking, ui.frame = nil, nil, nil
    sendLayout(true)
    SendNUIMessage({ type = 'updateHUD', playerId = GetPlayerServerId(PlayerId()) })
    SendNUIMessage({ type = 'updateVehicle', inVehicle = hud.inVehicle })
    sendVoiceRange(LocalPlayer.state.proximity)
    MHud.applyRadar()
end)

-- ============================
--   Main loop
-- ============================
CreateThread(function()
    while not NetworkIsPlayerActive(PlayerId()) do Wait(250) end

    local player = PlayerId()
    local serverId = GetPlayerServerId(player)

    SendNUIMessage({ type = 'updateHUD', playerId = serverId })
    sendVoiceRange(LocalPlayer.state.proximity)
    AddStateBagChangeHandler('proximity', ('player:%s'):format(serverId), function(_, _, value)
        sendVoiceRange(value)
    end)

    -- Load the minimap movie and refresh it once (big map on/off) so the
    -- golf style sticks.
    minimapMovie = RequestScaleformMovie('minimap')
    local timeout = GetGameTimer() + 5000
    while not HasScaleformMovieLoaded(minimapMovie) and GetGameTimer() < timeout do Wait(0) end
    loadMinimapMask()
    applyMinimapPosition()
    minimapExtras()
    refreshMinimap()
    applyMinimapPosition()
    sendLayout()
    MHud.applyRadar()
    watchRadar(60000)

    local lastVehicle = 0
    local nextBarsCheck = 0

    while true do
        local ped = PlayerPedId()
        local paused = IsPauseMenuActive()
        local now = GetGameTimer()

        local visible = not hud.hidden and not paused
        if visible ~= ui.visible then
            ui.visible = visible
            SendNUIMessage({ type = 'showHUD', show = visible })
            -- Closing the pause menu restores the native bars.
            if visible and radarOn then hideNativeBars() end
        end

        if visible then
            -- Slow radar upkeep, once a second: the health/armour scaleform
            -- setup, the north blip, and the layout other resources read.
            if radarOn and now >= nextBarsCheck then
                nextBarsCheck = now + 1000
                hideNativeBars()
                minimapExtras()
                sendLayout()
            end

            if radarOn then
                -- Keep these two on the fast path. The zoom is contested every
                -- frame: the game zooms out with speed, VonsLSMinimap sets 1100
                -- every Wait(1) and paintball sets its own every Wait(0), so a
                -- once-a-second call makes the map pump in and out. HIDE_SATNAV
                -- has to land as soon as the game re-shows the route panel
                -- after a waypoint, or the GPS line flickers back in for a
                -- second every time the player sets a destination.
                if minimapMovie ~= 0 then
                    BeginScaleformMovieMethod(minimapMovie, 'HIDE_SATNAV')
                    EndScaleformMovieMethod()
                end
                -- VonsLSMinimap sets its own zoom; setting ours too makes it flicker.
                if not hasVonsMinimap then SetRadarZoom(1000) end
            end

            local talking = NetworkIsPlayerTalking(player)
            if talking ~= ui.talking then
                ui.talking = talking
                SendNUIMessage({ type = 'setTalking', talking = talking })
            end

            -- Health relative to the ped's real max health (level system raises it).
            -- GTA counts health up from 100, so the offset form only applies when
            -- the max was raised; peds with a max of 100 use 0..100 directly.
            local hp, maxHp = GetEntityHealth(ped), GetEntityMaxHealth(ped)
            local health = 0
            if hp > 100 and maxHp > 100 then
                health = (hp - 100) / (maxHp - 100) * 100
            elseif maxHp > 0 and maxHp <= 100 then
                health = hp / maxHp * 100
            end

            local maxStamina = GetPlayerMaxStamina(player)
            local stamina = maxStamina > 0 and (GetPlayerStamina(player) / maxStamina * 100) or 100

            -- In water the stamina stat turns into oxygen (100 at the surface).
            local underwater = IsPedSwimmingUnderWater(ped)
            local inWater = underwater or IsPedSwimming(ped)
            if inWater then
                stamina = 100
                if underwater then
                    stamina = math.max(0.0, math.min(10.0, GetPlayerUnderwaterTimeRemaining(player) or 10.0)) * 10.0
                end
            end

            sendDiff('updateHUD', {
                health  = percent(health),
                armor   = percent(GetPedArmour(ped)),
                stamina = percent(stamina),
                hunger  = needPercent(hud.hunger),
                thirst  = needPercent(hud.thirst),
                stress  = hud.stressEnabled and percent(hud.stress) or nil,
                inWater = inWater,
            })
        end

        local vehicle = GetVehiclePedIsIn(ped, false)
        if vehicle ~= lastVehicle then
            local wasIn = lastVehicle ~= 0
            lastVehicle = vehicle
            hud.inVehicle = vehicle ~= 0
            fuelCache, nextFuelCheck = 0, 0
            if MHud.onVehicleChanged then MHud.onVehicleChanged(vehicle) end
            -- Minimap stays on both on foot and in a vehicle.
            MHud.ensureRadar()
            if hud.inVehicle ~= wasIn then
                lastSent.updateVehicle = {}
                SendNUIMessage({ type = 'updateVehicle', inVehicle = hud.inVehicle })
            end
        end

        MHud.stressTick(ped, vehicle)

        -- With the HUD hidden (pause menu, /cinematic) nothing is drawn, so the
        -- loop drops to 300 ms: the visibility check stays responsive but the
        -- idle cost is a third of the on-foot one.
        if vehicle ~= 0 and visible then readVehicle(vehicle, now) end
        if not visible then
            Wait(300)
        elseif vehicle ~= 0 then
            Wait(100)
        else
            Wait(200)
        end
    end
end)

-- ============================
--   Exports
-- ============================
exports('SetHudVisible', function(state)
    hud.hidden = state == false
    MHud.applyRadar()
end)

exports('SeatbeltState', function(state)
    if MHud.setBelt then MHud.setBelt(state == true) end
end)

exports('CruiseControlState', function(state)
    hud.cruise = state == true
end)

-- Notifications: ox_lib's lib.notify (resource/interface/client/notify.lua)
-- forwards here; drawn by the NUI as floating text above the character.
local function notify(data)
    if type(data) ~= 'table' then return end
    SendNUIMessage({
        type        = 'notify',
        title       = data.title,
        description = data.description,
        kind        = data.type,
        duration    = tonumber(data.duration),
    })
end

exports('Notify', notify)

-- /testnotify: one notification of each type, half a second apart.
RegisterCommand('testnotify', function()
    local samples = {
        { type = 'info',    description = 'این یک پیام معمولی است.' },
        { type = 'success', description = 'کار با موفقیت انجام شد.' },
        { type = 'warning', title = 'هشدار', description = 'غذای شما رو به اتمام است.' },
        { type = 'error',   description = 'شما پول کافی ندارید.' },
    }
    for _, sample in ipairs(samples) do
        notify(sample)
        Wait(500)
    end
end, false)

-- Values from the info resource (about once a second), shown as sun's street
-- label line under the minimap: "Time : H:M | unix time | ref | W<world> | ID : id *".
exports('SetInfo', function(info)
    if type(info) ~= 'table' then return end
    SendNUIMessage({
        type  = 'setInfo',
        id    = tostring(info.id or ''),
        ref   = tostring(info.ref or ''),
        time  = tostring(info.time or info.game or ''),
        ts    = tostring(info.ts or ''),
        world = tostring(info.world or 0),
    })
end)

-- Minimap rectangle for other resources (info draws ID/REF/time next to it):
-- left/width = fractions of screen width, bottom/height/safeBottom = fractions
-- of screen height measured from the bottom edge. nil until first layout.
exports('GetMinimapRect', function()
    local r = MHud.rect
    if not r then return nil end
    -- infoX/infoY: /hudinfo offset for the info lines (1080p px, +x right, +y up).
    return { left = r.left, width = r.width, bottom = r.bottom, height = r.height, safeBottom = r.safeBottom,
             infoX = TUNE.infoX, infoY = TUNE.infoY }
end)
