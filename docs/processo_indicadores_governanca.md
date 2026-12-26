# Processo: indicador e governança

Um repositório, três tipos de PR. O tipo é decidido pelos arquivos alterados, no job `tipo_de_pr` do CI.

| Tipo | Quando | Arquivos | Quem aprova | O que o CD faz em prd |
|---|---|---|---|---|
| **Engenharia** | coluna ou tabela nova, ingestão, custo | `src/pipeline/`, `extracao/`, `infra/`, `custo/`, `databricks.yml` | engenharia | implanta o bundle |
| **Indicador** | medida ou dimensão nova, fórmula alterada | `consumo/metric_views/` e, se preciso, `governanca/tags.yml` | dono da regra e governança | recria as metric views, confere com a silver, reaplica as tags e publica o glossário |
| **Governança** | trocar owner, steward, SLA, status ou nível | só `governanca/` | governança | aplica só as tags que mudaram e publica o glossário, sem recriar view |

Dashboard, Genie, documentação e testes acompanham qualquer tipo. `extracao/`, `infra/` e `custo/`
contam como engenharia na revisão, mas não são aplicados pelo CD.

**Engenharia não se mistura com os outros dois:** a metric view precisa de uma coluna que o pipeline ainda
não gravou em prd. Coluna nova na gold vai antes: merge, pipeline em prd e só então o PR de indicador.
O CI recusa a mistura.

## Onde fica cada coisa

| Informação | Fonte única | Chega em |
|---|---|---|
| Nome, regra, fórmula, sinônimos, formato | `consumo/metric_views/*.sql` | metric view, painel, Genie |
| Owner, steward, SLA, status, nível | `governanca/tags.yml` | tags no Unity Catalog |
| Indicador calculado na consulta do painel | `governanca/indicadores_painel.yml` | só glossário e dicionário |
| Dicionário e glossário | gerados pelas três acima | [dicionario_indicadores.md](dicionario_indicadores.md) e `consumo_carteira.glossario_indicadores`. A página 6 do painel mostra só as medidas |

**Recriar a metric view apaga todas as tags dela** (visto em `saude_dev` em 26/12/2026: 0 comandos pendentes
antes, 36 depois). Por isso as tags são sempre reaplicadas em seguida, no CD e em dev.

**O que está na main é o que vale.** Tag de responsabilidade marcada pela tela é sobrescrita ou removida
na próxima execução. `dominio`, `camada`, `sensibilidade` e o selo não são tocados por este processo.

## Tags de responsabilidade

| Tag | O que diz | Onde |
|---|---|---|
| `data_owner` | gerência que responde pela regra | view, medida e dimensão |
| `data_steward` | nível de quem cuida no dia a dia, sem nome de pessoa | view, medida e dimensão |
| `sla` | periodicidade de atualização combinada | view, medida e dimensão |
| `status` | `em_validacao`, `oficial` ou `descontinuado` | view, medida e dimensão |
| `nivel_indicador` | `estrategico`, `tatico` ou `operacional` | só medida |

São tags controladas: o Databricks recusa valor fora da lista. A criação, feita uma vez por conta, está em
`governanca/tags_controladas.sql`. Valor novo (uma gerência, por exemplo) exige duas mudanças, nesta
ordem: `ALTER GOVERNED TAG` no Databricks e o valor em `tags.yml`.

O `tags.yml` tem um padrão por metric view e só declara o que foge dele. Dimensão nova herda o padrão.
Medida nova precisa de `nivel_indicador`, e o CI recusa se faltar.

## PR de indicador, passo a passo

1. A área pede: nome, pergunta que responde, regra em português, o que fica fora.
2. Procurar no glossário. Se já existe, reaproveitar.
3. Branch. Escrever a medida no `.sql` e o nível em `tags.yml`. Medida nova entra com exceção
   `status: em_validacao`.
4. `python governanca/glossario.py`, para atualizar o dicionário.
5. Validar em dev:
   ```
   python consumo/aplicar_metric_views.py --catalogo saude_dev
   python governanca/aplicar_tags.py --catalogo saude_dev
   ```
6. O steward confere o número com uma fonte conhecida. Com o aceite do owner, tirar a exceção: o
   status volta a `oficial`.
7. PR com o modelo de indicador, CI verde, aprovação, squash merge. O CD publica.

## PR de governança, passo a passo

1. Branch. Editar só `governanca/tags.yml`.
2. `python governanca/glossario.py`.
3. `python governanca/aplicar_tags.py --catalogo saude_dev --simular` mostra os comandos. Sem `--simular`, aplica.
4. PR com o modelo de governança, CI verde, aprovação, squash merge. O CD aplica em prd.

Para abrir o PR com o modelo certo, acrescentar `&template=indicador.md`, `&template=governanca.md` ou
`&template=engenharia.md` ao endereço da tela de novo PR.

## O que o CI recusa

- engenharia misturada com indicador ou governança;
- medida ou dimensão sem nome de exibição ou comentário;
- medida sem nível, nível em dimensão, valor fora da lista, tag de coluna que não existe;
- a mesma medida com definição diferente em duas metric views;
- dicionário desatualizado, ou indicador do painel que não está mais no painel.

## Se algo falhar no CD

- **Falhou na conferência com a silver:** as tags são reaplicadas mesmo assim, para a view não ficar sem dono.
- **Sem permissão na conferência em dev:** o `grp_lakehouse_engenharia` precisa de `USE CATALOG`, `USE SCHEMA`
  e `SELECT` em `saude_dev`, como já tem em prd (`infra/grupos_e_permissoes.sql`).
- **Catálogo diferente do Git depois de aplicar:** o job falha e lista os comandos que faltaram.
- **Vários merges seguidos:** o GitHub mantém um run em espera e cancela os intermediários. Rodar o `cd`
  manualmente (`workflow_dispatch`) reaplica tudo.
