local isFlirActive = false
local flirCam = nil
local currentZoom = 45.0
local visionMode = 0 -- 0: EO DAY, 1: NVG, 2: IR WHT-HOT, 3: IR BLK-HOT
local lockedEntity = nil
local isLocked = false
local searchlightOn = false
local spotlightRadius = 8.0 -- Raio fixo do holofote

-- Controle de exclusividade: [vehNetId] = playerServerId do operador ativo
local activeCamOperator = {}
local activeCamVehicleNet = nil

-- Configuração individual de posição da câmera (X = Lado, Y = Frente, Z = Altura)
-- Cada entrada deve ter um nome de modelo único
local policeAircraftConfig = {
    ["as350b3"]      = { offset = vector3(0.0, 3.2, -1.2) },
    ["p3orionnn"]    = { offset = vector3(0.0, 9.5, -2.2) },
    ["seahawko"]     = { offset = vector3(0.0, 3.2, -1.2) },
    ["esquilooo"]    = { offset = vector3(0.0, 2.4, -1.0) },
    ["as35o0"]       = { offset = vector3(0.0, 2.4, -1.0) },
    ["polmavo"]      = { offset = vector3(0.0, 2.6, -1.1) },
    ["buzzard2o"]    = { offset = vector3(0.0, 2.4, -0.9) },
    ["supervolitoo"] = { offset = vector3(0.0, 2.8, -1.1) },
    ["cargobobo"]    = { offset = vector3(0.0, 5.5, -2.0) }
}

local allowedModelHashes = {}
local hashToModelName = {}
for name, data in pairs(policeAircraftConfig) do
    local h = GetHashKey(name)
    allowedModelHashes[h] = data.offset
    hashToModelName[h] = string.upper(name)
end

local lastTelemetrySend = 0
local lastSlowInfoUpdate = 0
local cachedCamStreet = "---"
local cachedTargetStreet = "---"
local cachedElvFeet = 0
local cachedDistMeters = 0
local cachedHitCoords = vector3(0.0, 0.0, 0.0)
local cachedHitEntity = 0
local cachedHasHit = false

-- Sincronização simples entre clientes para garantir 1 operador por aeronave
RegisterNetEvent("flir:setOperator", function(vehNetId, operatorServerId)
    if operatorServerId and operatorServerId ~= false and operatorServerId ~= 0 then
        activeCamOperator[vehNetId] = operatorServerId
    else
        activeCamOperator[vehNetId] = nil
    end
end)

function GetVehicleNetSafe(vehicle)
    if not vehicle or not DoesEntityExist(vehicle) then return nil end
    if not NetworkGetEntityIsNetworked(vehicle) then
        NetworkRegisterEntityAsNetworked(vehicle)
    end
    local netId = NetworkGetNetworkIdFromEntity(vehicle)
    if netId and netId > 0 then
        return netId
    end
    return nil
end

function IsVehicleCamBusyByOther(vehicle)
    local netId = GetVehicleNetSafe(vehicle)
    if not netId then return false end
    local currentOp = activeCamOperator[netId]
    if currentOp and currentOp ~= GetPlayerServerId(PlayerId()) then
        local opPlayer = GetPlayerFromServerId(currentOp)
        if opPlayer ~= -1 and NetworkIsPlayerActive(opPlayer) then
            local opPed = GetPlayerPed(opPlayer)
            if opPed and DoesEntityExist(opPed) and IsPedInAnyVehicle(opPed, false) then
                if GetVehiclePedIsIn(opPed, false) == vehicle then
                    return true
                end
            end
        end
        -- Operador anterior não está mais válido no veículo
        activeCamOperator[netId] = nil
    end
    return false
end

function ClaimAircraftCam(vehicle, state)
    local netId = GetVehicleNetSafe(vehicle)
    if not netId then return end
    local myServerId = GetPlayerServerId(PlayerId())
    if state then
        activeCamOperator[netId] = myServerId
        activeCamVehicleNet = netId
        TriggerServerEvent("flir:syncOperator", netId, myServerId)
    else
        if activeCamOperator[netId] == myServerId then
            activeCamOperator[netId] = nil
        end
        if activeCamVehicleNet == netId then
            activeCamVehicleNet = nil
        end
        TriggerServerEvent("flir:syncOperator", netId, false)
    end
