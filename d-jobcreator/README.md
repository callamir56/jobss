Job Creator script for FiveM 

requirements - 
es_extended
ox_lib
ox_target
oxmysql
ox_inventory (only for job stashes)

For suggestions or support check out our Discord!:

https://discord.gg/4QXR8xCamK

Installation -

1. Keep the folder name `d-jobcreator` (the UI depends on it).
2. Import `d_garages.sql` into your ESX database.
3. In server.cfg, after the requirements above: `ensure d-jobcreator`

`/jobcreator` works for the ESX groups listed in `Config.AllowedGroups` (config.lua):
servermanager, generalmanager, founder.
