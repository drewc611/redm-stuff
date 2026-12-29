fx_version 'cerulean'
game 'rdr3'
rdr3_warning 'I acknowledge that this is a prerelease build of RedM, and I am aware my resources *will* become incompatible once RedM ships.'

name 'rs_pulse'
description 'Server health: hitches, entity counts, network id ceiling, spawn floods'
version '0.1.0'
lua54 'yes'

server_scripts { 'config.lua', 'server/core.lua', 'server/main.lua' }
client_script 'client.lua'
