# EnergyPlus para o ConstructCraft

[English](README.md)

Um plugin do [ConstructCraft](https://github.com/francisreboucas/constructcraft)
(API de plugins 2) que exporta a edificação como modelo energético do
[EnergyPlus](https://energyplus.net) 26.2 (IDF), pronto para simular com um
arquivo climático:

- uma **zona térmica por ambiente**, com suas paredes, piso e forro ou
  cobertura, a partir do contorno e da altura dos ambientes;
- **paredes entre ambientes** como superfícies entre zonas pareadas, as demais
  externas; pisos do nível mais baixo em contato com o solo; composições a
  partir das camadas dos tipos de parede, piso e telhado e das propriedades
  térmicas dos materiais;
- **janelas e portas** nas paredes externas;
- **pessoas, iluminação, equipamentos e infiltração**, termostato de
  aquecimento e resfriamento e um sistema de cargas ideais por zona;
- saídas anuais de aquecimento e resfriamento (mensais e do ano) e as tabelas
  de resumo em CSV e HTML.

## Comandos

| Comando | Faz |
|---|---|
| `energyplus__export_idf path=<arquivo.idf>` | Grava o modelo. No aplicativo: *Modelo EnergyPlus (.idf)* no grupo *Exportar* da guia *Arquivo*, ou o botão *Exportar IDF*. Devolve o número de zonas, superfícies, janelas e portas, e os avisos. |
| `energyplus__check` | Lista o que a exportação deixaria de fora ou estimaria, com os elementos a corrigir: ambientes sem contorno ou altura, ambientes sobrepostos, materiais sem propriedades térmicas, portas e janelas que não cabem, falta da localização do terreno… |

```sh
ccad --plugins . -p casa.ccad run energyplus__check
ccad --plugins . -p casa.ccad run energyplus__export_idf path=casa.idf
energyplus -w BRA_SP_Sao.Paulo.epw -d saida -r casa.idf
```

Defina a localização do terreno do projeto (*Gerenciar → Projeto → Localização
do terreno*, ou `site_set`) para que a edificação fique orientada
corretamente; sem ela, o EnergyPlus usa a localização do arquivo climático.

## Configurações

| Configuração | Padrão |
|---|---|
| Área por pessoa | 25 m² |
| Potência de iluminação | 5 W/m² |
| Potência de equipamentos | 4 W/m² |
| Infiltração | 0,5 troca de ar por hora |
| Temperaturas de aquecimento e resfriamento | 20 °C e 25 °C |
| Transmitância e fator solar das janelas | 5,8 W/m²K e 0,82 (vidro simples incolor) |
| Entorno | Subúrbio (ou campo aberto, centro urbano) |

```sh
ccad plugins settings <pasta de plugins> energyplus heating_setpoint=18 window_u=2.8
```

## Limitações (versão 0.1)

- Pisos e forros entre pavimentos são adiabáticos; um piso ou forro só em
  parte sobre ou sob ambientes é tratado inteiro como um ou outro.
- Portas e janelas entre dois ambientes ficam de fora, assim como as de
  paredes em arco.
- Portas envidraçadas são exportadas como portas opacas; caixilhos,
  sombreamentos e áticos não são modelados; o solo fica a 18 °C constantes.
- Paredes entre ambientes de níveis diferentes não são pareadas.

[docs/mapping.md](docs/mapping.md) (em inglês) descreve o mapeamento por
completo: o que é lido, as regras de geometria, os valores padrão dos
materiais, os avisos e as aproximações.

## Desenvolvimento

- `main.lua` registra os comandos; `lib/` guarda os módulos: `model.lua` lê o
  projeto, `building.lua` monta os objetos do EnergyPlus, `geom.lua` a
  geometria, `idf.lua` grava o arquivo, `materials.lua` e `expr.lua`.
- `ccad plugins test .` executa `tests/*_test.lua`; os testes unitários dos
  módulos puros ficam em `lib/selftest.lua` e rodam pelo comando
  `energyplus__self_test` (os scripts de teste não carregam os módulos do
  plugin).
- `tools/validate.ps1` exporta projetos, simula-os no EnergyPlus e confere os
  resultados (nenhum erro grave ou fatal, áreas das zonas a até 2 % das dos
  ambientes); `tests/models/two_storey.lua` monta uma casa de teste de dois
  pavimentos.

```powershell
powershell -ExecutionPolicy Bypass -File tools\validate.ps1 -Ccad <ccad.exe> `
  -EnergyPlus <pasta do EnergyPlus> -Epw <clima.epw> -Out <pasta de saída> -TwoStorey casa.ccad
```

## Licença

GPL-3.0-or-later (veja [LICENSE](LICENSE)).
