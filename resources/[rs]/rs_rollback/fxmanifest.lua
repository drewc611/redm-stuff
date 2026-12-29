fx_version 'cerulean'
game 'rdr3'
rdr3_warning 'I acknowledge that this is a prerelease build of RedM, and I am aware my resources *will* become incompatible once RedM ships.'

name 'rs_rollback'
description 'Character snapshots and duplicate-aware rollback for VORP and RSG'
version '0.1.0'
lua54 'yes'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'config.lua',
    'server/plan.lua',
    'server/bridge_vorp.lua',
    'server/bridge_rsg.lua',
    'server/store.lua',
    'server/main.lua',
}

client_script 'client/main.lua'

dependency 'oxmysql'
