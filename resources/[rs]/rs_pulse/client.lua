RegisterNetEvent('rs_pulse:print', function(lines)
    for _, line in ipairs(lines) do
        print(line)
        TriggerEvent('chat:addMessage', { args = { 'Pulse', line } })
    end
end)
