RegisterNetEvent('rs_rollback:print', function(lines)
    for _, line in ipairs(lines) do
        print(line) -- F8 console keeps the full text when chat scrolls away
        TriggerEvent('chat:addMessage', { args = { 'Rollback', line } })
    end
end)
