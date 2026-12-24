JobBlips = {}

JobBlips.CUSTOM = 'custom'

JobBlips.types = {
    { id = 'mechanic', label = 'MechanicBlip', color = '#ffe600', sprite = 446, names = { 'mechanic' }, sees = {} },
    { id = 'police', label = 'PoliceBlip', color = '#1e6bff', sprite = 60, names = { 'police', 'sheriff' }, sees = { 'mechanic', 'ambulance', 'taxi', 'army', 'government' } },
    { id = 'ambulance', label = 'AmbulanceBlip', color = '#ff1f1f', sprite = 61, names = { 'ambulance', 'ems' }, sees = {} },
    { id = 'taxi', label = 'TaxiBlip', color = '#ff8c00', sprite = 198, names = { 'taxi' }, sees = {} },
    { id = 'army', label = 'ArmyBlip', color = '#7b4a1e', sprite = 421, names = { 'army', 'military' }, sees = { 'ambulance', 'taxi', 'mechanic', 'government', 'police' } },
    { id = 'government', label = 'GovernmentBlip', color = '#1fbf3a', sprite = 475, names = { 'gov' }, sees = { 'ambulance', 'taxi', 'mechanic', 'police', 'army' } },
    { id = 'fbi', label = 'FBIBlip', color = '#000000', sprite = 60, names = { 'fbi', 'fib' }, sees = {}, seesAll = true },
    { id = JobBlips.CUSTOM, label = 'Custom', color = '#ffffff', sprite = 475, names = {}, sees = {} },
}

JobBlips.markers = {
    { id = 1, label = 'Cylinder', ground = true },
    { id = 25, label = 'Ring', ground = true },
    { id = 23, label = 'Thick ring', ground = true },
    { id = 26, label = 'Ring with arrow', ground = true },
    { id = 27, label = 'Split ring', ground = true },
    { id = 0, label = 'Cone' },
    { id = 2, label = 'Thick arrow', flip = true },
    { id = 3, label = 'Thin arrow', flip = true },
    { id = 20, label = 'Chevron', flip = true },
    { id = 21, label = 'Double chevron', flip = true },
    { id = 22, label = 'Triple chevron', flip = true },
    { id = 28, label = 'Sphere' },
    { id = 32, label = 'Question mark' },
    { id = 34, label = 'Helicopter' },
    { id = 36, label = 'Car' },
    { id = 39, label = 'Truck' },
}

local function findById(list, id)
    for _, entry in ipairs(list) do
        if entry.id == id then
            return entry
        end
    end
end

function JobBlips.getType(id)
    return findById(JobBlips.types, id)
end

function JobBlips.getMarker(id)
    return findById(JobBlips.markers, id)
end

function JobBlips.guessType(jobName)
    local name = jobName:lower()
    for _, blipType in ipairs(JobBlips.types) do
        for _, part in ipairs(blipType.names) do
            if name:find(part, 1, true) then
                return blipType
            end
        end
    end
    return JobBlips.getType(JobBlips.CUSTOM)
end

function JobBlips.toRgb(color)
    local value = tonumber(color:sub(2), 16)
    return value >> 16, (value >> 8) & 0xFF, value & 0xFF
end

function JobBlips.toBlipColor(color)
    local value = tonumber(color:sub(2), 16)
    return math.max(value, 0x010101) << 8 | 0xFF
end
