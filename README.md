# ar-hud — Modern Minimal FiveM HUD

A lightweight, minimal NUI HUD for **FiveM / GTA V**, designed for **ESX Legacy** roleplay servers. It combines player status indicators, voice activity, a custom minimap layout, and a vehicle dashboard in a clean interface while keeping client-side updates event-driven and avoiding unnecessary per-frame UI work.

## Features

### Player HUD
- Health and armor bars.
- Hunger and thirst indicators (through `esx_status`).
- Stamina and underwater oxygen indicators.
- Voice activity indicator and voice-range display.
- Player server ID and optional server information line (time, reference, timestamp, and world ID).
- Contextual status tooltips and low-status visual alerts.

### Vehicle HUD
- Speed display in KM/H.
- Fuel level display.
- Engine and vehicle-light indicators, including high beams.
- Seatbelt and cruise-control status indicators.
- Seatbelt system with crash ejection, seatbelt warnings, and exit prevention while buckled.
- Cruise control and engine toggle controls.

### Minimap and UI
- Custom streamed minimap assets and radar mask.
- Minimap stays visible on foot and while driving by default.
- HUD elements are positioned relative to the minimap and safe-zone layout.
- Adjustable minimap, notification, and information-line positions and sizes.
- Cinematic mode to hide the HUD and minimap.
- NUI notification and status-message support.
- Locally stored HUD position adjustments using FiveM resource KVP.

### Lightweight updates
- Adaptive client update intervals: the main HUD loop runs at different intervals on foot, in a vehicle, and while hidden.
- Event-driven status and voice-range updates where possible.
- NUI updates are sent only when tracked values change.
- No continuous JavaScript polling loop is used for HUD updates.

## Requirements

- FiveM server running GTA V.
- [ESX Legacy](https://github.com/esx-framework/esx_core) (`es_extended`).
- [`ox_lib`](https://github.com/overextended/ox_lib).
- `esx_status` for live hunger and thirst values.

### Optional integrations

- `pma-voice`: used to read the player's voice proximity range. The talking indicator itself uses the GTA/FiveM voice native.
- `VonsLSMinimap`: detected automatically so this HUD does not compete with it for radar zoom control.
- Other server resources can use the exports documented below to send information or control HUD visibility.

## Installation

1. Make sure the required resources are installed and working: `ox_lib`, `es_extended`, and `esx_status`.
2. Extract this repository into your server resources directory.
3. **Keep the resource folder name as `ar-hud`**. The folder name is the resource identifier used by `ensure` and by other resources when calling its exports.
4. Add the resources to your `server.cfg` in the appropriate start order:

   ```cfg
   ensure ox_lib
   ensure es_extended
   ensure esx_status
   ensure ar-hud
   ```

5. Restart the server or start the resources, then join the server and check the HUD in-game.

> **Note:** The supplied package does not include a separate `config.lua`. HUD positioning defaults and several behavior settings are currently defined in the client files. Use the commands below to adjust the layout for your own screen and safe-zone settings.
> **Resource identifier:** Keep the folder named `ar-hud`. If you configure the `RemoveStress` export in an `ox_inventory` item, use `ar-hud.RemoveStress` as its export reference. The stress status feature itself is disabled by default in this package.

## Default controls and commands

| Key / Command | Action |
| --- | --- |
| `B` / `/seatbelt` | Toggle the seatbelt while in a supported vehicle. |
| `X` / `/cruise` | Toggle cruise control while driving. |
| `O` / `/nn_engine` | Toggle the vehicle engine. If the `assest` resource is running, engine start is routed through its vehicle-key event. |
| Hold `I` | Show nearby player server IDs (within approximately 10 metres). |
| `/mapa` | Toggle the minimap. |
| `/cinematic` | Toggle HUD and minimap visibility. |
| `/hudmap <x> <y> <size>` | Adjust minimap position and scale. |
| `/hudnotify <x> <y> <size>` | Adjust notification position and scale; also displays a sample notification. |
| `/hudinfo <x> <y>` | Adjust the information-line offset. |
| `/hudline <x> <y>` | Adjust the information line below the minimap. |
| `/testnotify` | Display sample notifications. |

FiveM key mappings can be changed through the in-game **Settings → Key Bindings → FiveM** menu.

### HUD positioning

The layout commands use **1080p screen pixels** for offsets:

- Positive `x` moves an element to the right.
- Positive `y` moves an element upward.
- A `size` value of `1.0` is the default scale.
- The minimap and notification size values are clamped by the script.
- Running a positioning command without arguments restores that element's built-in default values.

Adjustments are saved locally for each client using a resource KVP entry; they are not server-wide settings. The commands print the resulting tuning values to the client console/chat so they can be used as new defaults in the source if desired.

## Client exports

These exports are available to other **client-side** resources.

| Export | Parameters / Return | Description |
| --- | --- | --- |
| `SetHudVisible` | `boolean state` | Show or hide the HUD and radar together. |
| `ToggleSeatbelt` | none | Toggle the current seatbelt state. |
| `SetSeatbelt` | `boolean state` | Set the seatbelt state. |
| `IsSeatbeltOn` | returns `boolean` | Get the current seatbelt state. |
| `SeatbeltState` | `boolean state` | Set the seatbelt state through the HUD integration export. |
| `CruiseControlState` | `boolean state` | Update the HUD's cruise-control state. |
| `Notify` | `table data` | Show a HUD notification. Supported fields include `title`, `description`, `type`, and `duration`. |
| `SetInfo` | `table info` | Set the information line. Supported fields: `id`, `ref`, `time` (or `game`), `ts`, and `world`. |
| `GetMinimapRect` | returns `table` or `nil` | Get the minimap and safe-zone rectangle, plus the information-line offsets. |

Example notification from another client resource:

```lua
exports['ar-hud']:Notify({
    title = 'Vehicle',
    description = 'Vehicle locked successfully.',
    type = 'success',
    duration = 3000
})
```

Example information update:

```lua
exports['ar-hud']:SetInfo({
    id = GetPlayerServerId(PlayerId()),
    ref = 'VESPUCCI',
    time = '14:30',
    ts = os.time(),
    world = 0
})
```

## Current package notes

- The stress system is **disabled by default** in this package (`ENABLED = false` in `client/stress.lua`). The stress UI element is therefore not an active player-status feature in the supplied build.
- Hunger and thirst values are read from `esx_status:onTick`. The HUD recognizes `hunger` (or `food`) and `thirst` status names.
- Voice range is read from the `LocalPlayer.state.proximity` state provided by `pma-voice`.
- The minimap is enabled by default. `/mapa` toggles it, while `/cinematic` hides both the HUD and radar.
- Some integrations are optional and only activate when the related resource or event exists (for example `assest`, `m_charinfo`, and `orbit-growl`).

## Credits and licensing

The source comments identify **Munlay HUD 2.0.0** as an upstream basis for parts of this resource. Please retain applicable upstream attribution and comply with the original project's license when using or redistributing derived work.

No `LICENSE` file was included in the supplied package. Add an appropriate `LICENSE` file to this repository to make the reuse and redistribution terms explicit.

---

**Resource name:** `ar-hud`  
**Manifest version:** `4.1.0`  
**Framework target:** ESX Legacy  
**Platform:** FiveM / GTA V
