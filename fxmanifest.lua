fx_version 'cerulean'
game 'gta5'
lua54 'yes'
name 'vanta-ambulancejob'
author 'Vanta Core'
description 'Health, injuries, death and the EMS job for Vanta Core, forked from qb-ambulancejob'
version '2.0.0'
repository 'https://github.com/Vanta-Core-FiveM/vanta-ambulancejob'

-- Lets resources that use exports['qb-ambulancejob'] or depend on it run with this one instead.
provide 'qb-ambulancejob'

shared_scripts {
    '@vanta-core/shared/locale.lua',
    'locales/en.lua',
    'locales/*.lua',
    'config.lua',
}

-- No PolyZone or qb-menu needed: lib/zones.lua does the box checks and the menus are in the page.
client_scripts {
    'lib/client.lua',
    'lib/zones.lua',
    'client/main.lua',
    'client/wounding.lua',
    'client/laststand.lua',
    'client/dead.lua',
    'client/hospital.lua',
    'client/job.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/vanta.css',
    'html/ambulance.css',
    'html/icons.js',
    'html/app.js',
}

dependency 'vanta-core'
