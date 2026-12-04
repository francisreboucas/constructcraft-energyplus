# EnergyPlus para o ConstructCraft

[English](README.md)

Um plugin do [ConstructCraft](https://github.com/francisreboucas/constructcraft)
(API de plugins 2) que exporta a edificação como modelo energético do
[EnergyPlus](https://energyplus.net) 26.2 (IDF), simula-o com o EnergyPlus e
traz de volta para cada ambiente seu aquecimento e resfriamento:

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
  de resumo em CSV e HTML;
- **Simular** executa o EnergyPlus sobre o modelo com um arquivo climático e
  guarda no projeto a energia anual e mensal de aquecimento e resfriamento e
  as cargas de pico de cada ambiente.

## Requisitos

- ConstructCraft com a API de plugins 2.
- Para simular: o [EnergyPlus](https://energyplus.net) instalado (testado com
  a 26.2; o instalador ou o arquivo portátil). Exportar o IDF não precisa
  dele.
- O plugin pede a permissão **tools** (executar programas externos):
  marque *Permitir que execute programas externos* em *Gerenciar →
  Plugins*. Depois escolha o programa em *Gerenciar → Plugins → EnergyPlus →
  Programas externos* (*Procurar…* até o `energyplus.exe` na pasta do
  EnergyPlus, ou *Usar …* quando ele está no `PATH`). Na linha de comando,
  informe-o para uma execução ou guarde-o:

```sh
ccad --plugins <pasta de plugins> --tool energyplus.energyplus=<pasta do EnergyPlus>/energyplus.exe run energyplus__simulate weather=<arquivo.epw>
ccad plugins tools <pasta de plugins> energyplus energyplus=<pasta do EnergyPlus>/energyplus.exe --test
```

Arquivos climáticos: a pasta `WeatherData` do EnergyPlus traz alguns;
[climate.onebuilding.org](https://climate.onebuilding.org) tem arquivos de
quase todo o mundo, inclusive do Brasil.

## Comandos

| Comando | Faz |
|---|---|
| `energyplus__export_idf path=<arquivo.idf>` | Grava o modelo. No aplicativo: *Modelo EnergyPlus (.idf)* no grupo *Exportar* da guia *Arquivo*, ou o botão *Exportar IDF*. Devolve o número de zonas, superfícies, janelas e portas, e os avisos. |
| `energyplus__check` | Lista o que a exportação deixaria de fora ou estimaria, com os elementos a corrigir: ambientes sem contorno ou altura, ambientes sobrepostos, materiais sem propriedades térmicas, portas e janelas que não cabem, falta da localização do terreno… |
| `energyplus__simulate weather=<arquivo.epw> [report=<arquivo.htm>]` | Exporta o modelo, executa o EnergyPlus com o arquivo climático (numa pasta temporária) e guarda os resultados nos ambientes e no projeto; com `report`, salva ali o relatório resumido em HTML do EnergyPlus. Devolve os totais, uma linha por ambiente (nome, área, kWh e kWh/m² de aquecimento e resfriamento, cargas de pico) e o número de avisos do EnergyPlus. Quando o EnergyPlus falha (um erro fatal, ou ele termina com erro) o comando falha com as primeiras mensagens de erro do EnergyPlus e não altera nada. O botão *Simular*. |
| `energyplus__results` | Os resultados guardados: totais, uma linha por ambiente e `stale` (desatualizados) quando o modelo mudou depois da simulação. O botão *Resultados*. |
| `energyplus__report path=<arquivo.html>` | Salva um relatório dos resultados guardados como página web para abrir no navegador (veja abaixo). O botão *Relatório*. |
| `energyplus__heatmap view=<planta> [metric=total\|heating\|cooling]` | Colore os ambientes de uma planta pelos seus kWh/m² por ano e põe uma legenda ao lado. O botão *Mapa de calor*. |
| `energyplus__heatmap_clear [view=<vista>]` | Remove o mapa de calor de uma vista, ou de todas. |
| `energyplus__clear_results` | Remove os resultados guardados e os mapas de calor. |

```sh
ccad --plugins . -p casa.ccad run energyplus__check
ccad --plugins . -p casa.ccad run energyplus__export_idf path=casa.idf
energyplus -w BRA_SP_Sao.Paulo.epw -d saida -r casa.idf
ccad --plugins . --tool energyplus.energyplus=<caminho>/energyplus.exe -p casa.ccad --save \
  run energyplus__simulate weather=BRA_SP_Sao.Paulo.epw report=casa.htm
ccad --plugins . -p casa.ccad run energyplus__results
```

### Vendo os resultados

Para quem não lê JSON:

- **Relatório** grava uma página HTML autocontida (sem scripts, nada ao
  lado, boa para imprimir): cartões com o aquecimento e o resfriamento do
  ano (kWh e kWh/m²), um gráfico mês a mês, a planta de cada pavimento com
  os ambientes coloridos pelo aquecimento + resfriamento por m² (todos os
  pavimentos na mesma escala e na mesma escala de cores), os ambientes
  comparados em barras e numa tabela com as cargas de pico, o que o
  *Verificar* encontrou explicado em palavras simples com o que fazer e os
  elementos envolvidos, as premissas (as configurações usadas na simulação)
  e como ler os números. Antes de simular, traz só o que corrigir. Uma faixa
  avisa quando os resultados estão desatualizados.
- **Mapa de calor** desenha, numa planta, uma região preenchida sólida sobre
  cada ambiente com resultados (tipos de região `EnergyPlus <métrica> <n>`,
  30 % transparentes para as paredes e as etiquetas aparecerem) e uma
  legenda de notas de texto (tipo de texto `EnergyPlus legend`) à direita
  dos ambientes, no tamanho da escala da vista. As cinco classes são passos
  iguais do menor ao maior valor do projeto inteiro, então uma cor significa
  o mesmo em todos os pavimentos e no relatório. Desenhá-lo de novo numa
  vista o substitui; o plugin acha os seus elementos por esses tipos.

Os dois escrevem no idioma da configuração *Idioma do relatório* (inglês ou
português do Brasil): plugins não conseguem ler o idioma do aplicativo.

### O que fica guardado

Simular guarda, no projeto (os dados do plugin `energyplus`, salvos no
arquivo `.ccad`), em cada ambiente que virou zona:

| Campo | |
|---|---|
| `zone` | o nome da zona (`<número> <nome>`) |
| `area_m2` | a área de piso da zona |
| `heating_kwh`, `cooling_kwh` | a energia de aquecimento e resfriamento do ano do seu sistema de cargas ideais |
| `heating_kwh_m2`, `cooling_kwh_m2` | o mesmo por m² de piso |
| `monthly.heating`, `monthly.cooling` | 12 valores cada, kWh, a partir de janeiro |
| `peak_heating_w`, `peak_cooling_w` | a maior carga sensível de aquecimento e de resfriamento do ano, W |

e no projeto: `weather` (o nome do arquivo), `energyplus` (a versão
executada), `warnings` e `severe` (os números de mensagens do EnergyPlus),
`rooms`, `total_heating_kwh`, `total_cooling_kwh`, `area_m2` e `stale`.
Ambientes que deixaram de ser zonas perdem seus resultados na simulação
seguinte. Uma alteração do modelo depois da simulação (por qualquer coisa que
não os comandos deste plugin) marca os resultados como `stale`. Os
resultados fazem parte do histórico de desfazer do projeto: desfazer
*Simular* os remove.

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
| Idioma do relatório | Inglês (ou português do Brasil): o relatório e a legenda do mapa de calor |

```sh
ccad plugins settings <pasta de plugins> energyplus heating_setpoint=18 window_u=2.8
```

## Limitações (versão 0.3)

- Pisos e forros entre pavimentos são adiabáticos; um piso ou forro só em
  parte sobre ou sob ambientes é tratado inteiro como um ou outro.
- Portas e janelas entre dois ambientes ficam de fora, assim como as de
  paredes em arco.
- Portas envidraçadas são exportadas como portas opacas; caixilhos,
  sombreamentos e áticos não são modelados; o solo fica a 18 °C constantes.
- Paredes entre ambientes de níveis diferentes não são pareadas.
- Os resultados da simulação são os de sistemas de **cargas ideais** (a
  energia de que as zonas precisam, não o consumo de um sistema real) com as
  cargas internas, horários e temperaturas do plugin; o resfriamento inclui a
  parcela latente; as cargas de pico são só sensíveis, e o pico de cada
  ambiente é o seu (não coincidente).
- Só o EnergyPlus 26.2 foi testado. Com outra versão, a `Version` do modelo
  passa a ser a do programa e uma nota é devolvida: objetos que mudaram entre
  versões podem falhar.
- Enquanto o EnergyPlus executa, o projeto não pode ser editado (no
  aplicativo, uma janela com *Cancelar*); a execução é interrompida depois de
  uma hora.
- Os resultados não aparecem em tabelas nem em etiquetas: leia-os com
  *Resultados* ou `plugin_data_get`.

[docs/mapping.md](docs/mapping.md) (em inglês) descreve o mapeamento por
completo: o que é lido, as regras de geometria, os valores padrão dos
materiais, os avisos, as aproximações e como as saídas da simulação são
lidas.

## Desenvolvimento

- `main.lua` registra os comandos; `lib/` guarda os módulos: `model.lua` lê o
  projeto, `building.lua` monta os objetos do EnergyPlus, `geom.lua` a
  geometria, `idf.lua` grava o arquivo, `results.lua` lê as saídas do
  EnergyPlus, `materials.lua` e `expr.lua`.
- `ccad plugins test . --tool energyplus.energyplus=<caminho>/energyplus.exe`
  executa `tests/*_test.lua`. Sem `--tool`, os testes de simulação passam sem
  simular, e um deles confere que `simulate` explica como escolher o
  programa. `tests/simulate_test.lua` indica o arquivo climático de Golden que
  usa (`GOLDEN`) e grava um arquivo que não é climático
  (`energyplus-test-not-weather.epw`) na pasta em que o `ccad` executa.
- Os testes unitários dos módulos puros ficam em `lib/selftest.lua` e rodam
  pelo comando de desenvolvimento `energyplus__self_test` (os scripts de
  teste não carregam os módulos do plugin); ele não tem botão e não altera
  nada.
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
