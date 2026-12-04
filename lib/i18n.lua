-- The text of what the plugin draws and writes for people to read (the
-- report and the heat map's legend), in the languages of the `language`
-- setting, and numbers written the way each language writes them. The
-- plugin cannot read the application's language, hence the setting.
local i18n = {}

i18n.LANGUAGES = { "en", "pt-BR" }

local T = {}

T.en = {
  decimal = ".", thousands = ",",
  months = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" },

  title = "Energy performance",
  generated = "Report of the EnergyPlus plugin for ConstructCraft",
  weather = "Weather file", energyplus = "EnergyPlus", rooms = "Rooms", area = "Floor area",
  stale_short = "out of date: simulate again",
  stale = "The model changed after this simulation: these results no longer match it. Run Simulate again.",
  no_results = "There are no simulation results yet. Fix what the list below asks for, then click Simulate and choose a weather file (.epw) for the site.",
  severe = "EnergyPlus reported %d severe error(s) and %d warning(s) during the simulation.",
  ep_warnings = "EnergyPlus reported %d warning(s) during the simulation (normal for most models).",

  heating = "Heating", cooling = "Cooling", total = "Heating + cooling",
  per_year = "kWh per year", per_m2 = "%s kWh/m² per year",
  card_area = "m² of conditioned floor",

  monthly_title = "Month by month",
  monthly_text = "Energy the heating and cooling must deliver each month, all rooms together (kWh).",

  plans_title = "Where the energy goes",
  plans_text = "Each room colored by its heating and cooling per m² of floor in a year: the darker, the more energy it needs.",
  legend = { total = "Heating + cooling, kWh/m² per year", heating = "Heating, kWh/m² per year", cooling = "Cooling, kWh/m² per year" },
  no_result = "no result",

  rooms_title = "Rooms compared",
  rooms_text = "Heating and cooling per m² of floor in a year, highest first. The table gives the totals and peak loads (the largest power the equipment must deliver at any moment).",
  col_room = "Room", col_area = "Area (m²)", col_heating = "Heating (kWh)", col_cooling = "Cooling (kWh)",
  col_heating_m2 = "Heating (kWh/m²)", col_cooling_m2 = "Cooling (kWh/m²)",
  col_peak_heating = "Peak heating (kW)", col_peak_cooling = "Peak cooling (kW)", col_total = "Total",

  check_title = "What to check in the model",
  check_ok = "Nothing to fix: the model has everything the export needs.",
  check_text = "What the export to EnergyPlus left out or had to guess. Items marked “Fix” change the results; “Note” items are only for your information.",
  fix = "Fix", note = "Note", elements = "Elements", how = "What to do", detail = "Detail",
  and_more = "and %d more",

  assumptions_title = "Assumptions of the simulation",
  assumptions_text = "Values from the plugin's settings (Manage → Plugins → EnergyPlus) used for every room.",
  settings = {
    heating_setpoint = { "Heats below", "°C" }, cooling_setpoint = { "Cools above", "°C" },
    occupancy_density = { "Floor area per person", "m²" }, lighting_power = { "Lighting", "W/m²" },
    equipment_power = { "Equipment", "W/m²" }, infiltration_ach = { "Air infiltration", "air changes/h" },
    window_u = { "Window U-value", "W/m²K" }, window_shgc = { "Window solar heat gain", "" },
  },

  about_title = "How to read this report",
  about = {
    "The values are the heat the heating must add and the heat the cooling must remove to keep each room between the two temperatures above, all year, with the site's weather. They are not the electricity bill: the equipment's efficiency is not counted.",
    "kWh/m² per year divides a room's energy by its floor area, so rooms of different sizes can be compared.",
    "Walls, floors, roofs and windows come from the model; people, lighting and equipment from the settings above.",
  },

  warnings = {
    settings = { "A setting does not make sense", "Correct it in Manage → Plugins → EnergyPlus." },
    room_no_height = { "A room has no height", "Give the room a height (or an upper limit) in its properties; until then it is left out." },
    room_no_boundary = { "A room is not enclosed", "Close the walls around the room, or redraw it, so it gets a boundary; until then it is left out." },
    no_rooms = { "The project has no rooms", "Place rooms with the Room tool: each room becomes a thermal zone." },
    rooms_overlap = { "Rooms overlap", "Two rooms cover the same space; adjust their boundaries so each part of the floor belongs to one room." },
    curtain_wall = { "A curtain wall is treated as a solid wall", "Its glass is not simulated; the default opaque wall is used." },
    wall_no_layers = { "A wall type has no layers", "Give the wall type its layers (material and thickness) so its insulation counts." },
    no_wall_construction = { "Part of a room has no wall", "Some sides of the room have no wall along them; draw the walls, or the default wall is assumed." },
    interior_wall_outdoors = { "An interior wall faces the outside", "There is no room on its other side, so it is treated as an outside wall. Add the missing room if there is one." },
    interzone_mismatch = { "A wall between two rooms does not line up", "The two sides of the wall have different lengths; check the rooms' boundaries along it." },
    interzone_unmatched = { "A wall between rooms has no room behind it", "That piece of wall is treated as if no heat crosses it; check the neighboring room's boundary." },
    partly_covered = { "A floor or ceiling is only partly covered", "Only part of it lies over or under another room; the whole surface is treated alike." },
    floor_default_construction = { "A room has no floor element", "Place a floor under the room so its real layers are used; meanwhile a default floor is assumed." },
    roof_default_construction = { "A room has no roof or floor above", "Place a roof or floor over the room so its real layers are used; meanwhile a default roof is assumed." },
    opening_no_wall = { "A door or window has no wall to sit in", "Its wall is missing, demolished or curved as a spline; the opening is left out." },
    opening_arc_wall = { "A door or window is in a curved wall", "Openings in arc walls are not exported yet; it is left out." },
    opening_size_unknown = { "A door or window has no size", "Give its type a width and height; until then it is left out." },
    opening_not_placed = { "A door or window does not fit", "It lies outside its wall where the room is; check its position and size." },
    interior_opening_skipped = { "Doors and windows between rooms are left out", "The wall between the rooms is simulated as solid." },
    no_site_location = { "The site has no location", "Set the project's location (Massing & Site → Site → Site Location) so the sun's position matches the weather file; meanwhile the weather file's is used." },
    material_missing = { "A material is missing", "A layer names a material that is not in the project; typical values are assumed." },
    material_defaults = { "A material lacks thermal properties", "Fill in its conductivity, density and specific heat in Manage → Standards → Materials; meanwhile typical values are assumed." },
  },
  other_warning = { "Other", "See the detail." },
  categories = { wall = "Wall", door = "Door", window = "Window", room = "Room", floor = "Floor", roof = "Roof", ceiling = "Ceiling" },
}

T["pt-BR"] = {
  decimal = ",", thousands = ".",
  months = { "jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez" },

  title = "Desempenho energético",
  generated = "Relatório do plugin EnergyPlus para o ConstructCraft",
  weather = "Arquivo climático", energyplus = "EnergyPlus", rooms = "Ambientes", area = "Área de piso",
  stale_short = "desatualizado: simule de novo",
  stale = "O modelo mudou depois desta simulação: estes resultados já não correspondem a ele. Clique em Simular de novo.",
  no_results = "Ainda não há resultados de simulação. Corrija o que a lista abaixo pede, depois clique em Simular e escolha um arquivo climático (.epw) do local.",
  severe = "O EnergyPlus informou %d erro(s) grave(s) e %d aviso(s) na simulação.",
  ep_warnings = "O EnergyPlus informou %d aviso(s) na simulação (normal na maioria dos modelos).",

  heating = "Aquecimento", cooling = "Resfriamento", total = "Aquecimento + resfriamento",
  per_year = "kWh por ano", per_m2 = "%s kWh/m² por ano",
  card_area = "m² de piso climatizado",

  monthly_title = "Mês a mês",
  monthly_text = "Energia que o aquecimento e o resfriamento precisam entregar a cada mês, todos os ambientes juntos (kWh).",

  plans_title = "Onde a energia vai",
  plans_text = "Cada ambiente colorido pelo seu aquecimento e resfriamento por m² de piso num ano: quanto mais escuro, mais energia ele precisa.",
  legend = { total = "Aquecimento + resfriamento, kWh/m² por ano", heating = "Aquecimento, kWh/m² por ano", cooling = "Resfriamento, kWh/m² por ano" },
  no_result = "sem resultado",

  rooms_title = "Ambientes comparados",
  rooms_text = "Aquecimento e resfriamento por m² de piso num ano, do maior ao menor. A tabela dá os totais e as cargas de pico (a maior potência que o equipamento precisa entregar num instante).",
  col_room = "Ambiente", col_area = "Área (m²)", col_heating = "Aquecimento (kWh)", col_cooling = "Resfriamento (kWh)",
  col_heating_m2 = "Aquecimento (kWh/m²)", col_cooling_m2 = "Resfriamento (kWh/m²)",
  col_peak_heating = "Pico de aquecimento (kW)", col_peak_cooling = "Pico de resfriamento (kW)", col_total = "Total",

  check_title = "O que verificar no modelo",
  check_ok = "Nada a corrigir: o modelo tem tudo o que a exportação precisa.",
  check_text = "O que a exportação para o EnergyPlus deixou de fora ou precisou estimar. Itens marcados “Corrigir” mudam os resultados; os marcados “Nota” são só para informação.",
  fix = "Corrigir", note = "Nota", elements = "Elementos", how = "O que fazer", detail = "Detalhe",
  and_more = "e mais %d",

  assumptions_title = "Premissas da simulação",
  assumptions_text = "Valores das configurações do plugin (Gerenciar → Plugins → EnergyPlus) usados em todos os ambientes.",
  settings = {
    heating_setpoint = { "Aquece abaixo de", "°C" }, cooling_setpoint = { "Resfria acima de", "°C" },
    occupancy_density = { "Área de piso por pessoa", "m²" }, lighting_power = { "Iluminação", "W/m²" },
    equipment_power = { "Equipamentos", "W/m²" }, infiltration_ach = { "Infiltração de ar", "trocas/h" },
    window_u = { "Transmitância das janelas", "W/m²K" }, window_shgc = { "Fator solar das janelas", "" },
  },

  about_title = "Como ler este relatório",
  about = {
    "Os valores são o calor que o aquecimento precisa fornecer e o que o resfriamento precisa retirar para manter cada ambiente entre as duas temperaturas acima, o ano todo, com o clima do local. Não são a conta de luz: a eficiência dos equipamentos não entra no cálculo.",
    "kWh/m² por ano divide a energia de um ambiente pela sua área de piso, para comparar ambientes de tamanhos diferentes.",
    "Paredes, pisos, coberturas e janelas vêm do modelo; pessoas, iluminação e equipamentos, das configurações acima.",
  },

  warnings = {
    settings = { "Uma configuração não faz sentido", "Corrija-a em Gerenciar → Plugins → EnergyPlus." },
    room_no_height = { "Um ambiente não tem altura", "Dê uma altura (ou limite superior) ao ambiente nas suas propriedades; até lá ele fica de fora." },
    room_no_boundary = { "Um ambiente não está fechado", "Feche as paredes em volta do ambiente, ou redesenhe-o, para que tenha contorno; até lá ele fica de fora." },
    no_rooms = { "O projeto não tem ambientes", "Coloque ambientes com a ferramenta Ambiente: cada ambiente vira uma zona térmica." },
    rooms_overlap = { "Ambientes sobrepostos", "Dois ambientes ocupam o mesmo espaço; ajuste os contornos para que cada parte do piso pertença a um só ambiente." },
    curtain_wall = { "Uma parede-cortina é tratada como parede maciça", "O vidro dela não é simulado; usa-se a parede opaca padrão." },
    wall_no_layers = { "Um tipo de parede não tem camadas", "Dê ao tipo de parede as suas camadas (material e espessura) para que o isolamento conte." },
    no_wall_construction = { "Parte de um ambiente não tem parede", "Alguns lados do ambiente não têm parede; desenhe as paredes, ou a parede padrão é suposta." },
    interior_wall_outdoors = { "Uma parede interna dá para fora", "Não há ambiente do outro lado, então ela é tratada como parede externa. Acrescente o ambiente que falta, se houver." },
    interzone_mismatch = { "Uma parede entre dois ambientes não coincide", "Os dois lados da parede têm comprimentos diferentes; confira os contornos dos ambientes ao longo dela." },
    interzone_unmatched = { "Uma parede entre ambientes não tem ambiente atrás", "Esse trecho é tratado como se o calor não o atravessasse; confira o contorno do ambiente vizinho." },
    partly_covered = { "Um piso ou forro está só parcialmente coberto", "Só parte dele fica sobre ou sob outro ambiente; a superfície inteira é tratada igual." },
    floor_default_construction = { "Um ambiente não tem piso", "Coloque um piso sob o ambiente para usar as camadas reais; enquanto isso, um piso padrão é suposto." },
    roof_default_construction = { "Um ambiente não tem cobertura nem piso acima", "Coloque uma cobertura ou piso sobre o ambiente para usar as camadas reais; enquanto isso, uma cobertura padrão é suposta." },
    opening_no_wall = { "Uma porta ou janela não tem parede", "A parede dela falta, foi demolida ou é curva livre (spline); a abertura fica de fora." },
    opening_arc_wall = { "Uma porta ou janela está numa parede curva", "Aberturas em paredes em arco ainda não são exportadas; ela fica de fora." },
    opening_size_unknown = { "Uma porta ou janela não tem tamanho", "Dê largura e altura ao seu tipo; até lá ela fica de fora." },
    opening_not_placed = { "Uma porta ou janela não cabe", "Ela fica fora da sua parede onde está o ambiente; confira a posição e o tamanho." },
    interior_opening_skipped = { "Portas e janelas entre ambientes ficam de fora", "A parede entre os ambientes é simulada como maciça." },
    no_site_location = { "O terreno não tem localização", "Defina a localização do projeto (Massa e Terreno → Terreno → Localização do terreno) para que a posição do sol bata com o arquivo climático; enquanto isso, usa-se a do arquivo climático." },
    material_missing = { "Falta um material", "Uma camada cita um material que não está no projeto; valores típicos são supostos." },
    material_defaults = { "Um material não tem propriedades térmicas", "Preencha condutividade, densidade e calor específico em Gerenciar → Padrões → Materiais; enquanto isso, valores típicos são supostos." },
  },
  other_warning = { "Outro", "Veja o detalhe." },
  categories = { wall = "Parede", door = "Porta", window = "Janela", room = "Ambiente", floor = "Piso", roof = "Cobertura", ceiling = "Forro" },
}

function i18n.valid(lang) return T[lang] ~= nil end

-- The texts of `lang` (English when it is not one of LANGUAGES).
function i18n.texts(lang) return T[lang] or T.en end

-- `x` with `decimals` decimals, grouped in thousands, as `lang` writes it.
function i18n.number(x, decimals, lang)
  local t = i18n.texts(lang)
  decimals = decimals or 0
  if x == nil then return "–" end
  local s = string.format("%." .. decimals .. "f", x)
  if s:match("^%-0[%.]?0*$") then s = s:sub(2) end
  local sign, int, frac = s:match("^(%-?)(%d+)%.?(%d*)$")
  int = int:reverse():gsub("(%d%d%d)", "%1" .. t.thousands):reverse()
  if int:sub(1, #t.thousands) == t.thousands then int = int:sub(#t.thousands + 1) end
  if frac ~= "" then return sign .. int .. t.decimal .. frac end
  return sign .. int
end

return i18n
