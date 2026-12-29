-- exports.rs_access:Caption(source or -1, text, speaker, ms)
exports('Caption', function(target, text, speaker, ms)
    TriggerClientEvent('rs_access:caption', target, text, speaker, ms)
end)
