fx_version 'cerulean'
use_experimental_fxv2_oal 'yes'
lua54 'yes'
game 'gta5'

name 'whip_voice_remade'
author 'Whippy (Qbox OOP rewrite: whip_voice_remade)'
description 'LiveKit 3D voice chat with MLO/wall acoustics, sound recipes, and Qbox/ox_lib OO integration'
version '2.0.0'

dependencies {
    'ox_lib',
    'qbx_core',
    'ox_inventory',
    'ox_target',
}

shared_script '@ox_lib/init.lua'

ox_libs {
    'locale',
}

client_script 'client/init.lua'

server_scripts {
    'server/builtin.js',
    'server/init.lua',
}

ui_page 'html/index.html'
nui_callback_strict_mode 'true'

files {
    'types/*.lua',
    'data/*.lua',
    'locales/*.json',
    'shared/*.lua',
    'client/modules/*.lua',
    'client/classes/*.lua',
    'html/index.html',
    'html/js/*.js',
    'html/js/vendor/livekit-client.umd.js',
    'html/js/vendor/livekit-client.LICENSE.txt',
    'html/js/vendor/livekit-client.NOTICE.txt',
    'html/img/items/*.webp',
    'html/img/items/*.png',
}
