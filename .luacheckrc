std = 'lua54'
max_line_length = 160
allow_defined_top = true
exclude_files = { 'tests/cfx.lua' }
globals = { 'exports', 'source' }
read_globals = {
    'json', 'MySQL', 'promise', 'Citizen', 'vector3', 'Wait', 'CreateThread', 'AddEventHandler', 'RegisterNetEvent', 'TriggerEvent', 'TriggerClientEvent', 'RegisterCommand',
    'GetConvar', 'GetPlayers', 'GetPlayerName', 'GetPlayerIdentifiers', 'GetPlayerIdentifierByType', 'GetPlayerPing', 'GetPlayerPed', 'GetPlayerServerId',
    'GetActivePlayers', 'GetGamePool', 'IsPlayerAceAllowed', 'GetResourceState', 'GetCurrentResourceName', 'GetGameTimer', 'PerformHttpRequest', 'CancelEvent', 'DropPlayer',
    'SetHttpHandler', 'DoesEntityExist', 'DeleteEntity', 'IsPedAPlayer', 'IsPedShooting', 'GetEntityType', 'GetEntityModel', 'GetEntityCoords', 'GetAllPeds',
    'GetAllVehicles', 'GetAllObjects', 'NetworkGetNetworkIdFromEntity', 'NetworkGetFirstEntityOwner', 'NetworkGetEntityOwner', 'PlayerPedId', 'PlayerId',
    'GetGameplayCamRot', 'MumbleIsPlayerTalking', 'GetResourceKvpString', 'SetResourceKvp', 'SendNUIMessage', 'RegisterNUICallback', 'SetNuiFocus',
}
files['tests/*_test.lua'] = { max_line_length = false }
files['**/fxmanifest.lua'] = { ignore = { '1' } }
files['**/config.lua'] = { ignore = { '131' } }