end

function GetAircraftFLIROffset(vehicle)
    if not vehicle or not DoesEntityExist(vehicle) then return nil end
    return allowedModelHashes[GetEntityModel(vehicle)]
end

function PlayCamSound(soundName)
    PlaySoundFrontend(-1, soundName, "HUD_FRONTEND_DEFAULT_SOUNDSET", true)
end

function ClearTargetLock(playSound)
    lockedEntity = nil
    isLocked = false
    if flirCam and DoesCamExist(flirCam) then
        StopCamPointing(flirCam)
        local rot = GetCamRot(flirCam, 2)
        SetCamRot(flirCam, rot.x, rot.y, rot.z, 2)
    end
    if playSound then
        PlayCamSound("BACK")
    end
    SendNUIMessage({
        type = "updateLock",
        locked = false,
        lightLocked = false
    })
end

-- Raycast otimizado (máscara 3: terreno = 1 + veículos = 2)
function RaycastCam(cam)
    local camCoords = GetCamCoord(cam)
    local camRot = GetCamRot(cam, 2)

    local z = math.rad(camRot.z)
    local x = math.rad(camRot.x)
    local num = math.abs(math.cos(x))

    local dirX = -math.sin(z) * num
    local dirY = math.cos(z) * num
    local dirZ = math.sin(x)

    local endCoordX = camCoords.x + dirX * 1500.0
    local endCoordY = camCoords.y + dirY * 1500.0
    local endCoordZ = camCoords.z + dirZ * 1500.0

    local rayHandle = StartShapeTestRay(
        camCoords.x, camCoords.y, camCoords.z,
        endCoordX, endCoordY, endCoordZ,
        3,
        PlayerPedId(),
        0
    )

    local _, hit, endCoords, _, entityHit = GetShapeTestResult(rayHandle)
    return hit == 1, endCoords, entityHit
end

function GetVehicleDisplayName(vehicle)
    local model = GetEntityModel(vehicle)
    local displayName = GetDisplayNameFromVehicleModel(model)
    if displayName and displayName ~= "" and displayName ~= "CARNOTFOUND" then
        local label = GetLabelText(displayName)
        if label and label ~= "" and label ~= "NULL" then
            return string.upper(label)
        end
        return string.upper(displayName)
    end
    if hashToModelName[model] then
        return hashToModelName[model]
    end
    return tostring(model)
end

function GetVehicleInfo(vehicle)
    local plate = string.gsub(GetVehicleNumberPlateText(vehicle) or "SEM PLACA", "^%s*(.-)%s*$", "%1")
    if plate == "" then plate = "SEM PLACA" end
    local vehName = GetVehicleDisplayName(vehicle)
    return plate, vehName
end

function ToggleFLIR(vehicle, state)
    if state then
        if not vehicle or not DoesEntityExist(vehicle) then
            isFlirActive = false
            return
        end

        if IsVehicleCamBusyByOther(vehicle) then
            isFlirActive = false
            PlayCamSound("BACK")
            BeginTextCommandThefeedPost("STRING")
            AddTextComponentSubstringPlayerName("~w~A câmera já está em uso por outro tripulante.")
            EndTextCommandThefeedPostTicker(false, true)
            return
        end

        ClaimAircraftCam(vehicle, true)

        local offset = GetAircraftFLIROffset(vehicle) or vector3(0.0, 3.0, -1.2)

        flirCam = CreateCam("DEFAULT_SCRIPTED_CAMERA", true)
        AttachCamToEntity(flirCam, vehicle, offset.x, offset.y, offset.z, true)
        SetCamRot(flirCam, -15.0, 0.0, GetEntityHeading(vehicle), 2)
        SetCamFov(flirCam, currentZoom)

        RenderScriptCams(true, true, 400, true, true)
        DisplayRadar(false)

        lastTelemetrySend = 0
        lastSlowInfoUpdate = 0

        SendNUIMessage({
            type = "openFlir",
            radius = string.format("%.1f", spotlightRadius)
        })

        visionMode = 0
        UpdateCamVision(visionMode)
    else
        if vehicle and DoesEntityExist(vehicle) then
            ClaimAircraftCam(vehicle, false)
        elseif activeCamVehicleNet then
            local prevVeh = NetworkGetEntityFromNetworkId(activeCamVehicleNet)
            if prevVeh and DoesEntityExist(prevVeh) then
                ClaimAircraftCam(prevVeh, false)
            else
                activeCamOperator[activeCamVehicleNet] = nil
                activeCamVehicleNet = nil
            end
        end

        ClearTargetLock(false)
        RenderScriptCams(false, true, 400, true, true)
        if flirCam and DoesCamExist(flirCam) then
            DestroyCam(flirCam, false)
        end
        flirCam = nil
        currentZoom = 45.0
        searchlightOn = false
        spotlightRadius = 8.0

        SetNightvision(false)
        SetSeethrough(false)
        ClearTimecycleModifier()
        DisplayRadar(true)

        SendNUIMessage({ type = "closeFlir" })
    end
