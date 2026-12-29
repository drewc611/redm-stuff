fx_version 'cerulean'
game 'rdr3'
rdr3_warning 'I acknowledge that this is a prerelease build of RedM, and I am aware my resources *will* become incompatible once RedM ships.'

name 'rs_selftest'
description 'Checks the rs_ resources on a live server. Start it once, read the result, stop it.'
version '0.1.0'
lua54 'yes'

server_scripts { '@oxmysql/lib/MySQL.lua', 'main.lua' }
