fx_version 'cerulean'
game 'gta5'
lua54 'yes'
author 'Djonza'
description 'Job creator script'
version '1.0.0'

server_scripts {'@oxmysql/lib/MySQL.lua', 'server.lua', 'stashes-server.lua', 'jobmenu-server.lua', 'database.lua'}
client_scripts {'client.lua', 'stashes-client.lua', 'jobmenu-client.lua'}
shared_scripts { '@ox_lib/init.lua', '@es_extended/imports.lua', 'config.lua', 'jobmenu-shared.lua'}
ui_page 'html/index.html'

dependencies {
    'es_extended',
    'oxmysql',
    'ox_lib',
    'ox_target',
    'ox_inventory'
}

files {
    'html/index.html',
    'html/style.css',
    'html/script.js',
    'html/jobmenu.css',
    'html/jobmenu.js',
    'html/fonts/*.woff2',
    'locales/*.json'
}

