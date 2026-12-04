# EnergyPlus for ConstructCraft

[Português](README.pt-BR.md)

A [ConstructCraft](https://github.com/francisreboucas/constructcraft) plugin
(plugin API 2) that exports the building as an
[EnergyPlus](https://energyplus.net) 26.2 energy model (IDF), simulates it
with EnergyPlus and brings each room's heating and cooling back to the room:

- a **thermal zone per room**, with its walls, floor and ceiling or roof,
  from the rooms' outlines and heights;
- **walls between rooms** as matched interzone surfaces, the others outside;
  floors on the lowest level on the ground; constructions from the wall,
  floor and roof types' layers and the materials' thermal properties;
- **windows and doors** in outside walls;
- **people, lighting, equipment and infiltration**, a heating and cooling
  thermostat and an ideal loads air system per zone;
- annual heating and cooling outputs (monthly and for the year) and the
  summary tables in CSV and HTML;
- **Simulate** runs EnergyPlus on the model with a weather file and keeps
  each room's annual and monthly heating and cooling energy and peak loads
  in the project.

## Requirements

- ConstructCraft with plugin API 2.
- To simulate: [EnergyPlus](https://energyplus.net) installed (tested with
  26.2; the installer or the portable archive). Exporting the IDF does not
  need it.
- The plugin asks for the **tools** permission (to run external programs):
  tick *Allow it to run external programs* in *Manage → Plugins*. Then
  choose the program in *Manage → Plugins → EnergyPlus → External programs*
  (*Browse…* to `energyplus.exe` in the EnergyPlus folder, or *Use …* when
  it is on `PATH`). From the command line, give it for one run or store it:

```sh
ccad --plugins <plugins folder> --tool energyplus.energyplus=<EnergyPlus folder>/energyplus.exe run energyplus__simulate weather=<file.epw>
ccad plugins tools <plugins folder> energyplus energyplus=<EnergyPlus folder>/energyplus.exe --test
```

Weather files: EnergyPlus's `WeatherData` folder holds a few;
[climate.onebuilding.org](https://climate.onebuilding.org) has them for
most of the world.

## Commands

| Command | Does |
|---|---|
| `energyplus__export_idf path=<file.idf>` | Writes the model. In the app: *EnergyPlus model (.idf)* in the *Export* group of the *File* tab, or the *Export IDF* button. Returns the number of zones, surfaces, windows and doors, and the warnings. |
| `energyplus__check` | Lists what the export would leave out or guess, with the elements to fix: rooms without a boundary or height, overlapping rooms, materials without thermal properties, doors and windows that do not fit, no site location… |
| `energyplus__simulate weather=<file.epw> [report=<file.htm>]` | Exports the model, runs EnergyPlus with the weather file (in a temporary folder), and keeps the results on the rooms and the project; with `report`, saves EnergyPlus's HTML summary there. Returns the totals, a row per room (name, area, heating and cooling kWh and kWh/m², peak loads) and EnergyPlus's warning count. When EnergyPlus fails (a fatal error, or it exits with an error) the command fails with EnergyPlus's first error messages and changes nothing. The *Simulate* button. |
| `energyplus__results` | The stored results: totals, a row per room, and `stale` when the model changed after the simulation. The *Results* button. |
| `energyplus__report path=<file.html>` | Saves a report of the stored results as a web page to open in a browser (see below). The *Report* button. |
| `energyplus__heatmap view=<floor plan> [metric=total\|heating\|cooling]` | Colors the rooms of a floor plan by their kWh/m² per year and adds a legend beside them. The *Heat Map* button. |
| `energyplus__heatmap_clear [view=<view>]` | Removes the heat map from a view, or from every view. |
| `energyplus__clear_results` | Removes the stored results, and the heat maps. |

```sh
ccad --plugins . -p house.ccad run energyplus__check
ccad --plugins . -p house.ccad run energyplus__export_idf path=house.idf
energyplus -w USA_CO_Golden-NREL.724666_TMY3.epw -d out -r house.idf
ccad --plugins . --tool energyplus.energyplus=<path>/energyplus.exe -p house.ccad --save \
  run energyplus__simulate weather=USA_CO_Golden-NREL.724666_TMY3.epw report=house.htm
ccad --plugins . -p house.ccad run energyplus__results
```

### Seeing the results

For people who do not read JSON:

- **Report** writes one self-contained HTML page (no scripts, nothing beside
  it, prints well): cards with the year's heating and cooling (kWh and
  kWh/m²), a month-by-month chart, each level's plan with its rooms colored
  by their heating + cooling per m² (all levels at the same scale and on the
  same color scale), the rooms compared in bars and a table with the peak
  loads, the findings of *Check* explained in plain words with what to do
  and the elements concerned, the assumptions (the settings the simulation
  used) and how to read the numbers. Before a simulation it holds only the
  findings. A banner says when the results are stale.
- **Heat Map** draws, in a floor plan, a solid filled region over each
  room that has results (filled region types `EnergyPlus <metric> <n>`, 30 %
  transparent so the walls and room tags show) and a legend of text notes
  (text type `EnergyPlus legend`) to the right of the rooms, sized for the
  view's scale. The five classes are equal steps from the lowest to the
  highest value of the whole project, so a color means the same on every
  level and in the report. Drawing it again in a view replaces it; the
  plugin finds its elements by those types.

Both write in the language of the *Report language* setting (English or
Brazilian Portuguese): plugins cannot read the application's language.

### What is stored

Simulate keeps, in the project (the `energyplus` plugin's data, saved in the
`.ccad` file), on each room that became a zone:

| Field | |
|---|---|
| `zone` | the zone's name (`<number> <name>`) |
| `area_m2` | the zone's floor area |
| `heating_kwh`, `cooling_kwh` | the year's heating and cooling energy of its ideal loads system |
| `heating_kwh_m2`, `cooling_kwh_m2` | the same per m² of floor |
| `monthly.heating`, `monthly.cooling` | 12 values each, kWh, January first |
| `peak_heating_w`, `peak_cooling_w` | the highest sensible heating and cooling load of the year, W |

and on the project: `weather` (the file's name), `energyplus` (the version
that ran), `warnings` and `severe` (EnergyPlus's message counts), `rooms`,
`total_heating_kwh`, `total_cooling_kwh`, `area_m2` and `stale`. Rooms that
are no longer zones lose their results at the next simulation. A change to
the model after a simulation (by anything but this plugin's commands) marks
the results `stale`. The results are part of the project's undo history:
undoing *Simulate* removes them.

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
| Report language | English (or Brazilian Portuguese): the report and the heat map's legend |

```sh
ccad plugins settings <plugins folder> energyplus heating_setpoint=18 window_u=2.8
```

## Limitations (version 0.3)

- Floors and ceilings between storeys are adiabatic; a floor or ceiling only
  partly over or under rooms is treated as wholly one or the other.
- Doors and windows between two rooms are left out; so are those in arc walls.
- Glazed doors are exported as opaque doors; frames, shading and attics are
  not modelled; the ground is at a constant 18 °C.
- Walls between rooms of different levels are not matched.
- Simulation results are those of **ideal loads** systems (the energy the
  zones need, not a real system's consumption) with the plugin's loads,
  schedules and setpoints; cooling includes the latent part; peak loads are
  sensible only, and each room's peak is its own (not coincident).
- Only EnergyPlus 26.2 was tested. With another version the model's
  `Version` is set to the program's and a note is returned: objects that
  changed between versions may fail.
- While EnergyPlus runs, the project cannot be edited (in the app, a dialog
  with *Cancel*); the run is stopped after an hour.
- The results are not shown in schedules or tags: read them with *Results*
  or `plugin_data_get`.

[docs/mapping.md](docs/mapping.md) describes the mapping in full: what is
read, the geometry rules, the materials' defaults, the warnings, the
approximations and how the simulation's outputs are read.

## Development

- `main.lua` registers the commands; `lib/` holds the modules: `model.lua`
  reads the project, `building.lua` makes the EnergyPlus objects, `geom.lua`
  the geometry, `idf.lua` writes the file, `results.lua` reads EnergyPlus's
  outputs, `materials.lua` and `expr.lua`.
- `ccad plugins test . --tool energyplus.energyplus=<path>/energyplus.exe`
  runs `tests/*_test.lua`. Without `--tool` the simulation tests pass without
  simulating, and one checks that `simulate` says how to choose the program.
  `tests/simulate_test.lua` names the Golden weather file it uses (`GOLDEN`)
  and writes a file that is not a weather file
  (`energyplus-test-not-weather.epw`) in the folder `ccad` runs in.
- The unit tests of the pure modules live in `lib/selftest.lua` and run
  through the developer command `energyplus__self_test` (test scripts cannot
  load the plugin's modules); it has no button and changes nothing.
- `tools/validate.ps1` exports projects, simulates them with EnergyPlus and
  checks the results (no severe or fatal errors, zone areas within 2 % of the
  rooms'); `tests/models/two_storey.lua` builds a two-storey test house.

```powershell
powershell -ExecutionPolicy Bypass -File tools\validate.ps1 -Ccad <ccad.exe> `
  -EnergyPlus <EnergyPlus folder> -Epw <weather.epw> -Out <run folder> -TwoStorey house.ccad
```

## License

GPL-3.0-or-later (see [LICENSE](LICENSE)).
