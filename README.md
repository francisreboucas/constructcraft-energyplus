# EnergyPlus for ConstructCraft

[Português](README.pt-BR.md)

A [ConstructCraft](https://github.com/francisreboucas/constructcraft) plugin
(plugin API 2) that exports the building as an
[EnergyPlus](https://energyplus.net) 26.2 energy model (IDF), ready to
simulate with a weather file:

- a **thermal zone per room**, with its walls, floor and ceiling or roof,
  from the rooms' outlines and heights;
- **walls between rooms** as matched interzone surfaces, the others outside;
  floors on the lowest level on the ground; constructions from the wall,
  floor and roof types' layers and the materials' thermal properties;
- **windows and doors** in outside walls;
- **people, lighting, equipment and infiltration**, a heating and cooling
  thermostat and an ideal loads air system per zone;
- annual heating and cooling outputs (monthly and for the year) and the
  summary tables in CSV and HTML.

## Commands

| Command | Does |
|---|---|
| `energyplus__export_idf path=<file.idf>` | Writes the model. In the app: *EnergyPlus model (.idf)* in the *Export* group of the *File* tab, or the *Export IDF* button. Returns the number of zones, surfaces, windows and doors, and the warnings. |
| `energyplus__check` | Lists what the export would leave out or guess, with the elements to fix: rooms without a boundary or height, overlapping rooms, materials without thermal properties, doors and windows that do not fit, no site location… |

```sh
ccad --plugins . -p house.ccad run energyplus__check
ccad --plugins . -p house.ccad run energyplus__export_idf path=house.idf
energyplus -w USA_CO_Golden-NREL.724666_TMY3.epw -d out -r house.idf
```

Set the project's site location (*Manage → Project → Site Location*, or `site_set`) so the
building faces the right way; without one EnergyPlus takes the location from
the weather file.

## Settings

| Setting | Default |
|---|---|
| Floor area per person | 25 m² |
| Lighting power | 5 W/m² |
| Equipment power | 4 W/m² |
| Infiltration | 0.5 air changes per hour |
| Heating and cooling setpoints | 20 °C and 25 °C |
| Window U-factor and solar heat gain coefficient | 5.8 W/m²K and 0.82 (single clear glass) |
| Terrain | Suburbs (or open country, city center) |

```sh
ccad plugins settings <plugins folder> energyplus heating_setpoint=18 window_u=2.8
```

## Limitations (version 0.1)

- Floors and ceilings between storeys are adiabatic; a floor or ceiling only
  partly over or under rooms is treated as wholly one or the other.
- Doors and windows between two rooms are left out; so are those in arc walls.
- Glazed doors are exported as opaque doors; frames, shading and attics are
  not modelled; the ground is at a constant 18 °C.
- Walls between rooms of different levels are not matched.

[docs/mapping.md](docs/mapping.md) describes the mapping in full: what is
read, the geometry rules, the materials' defaults, the warnings and the
approximations.

## Development

- `main.lua` registers the commands; `lib/` holds the modules: `model.lua`
  reads the project, `building.lua` makes the EnergyPlus objects, `geom.lua`
  the geometry, `idf.lua` writes the file, `materials.lua` and `expr.lua`.
- `ccad plugins test .` runs `tests/*_test.lua`; the unit tests of the pure
  modules live in `lib/selftest.lua` and run through the
  `energyplus__self_test` command (test scripts cannot load the plugin's
  modules).
- `tools/validate.ps1` exports projects, simulates them with EnergyPlus and
  checks the results (no severe or fatal errors, zone areas within 2 % of the
  rooms'); `tests/models/two_storey.lua` builds a two-storey test house.

```powershell
powershell -ExecutionPolicy Bypass -File tools\validate.ps1 -Ccad <ccad.exe> `
  -EnergyPlus <EnergyPlus folder> -Epw <weather.epw> -Out <run folder> -TwoStorey house.ccad
```

## License

GPL-3.0-or-later (see [LICENSE](LICENSE)).
