local escort = {
    id = 'escort',
    label = 'Escort',
    loop = { dict = 'switch@trevor@escorted_out', clip = '001215_02_trvs_12_escorted_out_idle_guard2', flag = 49 },
}

local putInVehicle = {
    id = 'putInVehicle',
    label = 'Put in Vehicle',
    progress = 'Putting in vehicle',
    duration = 2000,
    anim = { dict = 'random@mugging4', clip = 'struggle_loop_b_thief', flag = 49 },
}

local takeOutOfVehicle = {
    id = 'takeOutOfVehicle',
    label = 'Take Out of Vehicle',
    progress = 'Taking out of vehicle',
    duration = 2000,
    anim = { dict = 'anim@gangops@morgue@table@', clip = 'player_search', flag = 49 },
}

JobMenu = {}

JobMenu.types = {
    {
        id = 'gov',
        title = 'Gov Menu',
        groups = {
            {
                target = 'player',
                actions = {
                    {
                        id = 'cuff',
                        label = 'Handcuff',
                        progress = 'Handcuffing',
                        duration = 3750,
                        canCancel = false,
                        anim = { dict = 'mp_arrest_paired', clip = 'cop_p2_back_right', flag = 2, blendIn = 8.0 },
                        targetAnim = { dict = 'mp_arrest_paired', clip = 'crook_p2_back_right', flag = 2 },
                    },
                    {
                        id = 'uncuff',
                        label = 'Uncuff',
                        progress = 'Removing handcuffs',
                        duration = 5500,
                        anim = { dict = 'mp_arresting', clip = 'a_uncuff', flag = 2, blendIn = 8.0 },
                        targetAnim = { dict = 'mp_arresting', clip = 'b_uncuff', flag = 2 },
                    },
                    {
                        id = 'search',
                        label = 'Search',
                        progress = 'Searching',
                        duration = 3000,
                        anim = { dict = 'anim@gangops@facility@servers@bodysearch@', clip = 'player_search', flag = 49 },
                    },
                    escort,
                    putInVehicle,
                    takeOutOfVehicle,
                    {
                        id = 'checkId',
                        label = 'Check ID',
                        progress = 'Checking ID',
                        duration = 2000,
                        anim = { dict = 'mp_common', clip = 'givetake1_a', flag = 49 },
                    },
                },
            },
            {
                target = 'vehicle',
                actions = {
                    {
                        id = 'checkPlate',
                        label = 'Check Plate',
                        progress = 'Checking plate',
                        duration = 3000,
                        anim = { dict = 'random@arrests', clip = 'generic_radio_chatter', flag = 49 },
                    },
                    {
                        id = 'unlockVehicle',
                        label = 'Unlock Vehicle',
                        progress = 'Unlocking vehicle',
                        duration = 6000,
                        anim = { dict = 'veh@break_in@0h@p_m_one@', clip = 'low_force_entry_ds', flag = 49 },
                    },
                    {
                        id = 'impoundVehicle',
                        label = 'Impound Vehicle',
                        progress = 'Impounding vehicle',
                        duration = 6000,
                        anim = { dict = 'missheistdockssetup1clipboard@base', clip = 'base', flag = 49 },
                        prop = {
                            { model = 'prop_notepad_01', bone = 18905, pos = vector3(0.1, 0.02, 0.05), rot = vector3(10.0, 0.0, 0.0) },
                            { model = 'prop_pencil_01', bone = 58866, pos = vector3(0.11, -0.02, 0.001), rot = vector3(-120.0, 0.0, 0.0) },
                        },
                    },
                },
            },
        },
    },
    {
        id = 'medical',
        title = 'Medical Menu',
        groups = {
            {
                target = 'player',
                actions = {
                    {
                        id = 'revive',
                        label = 'Revive',
                        progress = 'Reviving patient',
                        duration = 10000,
                        anim = { dict = 'mini@cpr@char_a@cpr_str', clip = 'cpr_pumpchest', flag = 1 },
                    },
                    {
                        id = 'heal',
                        label = 'Heal',
                        progress = 'Treating wounds',
                        duration = 5000,
                        anim = { dict = 'missheistdockssetup1clipboard@idle_a', clip = 'idle_a', flag = 49 },
                        prop = { model = 'prop_rolled_sock_02', bone = 60309, pos = vector3(-0.14, -0.14, -0.08), rot = vector3(-50.0, -50.0, 0.0) },
                    },
                    {
                        id = 'checkPatient',
                        label = 'Check Patient',
                        progress = 'Checking patient',
                        duration = 2500,
                        anim = { dict = 'missfam4', clip = 'base', flag = 49 },
                        prop = { model = 'p_amb_clipboard_01', bone = 36029, pos = vector3(0.16, 0.08, 0.1), rot = vector3(-130.0, -50.0, 0.0) },
                        downAnim = { dict = 'amb@medic@standing@kneel@base', clip = 'base', flag = 1 },
                    },
                    escort,
                    putInVehicle,
                    takeOutOfVehicle,
                },
            },
        },
    },
    {
        id = 'mechanic',
        title = 'Mechanic Menu',
        groups = {
            {
                target = 'vehicle',
                actions = {
                    {
                        id = 'repairVehicle',
                        label = 'Repair Vehicle',
                        progress = 'Repairing vehicle',
                        duration = 10000,
                        anim = { dict = 'mini@repair', clip = 'fixing_a_ped', flag = 1 },
                    },
                    {
                        id = 'cleanVehicle',
                        label = 'Clean Vehicle',
                        progress = 'Cleaning vehicle',
                        duration = 7000,
                        anim = { dict = 'timetable@floyd@clean_kitchen@base', clip = 'base', flag = 49 },
                        prop = { model = 'prop_sponge_01', bone = 28422, pos = vector3(0.0, 0.0, -0.01), rot = vector3(90.0, 0.0, 0.0) },
                    },
                    {
                        id = 'flipVehicle',
                        label = 'Flip Vehicle',
                        progress = 'Flipping vehicle',
                        duration = 6000,
                        anim = { dict = 'missfinale_c2ig_11', clip = 'pushcar_offcliff_f', flag = 1 },
                    },
                },
            },
        },
    },
}

function JobMenu.getType(typeId)
    for _, menu in ipairs(JobMenu.types) do
        if menu.id == typeId then
            return menu
        end
    end
end

function JobMenu.getAction(typeId, actionId)
    local menu = JobMenu.getType(typeId)
    if not menu then
        return
    end

    for _, group in ipairs(menu.groups) do
        for _, action in ipairs(group.actions) do
            if action.id == actionId then
                return action, group.target
            end
        end
    end
end
