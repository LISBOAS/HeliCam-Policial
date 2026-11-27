local aircraftOperators = {}

RegisterNetEvent("flir:syncOperator", function(vehNetId, operatorServerId)
    local src = source
    if not vehNetId then return end

    if operatorServerId then
        if not aircraftOperators[vehNetId] or aircraftOperators[vehNetId] == src then
            aircraftOperators[vehNetId] = src
            TriggerClientEvent("flir:setOperator", -1, vehNetId, src)
        else
            TriggerClientEvent("flir:setOperator", src, vehNetId, aircraftOperators[vehNetId])
        end
    else
        if aircraftOperators[vehNetId] == src then
            aircraftOperators[vehNetId] = nil
            TriggerClientEvent("flir:setOperator", -1, vehNetId, nil)
        end
    end
end)

AddEventHandler("playerDropped", function()
    local src = source
    for vehNetId, opId in pairs(aircraftOperators) do
        if opId == src then
            aircraftOperators[vehNetId] = nil
            TriggerClientEvent("flir:setOperator", -1, vehNetId, nil)
        end
    end
end)