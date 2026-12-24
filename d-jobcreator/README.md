Job Creator script for FiveM 

requirements - 
es_extended
ox_lib
ox_target
oxmysql
ox_inventory

For suggestions or support check out our Discord!:

https://discord.gg/4QXR8xCamK

Installation -

1. Keep the folder name `d-jobcreator` (the UI depends on it).
2. In server.cfg, after the requirements above: `ensure d-jobcreator`

The database is set up automatically on start. If your MySQL user is not allowed to
create or alter tables, import `d_garages.sql` yourself instead.

`/jobcreator` works for the ESX groups listed in `Config.AllowedGroups` (config.lua):
servermanager, generalmanager, founder.

Menu Job (F4) -

In `/jobcreator`, click a job and open `Menu Job`, then tick Gov, Medical and/or Mechanic and save.
Players with that job open the menu with F4, in the top left corner. For everyone else the key does nothing. The change applies immediately, no restart needed.

Add these items to `ox_inventory/data/items.lua` (skip the ones you already have) and restart the server:

```lua
['handcuffs'] = { label = 'Handcuffs', weight = 250, client = { image = 'WEAPON_HANDCUFFS.png' } },
['handcuff_key'] = { label = 'Handcuff Key', weight = 20, client = { image = 'key.png' } },
['gov_badge'] = { label = 'Badge', weight = 50, client = { image = 'card_id.png' } },
['medikit'] = { label = 'Medikit', weight = 500 },
['medical_bag'] = { label = 'Medical Bag', weight = 1500, client = { image = 'advancedkit.png' } },
['fixkit'] = { label = 'Repair Kit', weight = 1500, client = { image = 'WEAPON_WRENCH.png' } },
['sponge'] = { label = 'Sponge', weight = 100 },
['carjack'] = { label = 'Car Jack', weight = 3000 },
```

`radio`, `lockpick` and `bandage` are already part of ox_inventory. Any item that is still missing is
listed in the server console when the resource starts. `sponge` and `carjack` have no picture in
ox_inventory, put `sponge.png` and `carjack.png` in `ox_inventory/web/images` if you want one.

| Menu | Action | Item | Used up |
| --- | --- | --- | --- |
| Gov | Handcuff | handcuffs | yes, returned by Uncuff |
| Gov | Uncuff | handcuff_key | no |
| Gov | Search, Escort, Put in / Take Out of Vehicle, Check ID | gov_badge | no |
| Gov | Check Plate, Impound Vehicle | radio | no |
| Gov | Unlock Vehicle | lockpick | yes |
| Medical | Revive | medikit | yes |
| Medical | Heal | bandage | yes |
| Medical | Check Patient, Escort, Put in / Take Out of Vehicle | medical_bag | no |
| Mechanic | Repair Vehicle | fixkit | yes |
| Mechanic | Clean Vehicle | sponge | no |
| Mechanic | Flip Vehicle | carjack | no |

The officer walks up to the target before an action starts, and an armed player puts the weapon away.
`Config.EscortPosition` (config.lua) sets where an escorted player stands, seen from the officer:
the first number is to the right, the second is to the front, in meters.

Boss menu, Clothing and Shop -

In `/jobcreator`, click a job and open `Boss menu`, `Clothing` or `Shop`. Type the location as
`x, y, z` or `vector3(x, y, z)`, or stand on the spot and press `Use my position`, then save.
Members of the job see a blue marker there and open it with ox_target. Changes apply immediately.

- Boss menu: also pick the lowest rank that can open it. The boss can hire nearby players, change
  ranks, fire (also offline employees), and set an outfit for each rank from the clothes they are
  wearing. A boss can only manage ranks below their own.
- Outfits are kept separately for male and female characters. A male boss sets the male outfit, a
  female boss the female one. They need the default freemode characters.
- Clothing: members put on the outfit of their own rank, or change back to their own clothes.
- Shop: search the items registered in ox_inventory, add them and set a price for each. Members pay
  with cash or bank, the money leaves the game.
- The Money tab uses the `society_<job>` account of esx_addonaccount and creates it when missing.
  Without esx_addonaccount the tab is hidden.
- The boss menu also shows the number of employees, who is online, salaries and the society balance.
  "Last seen" needs the `last_seen` column that newer ESX versions have in `users`.
- The logo in `/jobcreator` and in these windows is `html/logo.png`. Replace the file to change it.

Config -

`Config.NotificationSystem`: djonza, ox_lib, esx or custom.
`Config.JobMenuItems`: item for each action. `remove = true` uses it up, `false` instead of the table means no item.
`Config.JobMenuKey`: default key, changing it also applies to players who joined before. Players can
set their own key in the FiveM key bindings.
`Config.ReviveEvent`: client event that revives a player, if you don't use esx_ambulancejob or esx_death.
`reloadgarages` and `reloadstashes` are console commands.
