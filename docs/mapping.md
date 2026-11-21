# ConstructCraft → EnergyPlus mapping

How `energyplus__export_idf` turns a ConstructCraft project into an
EnergyPlus 26.2 model, what it reads, and where version 0.1 approximates.
`energyplus__check` runs the same export without writing and returns its
warnings. `energyplus__simulate` runs the same export through EnergyPlus and
reads its outputs back ([Simulation results](#simulation-results)).

Code: `lib/model.lua` reads the session into plain tables,
`lib/building.lua` makes the EnergyPlus objects from them, `lib/geom.lua`
holds the geometry, `lib/idf.lua` writes the file and `lib/results.lua`
reads EnergyPlus's outputs.

## What the model gives (investigated on `examples/casa_simples.ccad`, `examples/showcase.ccad` and the IFC test fixtures)

| Data | Command and field | Notes |
|---|---|---|
| Levels | `levels_list`: `id`, `elevation` | Sorted by elevation. |
| Rooms | `element_get`: `params.number`, `params.name`, `params.height`, `derived.boundary`, `derived.area`, `level` | `derived.boundary` is the room's **interior** outline (the faces of its bounding walls), counter-clockwise in every sample, but read either way. Curved walls give a polyline. Rooms always have a height (the level's by default). A room that is not enclosed cannot be created, but may lose its boundary later. |
| Walls | `element_get`: `params.start`, `params.end`, `params.bulge`, `params.location_line`, `params.base_offset`, `derived.thickness`, `derived.height`; `type_get`: `params.layers`, `params.function` | Layers are listed **exterior first**, and the exterior face is on the **left** of `start → end` (`cc_core` `location_offset`: "measured from the centerline towards the exterior (left) face"). The drawn line is the `location_line` (centerline, finish or core faces), so the centerline is recovered from the type's layers. Arc walls: `bulge` = tan(sweep/4), positive counter-clockwise. |
| Doors and windows | `element_get`: `params.host`, `params.offset` (along the host's location line from its start to the opening's center), `params.sill_height` (above the wall's base) | **Their width and height are not in `element_get`.** Component types keep them as expressions (`params.def.opening.width = "Largura"`) over the type's parameters; the plugin evaluates them (`lib/expr.lua`, the grammar of `cc_core::expr`) with `component_params_get`. Plain door/window types give `params.width`/`height`. |
| Floors | `element_get`: `params.boundary`, `params.height_offset`; `type_get`: `params.layers` | Layers are listed **top first** (the IFC export says so). |
| Roofs | `element_get`: `params.footprint`, `params.base_offset`; `type_get`: `params.layers` | Layers top (outside) first. The roof's shape (hip, gable) is not used. |
| Ceilings | — | The template's ceiling type has no layers; ceiling elements are not used. |
| Materials | `material_get`: `physical.thermal_conductivity` (W/m·K), `physical.density` (kg/m³), `physical.specific_heat` (J/kg·K), `identity.class` | The template's materials all have them except PVC. ConstructCraft refuses layers 0 m thick. |
| Site | `site_get`: `latitude`, `longitude`, `elevation`, `true_north` (degrees counter-clockwise from project north to true north), `utc_offset_used`, `place` | `site` is null when the project has no location (all the samples). |
| Phases, options | `phase_demolished`, `design_option`; `options_list` | The export is the building **at the end of the last phase**: elements with a `phase_demolished` are left out (`phases.ccad` has an old room overlapping the new one). Elements of a design option count only when it is its set's primary option. |

## Geometry

- **GlobalGeometryRules**: `UpperLeftCorner`, `Counterclockwise`, **`Relative`**
  coordinates, with every zone's origin at 0,0,0 and relative north 0, so the
  vertices are the project's coordinates. EnergyPlus ignores the Building's
  North Axis with `World` coordinates (Input Output Reference,
  GlobalGeometryRules: "Relative coordinates make use of both Building and Zone
  North Axis … World coordinates do not use these values"); `Relative` is the
  way to keep the project's coordinates and still turn the building to true north.
- **North axis**: EnergyPlus's Building North Axis is the angle from true north
  to the building's y axis, clockwise. ConstructCraft's `true_north` is the
  angle from project north (+y) to true north, counter-clockwise; so project
  +y lies `true_north` degrees clockwise from true north, and
  **North Axis = `true_north`**. Checked with EnergyPlus: with `true_north` 30,
  a wall facing project +y reports an azimuth of 30° and one facing +x 120°
  (`eplusout.eio`).
- **Zones**: one per room, named `<number> <name>` (or the name alone, or
  `Room <id>`), at most 70 characters so surface and node names stay within
  EnergyPlus's 100; commas and semicolons become `-`, `!` becomes `.`; names
  are unique without regard to case (EnergyPlus's rule) by adding ` 2`, ` 3`.
- **Outline**: the room's boundary, made counter-clockwise, without repeated
  points (closer than 1 cm) and without points within 1 mm of the line through
  their neighbours (EnergyPlus would drop them with a warning).
- **Heights**: floor at the room's level elevation, ceiling at elevation +
  room height. Walls run between the two (not the walls' own heights).
- **Vertex order**: walls from the upper left corner seen from outside,
  counter-clockwise (normal out of the zone); floors clockwise seen from above
  (normal down); ceilings and roofs counter-clockwise (normal up).

## Walls

Each edge of a room's outline is split into pieces; each piece is one
`BuildingSurface:Detailed`.

1. **Walls along an edge**: a straight wall parallel to the edge (within 2°),
   whose centerline lies outside the edge at half the wall's thickness (±5 cm),
   overlapping it by at least 1 cm. An arc wall when the edge's midpoint lies
   half a thickness (±5 cm) from the arc, within its sweep, and the edge runs
   along it. Spline walls are not matched.
2. **Facing rooms**: an edge of another room on the same level that runs the
   other way (within 2°), outside this edge at no more than the thickest wall
   along the two edges + 5 cm (or 5 cm without a wall: a room separation line),
   overlapping by at least 1 cm.
3. **Cuts**: the ends of the walls along the edge and of the facing spans,
   plus the cuts of the facing edge inside the shared span, so both sides of a
   wall between two rooms are cut alike.
4. **Each piece**: the wall overlapping it most gives the construction; the
   facing room, if any, the boundary condition:
   - facing a room: `Surface`, paired with that room's piece over the same
     span; the second of the pair takes the first one's construction reversed.
     Only the height both rooms share is interzone; the rest of the taller
     room's wall is `Adiabatic`. Each side keeps its own face of the wall (the
     pair are parallel, of equal area, opposite normals, a wall's thickness
     apart), so both zones stay closed volumes;
   - else `Outdoors` (`SunExposed`, `WindExposed`).
5. **Wall junctions**: where walls meet, a room's face runs on past the end of
   a wall's line by about a wall's thickness, and boundaries get short notches
   where walls of different thicknesses meet. A piece without a wall no longer
   than the level's thickest wall + 5 cm takes its neighbour's wall; a run of
   such pieces facing no room next to pieces that do, and a short edge with no
   wall and no room across, lie against the junction's solid core and are
   `Adiabatic`.
6. **Construction and layer order**: EnergyPlus lists layers outside → inside.
   A wall type lists them exterior (left of `start → end`) first, so when the
   room is on the wall's right the layers are used as listed, and reversed
   (` (reversed)`) when the room is on its left — walls drawn the "wrong" way
   round still get their finishes on the right side. Layer lists that read the
   same both ways keep the type's name. A piece with no wall takes the
   **default wall** (warning `no_wall_construction`).

## Floors, ceilings and roofs

- **Floor**: `Ground` for rooms on the lowest level that has rooms (with
  `Site:GroundTemperature:BuildingSurface` at 18 °C every month). Higher up,
  the share of the floor over rooms of the level just below decides: half or
  more `Adiabatic`, else `Outdoors` (no sun). Construction: the floor element
  of the room's level whose outline holds a point inside the room, layers
  reversed (bottom outside); else the default floor (warning
  `floor_default_construction`).
- **Ceiling or roof**: the share of the room under rooms of the level just
  above: half or more → `Ceiling`, `Adiabatic`, construction from the floor
  element of that level over the room (layers as listed, top outside), else the
  default floor seen from below. Otherwise → `Roof`, `Outdoors`, construction
  from the lowest roof element above the room whose footprint holds a point
  inside the room, else the floor element of the level above, else the default
  roof (warning `roof_default_construction`).
- Shares between 5 % and 95 % are reported (`partly_covered`, info): v1 does
  not split a floor or ceiling between rooms.

## Doors and windows

- Their span along the host wall is `offset ± width/2`, from the host's
  location line; their height from the wall's base (level elevation + base
  offset) + sill to + height. The span is projected on the room's wall piece
  of that wall that holds the opening's center.
- **Exterior** (the piece is `Outdoors`): a `FenestrationSurface:Detailed`
  (`Window` or `Door`) on the piece's plane, in its vertex order. It must lie
  1 cm inside the piece on every side; an opening that overruns by up to 5 cm
  (a door standing on the floor) is pulled in, more is left out with a warning
  (`opening_not_placed`).
- **Between two rooms** (the piece is interzone, or there is a piece on each
  side): left out in v1 (`interior_opening_skipped`, info).
- **Arc walls**: left out in v1 (`opening_arc_wall`).
- Windows: `WindowMaterial:SimpleGlazingSystem` with the settings' U-factor and
  SHGC (defaults 5.8 W/m²K and 0.82: single clear glass). Doors: 35 mm of
  wood (default door). Glazed doors are exported as opaque doors.

## Materials

One `Material` per material and thickness (`<name> <thickness>mm`), with the
project's conductivity, density and specific heat. A value missing or that
EnergyPlus refuses (conductivity or density ≤ 0, specific heat < 100) takes
the default for the material's class, or for keywords of its name when the
class is `Generic` (warning `material_defaults`, with the elements using it):

| Kind | Keywords (en, pt) | k W/m·K | ρ kg/m³ | c J/kg·K | Roughness |
|---|---|---|---|---|---|
| concrete | concrete, concreto, betão | 1.75 | 2400 | 1000 | MediumRough |
| masonry | brick, tijolo, masonry, alvenaria, block, bloco | 0.70 | 1600 | 920 | Rough |
| mortar | mortar, argamassa, reboco, plaster, render, screed, contrapiso | 1.15 | 1800 | 1000 | MediumRough |
| wood | wood, madeira, timber, plywood, compensado | 0.15 | 600 | 1340 | MediumSmooth |
| gypsum | gypsum, gesso, drywall, plasterboard | 0.35 | 1000 | 840 | Smooth |
| insulation | insulation, isolante, isolamento, EPS, XPS, wool, lã | 0.04 | 30 | 1400 | VeryRough |
| glass | glass, vidro | 1.00 | 2500 | 840 | VerySmooth |
| steel / metal | steel, aço, metal | 50 | 7850 | 490 | Smooth |
| aluminium | aluminium, alumínio | 160 | 2700 | 880 | Smooth |
| stone | stone, pedra, granite, granito, marble, mármore | 2.30 | 2600 | 1000 | Rough |
| ceramic | ceramic, cerâmica, tile, telha, porcelanato, louça | 1.05 | 2000 | 920 | MediumRough |
| plastic | PVC, plastic, plástico | 0.17 | 1390 | 900 | Smooth |
| fabric | fabric, tecido, carpet | 0.06 | 300 | 1300 | VeryRough |
| earth | earth, terra, soil, solo | 1.50 | 1800 | 1000 | Rough |
| generic | anything else | 1.00 | 1500 | 1000 | MediumRough |

Air layers (class `Gas`, or named air, ar, câmara de ar, air gap):
`Material:AirGap` of 0.17 m²K/W; as a construction's outside or inside layer,
where EnergyPlus refuses an air gap, `Material:NoMass` of the same resistance.
Thermal absorptance 0.9, solar and visible absorptance 0.7 for all.

Default constructions (when no element gives one), listed like ConstructCraft
types: wall 20 mm mortar + 110 mm masonry + 20 mm mortar; floor 30 mm mortar
over 120 mm concrete; roof 20 mm ceramic + 100 mm concrete + 20 mm mortar; door
35 mm wood.

## Site and simulation

`Version` 26.2; `SimulationControl` without sizing, running the weather
file's run periods only; `Building` (the project's name, North Axis as above,
terrain from the setting, `FullExterior` solar distribution, 6 to 25 warm-up
days); `Timestep` 6; `RunPeriod` 1 January to 31 December with the weather
file's holidays, daylight saving, rain and snow. `Site:Location` from
`site_get` (name: the place, else the project's name; time zone
`utc_offset_used`); a project without a location gets none and a warning
(`no_site_location`): EnergyPlus does not require it for a weather-file run
and takes the location from the weather file (which it does anyway when both
are given, warning if they differ).

## Loads and HVAC (plugin settings)

| Setting | Default | Object (per zone) |
|---|---|---|
| `occupancy_density` m²/person | 25 | `People`, Area/Person, 120 W/person, schedule *Residential Occupancy* |
| `lighting_power` W/m² | 5 | `Lights`, Watts/Area, *Residential Lighting* |
| `equipment_power` W/m² | 4 | `ElectricEquipment`, Watts/Area, *Residential Equipment* |
| `infiltration_ach` 1/h | 0.5 | `ZoneInfiltration:DesignFlowRate`, AirChanges/Hour, always on |
| `heating_setpoint`, `cooling_setpoint` °C | 20, 25 | `ZoneControl:Thermostat` with one shared `ThermostatSetpoint:DualSetpoint` |
| `window_u` W/m²K, `window_shgc` | 5.8, 0.82 | `WindowMaterial:SimpleGlazingSystem` |
| `terrain` | Suburbs | `Building` |

Each zone has a `ZoneHVAC:IdealLoadsAirSystem` (no limits, written directly,
no HVACTemplate, so no ExpandObjects) with its `ZoneHVAC:EquipmentList`,
`ZoneHVAC:EquipmentConnections` (supply inlet `NodeList`, zone air node,
return node: an ideal loads system needs a return or exhaust node) and
`NodeList`. Schedules are `Schedule:Compact` (every day of the year):

| Hour until | 07 | 09 | 17 | 22 | 24 |
|---|---|---|---|---|---|
| Occupancy | 1.0 | 0.5 | 0.25 | 0.9 | 1.0 |

| Hour until | 06 | 08 | 18 | 23 | 24 |
|---|---|---|---|---|---|
| Lighting | 0.05 | 0.3 | 0.1 | 0.6 | 0.1 |

| Hour until | 07 | 09 | 17 | 23 | 24 |
|---|---|---|---|---|---|
| Equipment | 0.3 | 0.6 | 0.4 | 0.8 | 0.3 |

The export refuses settings that do not make sense (heating setpoint not below
cooling, U-factor above 7, SHGC outside 0–1…); `check` lists them.

## Outputs

`Output:Variable` *Zone Ideal Loads Supply Air Total Heating Energy* and *…
Total Cooling Energy* for every zone, at `RunPeriod` and `Monthly` frequency;
`Output:Table:SummaryReports` `AllSummary`; `OutputControl:Table:Style`
`CommaAndHTML` with `JtoKWH` (tables in kWh: `eplustbl.csv` and
`eplustbl.htm`); `Output:Diagnostics` `DisplayExtraWarnings` (the details of
each warning in `eplusout.err`).

## Simulation results

`energyplus__simulate` builds the same objects as the export and runs the
program the user chose for the `energyplus` tool (`[[tools]]` in
`plugin.toml`; the `tools` permission) twice with `ccad.process.run`, each
time in a new temporary folder:

1. `energyplus --version`: the version, from `Version <major>.<minor>.<patch>`
   in its output. When its major.minor is not the model's (26.2), the
   `Version` object takes the program's major.minor (EnergyPlus only warns
   about a different version, but objects may have changed); a version other
   than the tested 26.2 adds a note to the result. A failure here (no
   `tools` permission, no program chosen, a program that cannot start) fails
   the command with how to choose the program.
2. `energyplus -w in.epw -r in.idf`, with the IDF written as `in.idf` and the
   weather file copied as `in.epw`, reading back `eplusout.err`,
   `eplusout.csv`, `eplustbl.csv` and `eplustbl.htm` (timeout one hour).

**Why `-r` and `eplusout.csv`.** `-r` runs ReadVarsESO after the simulation;
EnergyPlus finds it in the `PostProcess` folder next to `energyplus.exe`, not
in the working folder, so it works from the temporary run folder (checked
with the portable 26.2.0 archive: `eplusout.csv` is written; ReadVarsESO's
"Requested ESO file=eplusout.mtr does not exist" in the output is about the
meters file, which this model does not ask for, and is harmless). The CSV
holds exactly the model's `Output:Variable` objects, so no output is added
for the simulation and the exported IDF stays the one that runs.
EnergyPlus's own CSV writer (`OutputControl:Files`) and reading
`eplusout.eso` were not needed.

**Errors** (`eplusout.err`). Lines `** Warning **`, `** Severe  **` and
`**  Fatal  **` are counted; the final line (`EnergyPlus Completed
Successfully-- N Warning; M Severe Errors`, or `EnergyPlus Terminated--…`)
gives the counts when it has more (messages EnergyPlus only summarizes). A
fatal error or a non-zero exit code fails the command with the first three
severe or fatal messages and their `~~~` continuation lines, so nothing is
stored (the command's one undo step is rolled back and the report is not
written). No `eplusout.err` (EnergyPlus did not start) fails with the end of
its output. Severe errors without a fatal one do not fail the command: their
count is stored (`severe`).

**Energy** (`eplusout.csv`). Each column header is
`<KEY>:<variable> [J](<frequency>)`; the columns of *Zone Ideal Loads Supply
Air Total Heating Energy* and *… Cooling Energy* at `RunPeriod` and
`Monthly` are read. A zone's key is its ideal loads system's name,
`<zone> Ideal Loads`, in upper case: EnergyPlus upper-cases ASCII letters
only (`2 Área de serviço` becomes `2 ÁREA DE SERVIçO`), and the plugin does
the same to match. The year is the `RunPeriod` value (ReadVarsESO writes it
on the last month's row); the months are the rows named `January` …
`December`. J → kWh: ÷ 3.6 × 10⁶. Heating and cooling are the energy the
ideal loads system supplies to the zone (total: cooling includes the latent
part removed at the system's 0.7 sensible heat ratio).

**Peaks** (`eplustbl.csv`). The model has no sizing periods, so the HVAC
Sizing Summary is empty (and the Zone Component Load Summary, which needs
them too, is not written); the peaks come from the **Sensible Heat Gain Summary** (part of `AllSummary`,
always written): the column *HVAC Zone Eq & Other Sensible Air Heating [W]*
of the table *Peak Heating Sensible Heat Gain Components*, and *… Cooling
[W]* of *Peak Cooling Sensible Heat Gain Components* (negative there, stored
positive), the row of each zone (upper case). They are sensible loads at the
zone time step, each zone at its own peak time. A missing table leaves the
peaks out with a note.

**What is kept** (`ccad.data`, in the project file): on each zone's room,
`zone`, `area_m2` (the zone's floor area), `heating_kwh`, `cooling_kwh`,
`heating_kwh_m2`, `cooling_kwh_m2`, `monthly.heating` and `monthly.cooling`
(12 values, kWh), `peak_heating_w`, `peak_cooling_w`; on the project,
`weather` (the file's name), `energyplus` (the version), `warnings`,
`severe`, `rooms`, `total_heating_kwh`, `total_cooling_kwh`, `area_m2` and
`stale = false`. kWh and m² are rounded to 0.01, W to 0.1; the totals are
the sums of the rooms' rounded values. Results on rooms that are no longer
zones are removed. With `report`, `eplustbl.htm` is written to that file
when the command succeeds.

**Staleness.** A `model_changed` handler sets `stale = true` on the
project's results when a command changed elements (added, modified or
removed) or something else (`other`: types, levels, settings, other plugins'
data…), unless the command is one of this plugin's (`energyplus__…`) or
`undo`/`redo` (undo brings the plugin's data back with the model). Its write
joins that command's undo step. `energyplus__results` returns the stored
results with the flag; `energyplus__clear_results` removes them all.

## Version 1 approximations

- Floors and ceilings between storeys are **adiabatic** (no heat flows between
  floors); a floor or ceiling over or under rooms only in part is wholly
  adiabatic or wholly exposed by the larger share.
- Walls between rooms on **different levels** (split levels, double heights
  beside a storey) are not matched: the band a room shares with a room of its
  own level is interzone, the rest adiabatic.
- Doors and windows **between rooms** are left out (the wall is solid), as are
  those in arc and spline walls.
- Glazed doors are opaque doors; window frames, reveals, shading devices and
  the roof's slope (an attic) are not modelled; the roof sits on the room's
  ceiling height.
- Ground contact uses a constant 18 °C.
- Curtain walls bounding a room are exported as the default opaque wall.
- One construction per wall piece: where two wall types meet along a face the
  cut follows the walls' lines.

## Warnings

Each warning has a `code`, a `severity` (`warning`: something to fix or
check; `info`: a v1 limitation), a `message` and the `elements` concerned
(material warnings also name the `material`).

| Code | Severity | When |
|---|---|---|
| `no_rooms` | warning | the project has no rooms |
| `room_no_height`, `room_no_boundary` | warning | a room is left out |
| `rooms_overlap` | warning | two rooms of a level overlap |
| `no_site_location` | warning | the project has no site location |
| `material_defaults`, `material_missing` | warning | default thermal properties were used |
| `no_wall_construction` | warning | wall pieces with no wall along them |
| `wall_no_layers`, `curtain_wall` | warning | a wall gives no construction |
| `floor_default_construction`, `roof_default_construction` | warning | no floor or roof element for a room |
| `opening_not_placed`, `opening_no_wall`, `opening_size_unknown`, `opening_arc_wall` | warning | a door or window is left out |
| `interzone_unmatched`, `interzone_mismatch` | warning | the two sides of a wall between rooms do not match |
| `interior_opening_skipped` | info | doors and windows between rooms |
| `interior_wall_outdoors` | info | an interior wall with no room on its other side is exported as outside |
| `partly_covered` | info | a floor or ceiling only partly over or under rooms |
| `settings` | warning | (`check` only) a setting the export refuses |

## Validation (version 0.1.0)

`tools/validate.ps1` with EnergyPlus 26.2.0 and the Golden, Colorado TMY3
weather file: `examples/casa_simples.ccad`, `examples/showcase.ccad` (arc
wall, five rooms), the fixture `crates/cc_ifc/tests/fixtures/phases.ccad`
(the only fixture with rooms; a demolished room overlaps the new one), copies
of the fixtures `features`, `spline_walls`, `structure` and `mep` with rooms
added in every enclosed region, a 60-room two-storey grid and the synthetic
`tests/models/two_storey.lua` all run with 0 severe and 0 fatal errors and no
geometry warnings, and every zone's floor area is within 0.03 % of its
room's. The only EnergyPlus warning seen is the weather file's location
replacing a different `Site:Location`.

## Validation (version 0.2.0)

`energyplus__simulate` with EnergyPlus 26.2.0 (portable archive) and the
Golden, Colorado TMY3 weather file on `examples/casa_simples.ccad` (2 zones,
50.89 m², 4 windows, 1 door; no site location): 0 warnings, 0 severe errors,
in about 4 s. Heating 13 635 kWh/year (268 kWh/m²), cooling 591 kWh/year
(11.6 kWh/m²); peaks 4.9 and 4.2 kW heating, 1.4 and 1.1 kW cooling. The
annual heating equals the Sensible Heat Gain Summary's *HVAC Zone Eq & Other
Sensible Air Heating* (7 413.9 and 6 220.9 kWh). The magnitude fits an
uninsulated single-storey house (masonry walls, concrete roof, single
glazing, 0.5 air changes per hour, 20 °C day and night) in a cold, dry and
sunny climate; cooling stays small with Golden's cool nights and a 25 °C
setpoint.
