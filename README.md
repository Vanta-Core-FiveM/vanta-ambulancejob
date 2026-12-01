# vanta-ambulancejob

Health, injuries, death and the EMS job for [Vanta Core](https://github.com/Vanta-Core-FiveM/vanta-core). Forked from qb-ambulancejob.

- **Going down:** a hard hit puts you in last stand. You can be helped up, and after a while you can call
  for help (G). Bleed out and you die.
- **Dying:** a timer runs, then holding E respawns you in a bed at the nearest hospital, for a bill. You
  keep your items (set `Config.WipeInventoryOnRespawn` to lose them). Down or dead players stay that way after a relog.
- **Injuries:** wounds on each body part, bleeding, limping, blackouts. Bandages, IFAKs and painkillers.
- **Hospitals:** check in at the desk to be treated for a bill (or a doctor is called when enough EMS are on
  duty), lie in a bed.
- **EMS job:** duty, personal locker, ambulances and a helicopter, the hospital elevator, revive (`/revivep`),
  treat (`/heal`) and check (`/status`) patients, and alerts with blips when someone goes down (`/911e`).
- **Admin:** `/revive [id]`, `/aheal [id]`, `/kill [id]`, `/setpain [id]`, and txAdmin's heal button.

The down/dead screen and the menus use the Vanta UI. No PolyZone, qb-menu or progressbar needed.

## Requirements

- [vanta-core](https://github.com/Vanta-Core-FiveM/vanta-core) and [oxmysql](https://github.com/overextended/oxmysql)
- [vanta-inventory](https://github.com/Vanta-Core-FiveM/vanta-inventory) (or qb-inventory)

### Optional

- [vanta-target](https://github.com/Vanta-Core-FiveM/vanta-target): desks, beds, EMS points, garages and
  elevators use target. Without it, or with `setr UseTarget false`, they use [E] prompts
- [vanta-phone](https://github.com/Vanta-Core-FiveM/vanta-phone): hospital bills arrive as a text
- [vanta-banking](https://github.com/Vanta-Core-FiveM/vanta-banking), or another banking resource with an `AddMoney(account, amount, reason)` export (`Config.BankingResource`): bills go to
  the `ambulance` society account. Without one they're just taken from the patient.

## Installation

Put this folder in your `resources` directory and add, after `vanta-core`:

```cfg
ensure vanta-ambulancejob
```

It also answers to the `qb-ambulancejob` name, and turns off spawnmanager's automatic respawn (which
otherwise brings you back as a random character when you die).

Settings are in `config.lua`; hospitals, beds, garages and the other locations in `Config.Locations`.

## Security

The server decides. It tracks who is down or dead and runs its own respawn timer, picks beds, checks the
check-in desk distance, counts doctors from real job data, and bills. Reviving or treating someone is
started and finished on the server: it checks the distance (`Config.ReviveDistance`), the job, the
patient's state, the item, and the time it took. Medical items are timed the same way. The EMS locker and
vehicles check the job, duty, grade and location, and vehicles are spawned by the server.

### Changes from qb-ambulancejob

Removed because any client could misuse them: `hospital:server:SendToBed` and `RespawnAtHospital`
(revive yourself, skip the timer), `SetDeathStatus` / `SetLaststandStatus` (escape death by relogging),
`resetHungerThirst` (free food), `AddDoctor` / `RemoveDoctor` (fake the doctor count and lock check-in),
`ambulanceAlert` (spam EMS with any text), `RevivePlayer` and `TreatWounds` (revive or heal anyone, anywhere),
`removeBandage` / `removeIfaks` / `removePainkillers`, and the auto-ban on a failed revive. Other resources
can use the exports: `Revive(source)`, `IsDown(source)`, `GetState(source)`, `GetDoctorCount()`.

Also removed: the Medal.tv clip helper.

## Testing

```sh
lua tools/test_server.lua
```

Runs the server code against fake natives (49 checks: dying and respawning, check-in, beds, revives,
treatment, items, the locker, vehicles, alerts, admin commands).

## Credits

Based on qb-ambulancejob by the QBCore Framework team and contributors; their history is kept in this repository's git log.

## License

    vanta-ambulancejob
    Copyright (C) 2026 Vanta Core contributors

    Based on qb-ambulancejob, QBCore Framework
    Copyright (C) 2021 Joshua Eger

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <https://www.gnu.org/licenses/>
