fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'ar-hud'
description 'Modern minimal HUD (status, voice, vehicle, minimap) for ESX Legacy'
version '4.1.0'

shared_script '@ox_lib/init.lua'

client_scripts {
    'client/main.lua',
    'client/stress.lua',
    'client/controls.lua'
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/css/hud.css',
    'html/js/hud.js',
    'html/fonts/inter-var.woff2',
    'html/fonts/lahzeh-500.woff2',
    'html/fonts/lahzeh-700.woff2',

    -- Phosphor Duotone icon set (locally stored, read once by hud.js).
    'html/icons/heart-duotone.svg',
    'html/icons/shield-duotone.svg',
    'html/icons/fork-knife-duotone.svg',
    'html/icons/drop-duotone.svg',
    'html/icons/lightning-duotone.svg',
    'html/icons/wind-duotone.svg',
    'html/icons/head-circuit-duotone.svg',
    'html/icons/seatbelt-duotone.svg',
    'html/icons/check-duotone.svg',
    'html/icons/microphone-duotone.svg',
    'html/icons/gas-pump-duotone.svg',
    'html/icons/lightbulb-duotone.svg',
    'html/icons/engine-duotone.svg',
    'html/icons/road-horizon-duotone.svg',
    'html/icons/speedometer-duotone.svg',
    'html/icons/info-duotone.svg',
    'html/icons/check-circle-duotone.svg',
    'html/icons/warning-duotone.svg',
    'html/icons/x-circle-duotone.svg',

    'assets/radarmask_round.png'
}

dependencies {
    'es_extended',
    'ox_lib'
}