end

function UpdateCamVision(mode)
    SetNightvision(false)
    SetSeethrough(false)
    ClearTimecycleModifier()

    local modeText = "EO DAY (COLOR)"

    if mode == 0 then
        modeText = "EO DAY (COLOR)"
    elseif mode == 1 then
        SetNightvision(true)
        modeText = "NVG / LOW-LIGHT"
    elseif mode == 2 then
        SetSeethrough(true)
        modeText = "IR: WHITE-HOT"
    elseif mode == 3 then
        SetSeethrough(true)
        SetTimecycleModifier("cinema")
        modeText = "IR: BLACK-HOT"
    end

    PlayCamSound("NAV_UP_DOWN")
    SendNUIMessage({
        type = "updateVision",
        text = modeText
    })
end

CreateThread(function()
    while true do
        local wait = 500
        local playerPed = PlayerPedId()

        if IsPedInAnyVehicle(playerPed, false) then
            local vehicle = GetVehiclePedIsIn(playerPed, false)

            -- Qualquer ocupante da aeronave pode acessar a câmera
            if IsPedInVehicle(playerPed, vehicle, false) and GetAircraftFLIROffset(vehicle) ~= nil then
                wait = 0

                -- Se a câmera estiver ligada, garante que só este jogador ocupa o posto
                if isFlirActive and IsVehicleCamBusyByOther(vehicle) then
                    isFlirActive = false
                    ToggleFLIR(vehicle, false)
                end

                -- Tecla E (38) para ligar/desligar a câmera policial
                if IsControlJustPressed(0, 38) then
                    if not isFlirActive and IsVehicleCamBusyByOther(vehicle) then
                        PlayCamSound("BACK")
                        BeginTextCommandThefeedPost("STRING")
                        AddTextComponentSubstringPlayerName("~w~A câmera já está em uso por outro tripulante.")
                        EndTextCommandThefeedPostTicker(false, true)
                    else
                        isFlirActive = not isFlirActive
                        ToggleFLIR(vehicle, isFlirActive)
                    end
                end

                if isFlirActive then
                    -- Esconde HUD nativo e minimapa do GTA V em todos os frames
                    DisplayRadar(false)
                    HideHudAndRadarThisFrame()

                    DisableControlAction(0, 75, true)  -- Sair do veículo
                    DisableControlAction(0, 69, true)  -- Ataque / Click esq
                    DisableControlAction(0, 22, true)  -- Pular (ESPAÇO)
                    DisableControlAction(0, 246, true) -- Tecla Y

                    -- Tecla Y (246): Alterna entre EO Day / NVG / Térmico
                    if IsDisabledControlJustPressed(0, 246) then
                        visionMode = (visionMode + 1) % 4
                        UpdateCamVision(visionMode)
                    end

                    -- Tecla G (47): Liga / Desliga o Holofote (trava no veículo se houver lock)
                    if IsControlJustPressed(0, 47) then
                        searchlightOn = not searchlightOn
                        PlayCamSound("SELECT")
                        SendNUIMessage({
                            type = "toggleLight",
                            active = searchlightOn,
                            lockedOnTarget = (searchlightOn and isLocked and lockedEntity ~= nil and DoesEntityExist(lockedEntity))
                        })
                    end

                    -- Tecla ESPAÇO (22): Trava / Destrava no veículo mirado
                    if IsDisabledControlJustPressed(0, 22) then
                        if not isLocked then
                            local hit, _, entity = RaycastCam(flirCam)
                            if hit and DoesEntityExist(entity) and IsEntityAVehicle(entity) then
                                lockedEntity = entity
                                isLocked = true
                                local plate, vehName = GetVehicleInfo(entity)
                                PlayCamSound("SELECT")
                                SendNUIMessage({
                                    type = "updateLock",
                                    locked = true,
                                    plate = plate,
                                    hash = vehName,
                                    lightLocked = searchlightOn
                                })
                            else
                                PlayCamSound("BACK")
                            end
                        else
                            ClearTargetLock(true)
                        end
                    end

                    -- Controle de Zoom da câmera ([ = 39 | ] = 40 )
                    if IsControlPressed(0, 39) then
                        currentZoom = math.max(4.0, currentZoom - 1.5)
                        SetCamFov(flirCam, currentZoom)
                    elseif IsControlPressed(0, 40) then
                        currentZoom = math.min(85.0, currentZoom + 1.5)
                        SetCamFov(flirCam, currentZoom)
                    end

                    -- Rastreamento de veículo travado ou movimento livre
                    local hasValidLock = isLocked and lockedEntity and DoesEntityExist(lockedEntity)
                    if hasValidLock then
                        local targetCoords = GetEntityCoords(lockedEntity)
                        PointCamAtCoord(flirCam, targetCoords.x, targetCoords.y, targetCoords.z)

                        if #(GetCamCoord(flirCam) - targetCoords) > 1500.0 then
                            ClearTargetLock(false)
                            hasValidLock = false
                        end
                    else
                        if isLocked then
                            ClearTargetLock(false)
                        end

                        local mouseX = GetDisabledControlNormal(0, 1) * 2.5
                        local mouseY = GetDisabledControlNormal(0, 2) * 2.5
                        local camRot = GetCamRot(flirCam, 2)

                        local newZ = camRot.z - mouseX
                        local newX = math.max(-89.0, math.min(20.0, camRot.x - mouseY))
                        SetCamRot(flirCam, newX, camRot.y, newZ, 2)
                    end

                    -- Holofote em tempo real: travado no veículo se houver lock, ou acompanhando a mira livre
                    if searchlightOn then
                        local camCoords = GetCamCoord(flirCam)
                        local dirX, dirY, dirZ

                        if hasValidLock then
                            local targetCoords = GetEntityCoords(lockedEntity)
                            local vec = targetCoords - vector3(camCoords.x, camCoords.y, camCoords.z - 0.5)
                            local len = #vec
                            if len > 0.001 then
                                dirX, dirY, dirZ = vec.x / len, vec.y / len, vec.z / len
                            else
                                dirX, dirY, dirZ = 0.0, 0.0, -1.0
                            end
                        else
                            local camRot = GetCamRot(flirCam, 2)
                            local z = math.rad(camRot.z)
                            local x = math.rad(camRot.x)
                            local num = math.abs(math.cos(x))
                            dirX, dirY, dirZ = -math.sin(z) * num, math.cos(z) * num, math.sin(x)
                        end

                        DrawSpotLightWithShadow(
                            camCoords.x, camCoords.y, camCoords.z - 0.5,
                            dirX, dirY, dirZ,
                            255, 255, 255,
                            450.0,
                            spotlightRadius,
                            1.0,
                            18.0,
                            50.0,
                            1
                        )
                    end

                    local now = GetGameTimer()
                    local vehCoords = GetEntityCoords(vehicle)

                    -- Intervalo (180 ms) para raycast de distância/elevação, nomes de ruas e dados do alvo
                    if now - lastSlowInfoUpdate >= 180 then
                        lastSlowInfoUpdate = now

                        local hit, hitCoords, hitEntity = RaycastCam(flirCam)
                        cachedHasHit = hit
                        cachedHitCoords = hitCoords
                        cachedHitEntity = hitEntity
                        cachedDistMeters = hit and math.floor(#(vehCoords - hitCoords)) or 0
                        cachedElvFeet = hit and math.floor(hitCoords.z * 3.28084) or 0

                        local s1, s2 = GetStreetNameAtCoord(vehCoords.x, vehCoords.y, vehCoords.z)
                        local street1 = GetStreetNameFromHashKey(s1)
                        local street2 = (s2 ~= 0) and GetStreetNameFromHashKey(s2) or ""
                        cachedCamStreet = street2 ~= "" and (street1 .. " - " .. street2) or street1

                        if hit then
                            local ts1, ts2 = GetStreetNameAtCoord(hitCoords.x, hitCoords.y, hitCoords.z)
                            local tStreet1 = GetStreetNameFromHashKey(ts1)
                            local tStreet2 = (ts2 ~= 0) and GetStreetNameFromHashKey(ts2) or ""
                            cachedTargetStreet = tStreet2 ~= "" and (tStreet1 .. " - " .. tStreet2) or tStreet1
                        else
                            cachedTargetStreet = "---"
                        end

                        if hasValidLock then
                            local plate, vehName = GetVehicleInfo(lockedEntity)
                            SendNUIMessage({
                                type = "updateTargetInfo",
                                plate = plate,
                                hash = vehName
                            })
                        end
                    end

                    -- Throttle (100 ms) para envio de telemetria ao NUI
                    if now - lastTelemetrySend >= 100 then
                        lastTelemetrySend = now

                        local altFeet = math.floor(vehCoords.z * 3.28084)
                        local speedKnots = math.floor(GetEntitySpeed(vehicle) * 1.94384)
                        local vehHeading = math.floor((GetEntityHeading(vehicle) % 360))

                        local camRot = GetCamRot(flirCam, 2)
                        local camHeading = math.floor(((-camRot.z) % 360))

                        local tgtSpd, tgtHdg = nil, nil
                        if hasValidLock then
                            tgtSpd = math.floor(GetEntitySpeed(lockedEntity) * 1.94384)
                            tgtHdg = math.floor((GetEntityHeading(lockedEntity) % 360))
                        elseif cachedHasHit and cachedHitEntity ~= 0 and DoesEntityExist(cachedHitEntity) and IsEntityAVehicle(cachedHitEntity) then
                            tgtSpd = math.floor(GetEntitySpeed(cachedHitEntity) * 1.94384)
                            tgtHdg = math.floor((GetEntityHeading(cachedHitEntity) % 360))
                        end

                        local year = GetClockYear() % 100
                        local month = GetClockMonth() + 1
                        local day = GetClockDayOfMonth()
                        local hour = GetClockHours()
                        local minute = GetClockMinutes()
                        local second = GetClockSeconds()

                        SendNUIMessage({
                            type = "updateTelemetry",
                            unit = "POLICE AIR SUPPORT UNIT",
                            camStreet = cachedCamStreet,
                            targetStreet = cachedTargetStreet,
                            alt = altFeet,
                            spd = speedKnots,
                            hdg = vehHeading,
                            camHeading = camHeading,
                            tgtSpd = tgtSpd,
                            tgtHdg = tgtHdg,
                            elv = cachedElvFeet,
                            rng = cachedDistMeters,
                            fov = math.floor(currentZoom),
                            pitch = camRot.x,
                            yaw = (-camRot.z) % 360,
                            radius = string.format("%.1f", spotlightRadius),
                            lightOn = searchlightOn,
                            lightLocked = (searchlightOn and hasValidLock),
                            dateStr = string.format("%02d/%02d/%02d", day, month, year),
                            timeStr = string.format("%02d:%02d:%02d Z", hour, minute, second)
                        })
                    end
                end
            end
        else
            if isFlirActive then
                isFlirActive = false
                ToggleFLIR(nil, false)
            end
        end
        Wait(wait)
    end
end)

AddEventHandler("onResourceStop", function(resourceName)
    if GetCurrentResourceName() == resourceName and isFlirActive then
        isFlirActive = false
        ToggleFLIR(nil, false)
    end
end)

-- Comando para calibrar a posição da câmera em tempo real (Ex: /ajustarflir 0.0 10.5 -2.5)
RegisterCommand('ajustarflir', function(source, args)
    if not isFlirActive or not flirCam then return end
    local vehicle = GetVehiclePedIsIn(PlayerPedId(), false)
    local x = tonumber(args[1]) or 0.0
    local y = tonumber(args[2]) or 9.5
    local z = tonumber(args[3]) or -2.2

    AttachCamToEntity(flirCam, vehicle, x, y, z, true)
end, false)