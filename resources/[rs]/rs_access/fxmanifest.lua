fx_version 'cerulean'
game 'rdr3'
rdr3_warning 'I acknowledge that this is a prerelease build of RedM, and I am aware my resources *will* become incompatible once RedM ships.'

name 'rs_access'
description 'Captions, visual sound cues and colour-safe palettes for deaf, hard of hearing and low vision players'
version '0.1.0'
lua54 'yes'

shared_script 'config.lua'
client_scripts { 'client/cues.lua', 'client/main.lua' }
server_script 'server/main.lua'

ui_page 'html/index.html'
files { 'html/index.html', 'html/style.css', 'html/app.js' }
