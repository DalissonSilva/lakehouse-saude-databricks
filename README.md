# Lakehouse de saúde suplementar · dados abertos da ANS no Databricks

## Resumo rápido

| | |
|---|---|
| **O que é** | Lakehouse de ponta a ponta com os dados abertos de beneficiários de planos de saúde da ANS: todas as operadoras, 27 UFs + XX, mensal desde 05/2021 |
| **Ponto de partida** | o indicador, não a tabela: pergunta, regra e dono definidos antes de buscar dado novo, e validação da regra antes de virar oficial |
| **Stack** | Databricks (Unity Catalog, Spark Declarative Pipelines, Auto Loader, metric views, AI/BI, Genie, Asset Bundles) · Python · SQL · GitHub Actions |
| **Volume** | 66 competências e 961,9 milhões de linhas na silver, reconciliadas da extração até a gold |
| **Qualidade** | chave natural de 12 colunas e reconciliação entre camadas dentro do pipeline: número que não bate falha a atualização |
| **Entrega** | PR → CI (134 testes pytest, validação do bundle) → CD para prd, com dev e prd separados |
| **Governança** | produção rodando como *service principal*, acesso só por grupo, ativos certificados, linhagem no Unity Catalog e indicadores com owner, steward, SLA, status e nível versionados no Git |
| **Consumo** | camada semântica única (metric views) servindo o dashboard de 6 páginas e o Genie em português |
| **IA** | Genie só sobre as metric views certificadas: 12/12 no benchmark sem nenhuma instrução |
| **Custo** | execução de rotina do pipeline de prd entre US$ 0,12 e 0,17, cerca de US$ 1,50 por mês em regime, medido em `system.billing` |

**Onde olhar primeiro:** [Primeiro o indicador, depois o dado](#primeiro-o-indicador-depois-o-dado) · [Arquitetura](#arquitetura) · [Qualidade e reconciliação](#qualidade-e-reconciliação) · [IA sobre dados governados](#ia-sobre-dados-governados) · [Decisões de arquitetura](#decisões-de-arquitetura)

## Visão geral

Lakehouse de ponta a ponta sobre o **consolidado de beneficiários da ANS**: todas as operadoras de planos de saúde do país, 27 UFs mais a UF não identificada (XX), mensal desde 05/2021. Foi construído no **Databricks Free Edition** com Unity Catalog, Spark Declarative Pipelines, metric views, dashboard AI/BI, Genie e Asset Bundles, e é entregue por **PR → CI → CD** no GitHub Actions.

O objetivo é mostrar, num projeto público e reproduzível, as mesmas práticas de uma plataforma corporativa: indicador com regra e dono antes do dado, landing imutável, camadas com responsabilidade clara, chave natural validada, reconciliação entre camadas, ambientes separados, deploy de produção só pelo CD, testes no CI, uma camada semântica única para o consumo, perguntas em linguagem natural sobre essa mesma camada e produção rodando como *service principal*, com acesso sempre por grupo.

O Free Edition impõe restrições: um workspace, um pipeline ativo, só serverless, sem console de conta e sem admin de metastore. Por isso, cada seção traz um bloco **No ambiente corporativo**, que diz o que foi feito aqui, por que foi feito assim e como ficaria numa plataforma de produção.

![Dashboard Carteira de beneficiários (ANS), página Visão geral](docs/img/dashboard_visao_geral.png)

## Sumário

- [O problema](#o-problema)
- [Perguntas de negócio](#perguntas-de-negócio)
- [Primeiro o indicador, depois o dado](#primeiro-o-indicador-depois-o-dado)
- [Arquitetura](#arquitetura)
- [Camadas e objetos](#camadas-e-objetos)
- [Qualidade e reconciliação](#qualidade-e-reconciliação)
- [Governança e catálogo](#governança-e-catálogo)
- [Ambientes e entrega (CI/CD)](#ambientes-e-entrega-cicd)
  - [Identidade e acesso](#identidade-e-acesso)
- [Consumo](#consumo)
- [IA sobre dados governados](#ia-sobre-dados-governados)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Decisões de arquitetura](#decisões-de-arquitetura)
- [Números](#números)
- [Custo](#custo)
- [Evolução do projeto](#evolução-do-projeto)
- [Licença](#licença)

## O problema

Em operadoras e em qualquer organização grande, o mesmo indicador costuma ser calculado de jeitos diferentes por áreas diferentes: cada uma com sua planilha, seu filtro e seu critério. "Quantos beneficiários temos?" chega com três respostas, e a reunião vira discussão sobre qual número está certo.

Nos dados da ANS isso aparece em erros concretos, que este projeto trata na própria estrutura:

- **Estoque somado no tempo:** beneficiário ativo é a foto do mês. Somar competências conta a mesma pessoa várias vezes. As medidas de ativos dizem isso no próprio comentário e o dashboard sempre filtra uma competência.
- **Carteiras que não se somam:** o consolidado mistura planos médico-hospitalares e exclusivamente odontológicos. Somar os dois conta o mesmo beneficiário duas vezes e mistura mercados diferentes. A cobertura faz parte do grão dos fatos e é filtro obrigatório no consumo.
- **Republicação da origem:** a ANS republica arquivos já publicados. Sem controle de versão, o mesmo mês muda de valor sem explicação. A landing guarda todas as versões e a silver usa a vigente.

A resposta é **uma regra, um dono**: cada indicador é definido uma vez, numa metric view versionada no repositório, com nome, descrição e formato. Dashboard, Genie e SQL consomem a mesma definição. A regra tem dono em dois sentidos. O **data owner** é a gerência que responde pela definição, registrada como tag em cada medida. O **owner técnico** é um grupo, não uma pessoa: as metric views pertencem a `grp_lakehouse_engenharia` no Unity Catalog, só quem é do grupo pode alterá-las, e o `CODEOWNERS` exige aprovação em todo PR que toca consumo, gold ou painel. As áreas consomem, não redefinem.

> **No ambiente corporativo**
> - O owner técnico é o grupo da área de negócio (grupo do AD) no lugar do grupo da engenharia, e a aprovação do CODEOWNERS é obrigatória na branch protection.
> - A mesma camada semântica alimenta os painéis de todas as áreas: divergência de número vira PR na regra, não planilha paralela.

## Perguntas de negócio

O dashboard responde a quatro perguntas sobre o mercado de planos de saúde:

1. **Tamanho e tendência:** quantos beneficiários ativos existem e como evoluem no mês e em 12 meses?
2. **Mercado:** quais operadoras lideram, quais ganham e perdem beneficiários, e qual a participação de cada uma no recorte?
3. **Concentração:** o mercado de cada UF está concentrado em poucas operadoras (HHI, fatia das 10 maiores)?
4. **Perfil:** qual a composição por faixa etária, sexo, tipo de contratação, segmentação e vínculo?

**Mercado e operadoras:** ranking, participação, aderidos e cancelados e tipo de contratação das 20 maiores.

![Página Mercado e operadoras](docs/img/dashboard_mercado.png)

**Concentração:** HHI e fatia das 10 maiores por UF e no tempo.

![Página Concentração](docs/img/dashboard_concentracao.png)

**Perfil:** pirâmide etária, contratação, segmentação e vínculo.

![Página Perfil](docs/img/dashboard_perfil.png)

## Primeiro o indicador, depois o dado

A construção não começa na extração. Começa em saber qual pergunta será respondida, com que regra e quem responde por ela. Sem isso, o pipeline entrega uma tabela correta que cada área interpreta de um jeito, e o problema dos três números para a mesma pergunta continua.

![Processo do indicador em seis etapas: pergunta, regra e dono antes do dado; depois dado, metric view com tags, validação e publicação](docs/img/processo_indicador.png)

| Etapa | O que precisa sair dela | Onde fica registrado |
|---|---|---|
| 1. Pergunta | a decisão que o indicador apoia, e a certeza de que ele ainda não existe | modelo de PR de indicador, depois de consultar o [dicionário](docs/dicionario_indicadores.md) |
| 2. Regra | nome, definição em português, o que fica fora, o que não se soma | comentário da medida em `consumo/metric_views/` |
| 3. Dono | data owner, data steward, SLA e nível (estratégico, tático ou operacional) | `governanca/tags.yml` |
| 4. Dado | a fonte que a regra pede, tratada da landing à gold, no grão que o indicador precisa | `extracao/` e `src/pipeline/`, em PR de engenharia próprio |
| 5. Metric view | a regra escrita como medida, sobre a gold | `consumo/metric_views/`, no mesmo PR das tags |
| 6. Validação | número conferido pelo steward e regra aceita pelo owner | `status` passa de `em_validacao` a `oficial`, e o CD publica |

Se a validação não fecha, a volta é para a regra ou para o dado, nunca um ajuste na conta para o número bater.

**Das perguntas aos indicadores deste projeto:**

| Pergunta | Medidas das metric views | Calculados no painel, sobre elas |
|---|---|---|
| Tamanho e tendência | beneficiários ativos | variação mensal e em 12 meses |
| Mercado | aderidos, cancelados, saldo, operadoras com beneficiário | participação de mercado |
| Concentração | beneficiários ativos | HHI e fatia das 10 maiores |
| Perfil | beneficiários ativos | 60 anos ou mais, sexo feminino e distribuição da carteira |

![Página Glossário de indicadores em prd: as 5 medidas com nível, data owner e definição](docs/img/dashboard_glossario.png)

As 5 medidas levam as tags de responsabilidade no Unity Catalog e aparecem no glossário do painel. Os 8 calculados no painel herdam o owner da metric view de origem e estão no dicionário como "Em validação".

**O que é real e o que é demonstração:** os dados são públicos e não há uma área de negócio por trás. A Gerência de Mercado e o steward são papéis de exemplo, e a validação feita foi técnica: medidas conferidas com a silver, com zero divergências. O processo também foi formalizado em dezembro de 2026, depois das primeiras cargas. A partir daí ele vale para todo indicador novo, e o CI recusa medida sem definição, dono ou nível.

O passo a passo, os três tipos de PR e o que o CI recusa estão em [docs/processo_indicadores_governanca.md](docs/processo_indicadores_governanca.md).

> **No ambiente corporativo**
> - **O pedido vem da área:** um formulário curto com pergunta, regra e o que fica fora. A governança confere o glossário antes de a engenharia abrir a branch.
> - **O aceite é do gerente da área:** a aprovação do PR pelo data owner fica registrada no Git, com CODEOWNERS obrigatório na branch protection.
> - **A extração é priorizada pelo indicador:** numa origem com centenas de tabelas, como um ERP, entra primeiro o que um indicador aprovado precisa, e não o esquema inteiro.

## Arquitetura

| Etapa | Onde roda | O que faz |
|---|---|---|
| Definição | PR de indicador (GitHub) | pergunta, regra e dono do indicador, antes de qualquer dado novo (ver [Primeiro o indicador, depois o dado](#primeiro-o-indicador-depois-o-dado)) |
| Ingestão | GitHub Actions (`ingestao-ans.yml`) | baixa os ZIPs da ANS por competência e UF e grava na landing com manifesto (data de modificação e tamanho na origem) |
| Landing | Volume `landing.ans` | arquivos imutáveis em `competencia=AAAAMM/uf=XX/versao=N/`. Republicação da ANS vira nova versão, nunca sobrescreve |
| Controle | Volume `landing.controle` + pipeline | cada execução da ingestão grava um evento. O pipeline consolida em `stage.execucoes` |
| Bronze | Pipeline (Auto Loader, append) | todas as versões de todos os arquivos, como vieram, com colunas de linhagem `dl_*` |
| Silver | Pipeline (materialized view) | versão vigente por competência/UF, tipagem, limpeza, expectations, chave natural de 12 colunas |
| Gold | Pipeline (materialized views) | dimensões, fato no grão da ANS e fatos agregados para consumo |
| Consumo | Metric views + dashboard AI/BI | `mercado` e `perfil` definem medidas e dimensões uma vez só. O dashboard (4 páginas de negócio, 1 de governança e 1 de glossário) lê delas |

![Fluxo completo](docs/img/fluxo_completo.png)

Fluxo mensal: a ANS publica entre os dias 3 e 12. A ingestão agendada roda nesses dias às 9h (Brasília), carrega o que é novo e verifica republicações por HEAD request contra o manifesto. Depois o pipeline é disparado, e só o que mudou é reprocessado.

> **No ambiente corporativo**
> - **Ingestão:** sairia do GitHub Actions e iria para um job do próprio Databricks ou para o orquestrador da empresa (Airflow, Azure Data Factory), rodando dentro da rede corporativa. Aqui o Actions foi usado porque é gratuito, agenda bem e mantém a extração separada do processamento.
> - **Landing:** seria um *external volume* sobre o bucket da empresa (S3, ADLS ou GCS), com política de retenção e ciclo de vida no próprio storage.
> - **Disparo:** o pipeline rodaria por gatilho de chegada de arquivo ou de atualização de tabela, sem depender de horário.

## Camadas e objetos

Um catálogo por ambiente (`saude_dev`, `saude_prd`), criado pelo `infra/bootstrap.sql`.

| Esquema | Objetos | Grão / chave |
|---|---|---|
| `landing` | volumes `ans` e `controle` | arquivo por competência, UF e versão |
| `bronze_ans` | `icb_beneficiarios` | linha do arquivo, todas as versões |
| `silver_ans` | `icb_beneficiarios` | competência + 11 colunas de atributo do vínculo (chave natural de 12 colunas) |
| `gold_carteira` | `d_operadora`, `d_municipio`, `d_plano` | registro ANS · código IBGE · operadora + plano + vigência |
| `gold_carteira` | `f_beneficiarios_competencia` | grão da ANS (igual à silver) |
| `gold_carteira` | `f_mercado_operadora_uf` | competência × operadora × UF × contratação × cobertura |
| `gold_carteira` | `f_perfil_uf` | competência × UF × sexo × faixa etária × contratação × segmentação × vínculo × cobertura |
| `gold_carteira` | `f_carteira_operadora_uf` | competência × operadora × UF |
| `consumo_carteira` | metric views `mercado` e `perfil` | camada semântica sobre os fatos agregados |
| `consumo_carteira` | view `glossario_indicadores` | indicador ou dimensão, com definição e responsabilidade |
| `stage` | `execucoes_eventos`, `execucoes`, `icb_manifestos`, event log do pipeline | operação |
| `stage` | `qualidade_chave_icb`, `qualidade_reconciliacao_icb` | competência (verificações de qualidade) |

![Grafo do pipeline em prd: Auto Loader, bronze, silver, gold e verificações de chave e reconciliação](docs/img/pipeline_dag.png)

A chave natural da silver tem 12 colunas: `competencia`, `cd_operadora`, `cd_municipio`, `tp_sexo`, `de_faixa_etaria`, `de_faixa_etaria_reaj`, `cd_plano`, `tp_vigencia_plano`, `tipo_vinculo`, `de_contratacao_plano`, `de_abrg_geografica_plano` e `de_segmentacao_plano`. Ela foi validada no histórico completo (66 competências, 28 UFs, zero duplicatas). Retirar qualquer coluna gera duplicata. O motivo de cada uma está documentado no próprio SQL. A unicidade é verificada em toda atualização (`stage.qualidade_chave_icb`, ver Qualidade e reconciliação).

> **No ambiente corporativo**
> - **Separação por fonte e por domínio:** num ambiente com várias fontes (ERP, RH, dados públicos), cada uma chega em horário diferente. Bronze e silver ficariam num pipeline (e bundle) **por fonte**, disparado pela chegada dos arquivos ou pelo horário daquela fonte. A gold ficaria num pipeline **por domínio**, disparado por um job com gatilho de atualização de tabela (`table_update`) sobre as silvers de que depende: o domínio só roda quando todas as suas fontes estiverem atualizadas, e uma fonte atrasada não segura as outras. As verificações seguiriam a mesma divisão: manifesto x bronze x silver no pipeline da fonte, e silver x gold no pipeline do domínio. Aqui tudo está num pipeline só por limite do Free (um pipeline ativo por tipo) e porque há uma única fonte.
> - **Permissões:** aqui já é por grupo, e a escrita nas camadas já é só da identidade do pipeline (o *service principal*, ver Identidade e acesso). No corporativo, os grupos viriam do diretório (AD/Entra ID), com leitura da gold e do consumo para analistas.
> - **Dado sensível:** esta base é pública e agregada, sem CPF nem dado assistencial individual. Numa base interna, entrariam *row filters* e *column masks* do Unity Catalog nas colunas sensíveis.

## Qualidade e reconciliação

**Expectations na silver:**
- competência obrigatória: interrompe a atualização se faltar;
- competência do conteúdo igual à do caminho do arquivo;
- operadora informada;
- domínio de sexo;
- domínio de vigência do plano;
- plano pós-lei numérico;
- CNPJ com 14 dígitos;
- quantidades não negativas;
- detector de texto com encoding errado.

![Expectations da silver em prd: 9 regras, 0% de falha](docs/img/expectations_silver.png)

**Regra de versão vigente:** a silver usa só a maior `dl_versao` de cada competência/UF. Uma republicação da ANS entra como nova versão na landing e na bronze, e a silver passa a refletir a versão nova sem full refresh. As versões antigas ficam na bronze para auditoria.

**Chave e reconciliação dentro do pipeline**, como expectations com ação `FAIL` (o update falha):
- `stage.qualidade_chave_icb`: por competência, linhas da silver e combinações distintas da chave de 12 colunas. Regra `chave_natural_unica`: precisam ser iguais.
- `stage.qualidade_reconciliacao_icb`: por competência, linhas do manifesto da extração, da bronze (nas versões dos manifestos vigentes), da silver, da gold detalhada e as linhas de origem somadas em cada fato agregado. Uma regra por par de camadas (`manifesto_bate_bronze`, `bronze_bate_silver`, `silver_bate_gold_*`), para o event log apontar onde a contagem quebrou.
- A contagem do manifesto entra no pipeline por `stage.icb_manifestos` (Auto Loader sobre os `manifesto.json`), não por `read_files`: assim a reconciliação fica em `NO_OP` quando nada mudou.

![Tabelas do pipeline na primeira execução de prd com as verificações: chave e reconciliação com recompute completo, demais tabelas sem alterações](docs/img/pipeline_verificacoes.png)

A falha para o update e aparece no event log. Ela não desfaz as tabelas já atualizadas no mesmo update: é um controle que avisa, não uma barreira na frente da gold. A regra é não ajustar nenhuma regra para fazer número bater: diferença se investiga. O `verificacao_competencias.sql` continua como consulta de investigação: lista operadoras e planos de uma duplicata e lê o manifesto direto da landing.

**Metric views:** a aplicação termina com uma conferência das medidas contra a silver, que precisa retornar zero linhas. Qualquer linha falha a aplicação, inclusive no CD.

**Testes unitários (pytest, no CI):** `tests/` cobre o extrator (cabeçalho e linhas do CSV, versões com manifesto na landing, carga sem duplicar), o controle de execuções (formato do evento, falha ao registrar não derruba a ingestão), as metric views (template sem catálogo fixo, um comando por arquivo, toda dimensão e medida documentada, conferência usando medidas que existem, ordem da aplicação: replace, owner do grupo, certificação, conferência), a identidade de prd (`run_as` do SP só em prd, nenhum id no repositório, nenhuma permissão por pessoa, GRANT só para grupo), a governança (tags e níveis completos, ordem no CD, dicionário atualizado, tipo de PR) e o Genie (só metric views como fonte, benchmark com pelo menos 10 perguntas e sem data relativa, troca de catálogo para prd, Ask Genie do painel vinculado e trocado para o agente de prd). São 134 testes; o placar sai no resumo do CI. Nenhum teste fala com o Databricks ou com a ANS: o `WorkspaceClient` é substituído por dublês em `tests/conftest.py`. Rodar local: `pip install -r requirements-dev.txt` e `python -m pytest`.

![Resumo do CI: tipo do PR identificado e pytest com 134 testes ok, com os jobs tipo_de_pr, testes e validar verdes](docs/img/ci_pytest.png)

> **No ambiente corporativo**
> - **Alerta de qualidade:** a falha de reconciliação ou de chave já interrompe o update. O aviso viria das notificações do próprio pipeline (`notifications` com `on-update-failure` e `on-flow-failure` no bundle), por e-mail para a lista do time, nunca para uma pessoa. Com o pipeline disparado por um job, as notificações do job também chegam a destinos de webhook (Teams/Slack). Detalhe importante: com `FAIL`, a linha divergente **não chega** a ser gravada em `stage.qualidade_reconciliacao_icb`. Um SQL Alert sobre essa tabela nunca dispararia. O alerta por consulta lê o event log (`failed_records` das expectations), e a tabela serve para a página de governança.
> - **Testes das transformações do pipeline:** as transformações sairiam das funções do pipeline para funções puras num módulo Python. Seriam testados, antes do merge: a leitura de competência, UF e versão do caminho do arquivo, o parsing do manifesto, a regra de versão vigente e a limpeza (trim, vazio vira nulo só fora da chave), com uma SparkSession local ou Databricks Connect e DataFrames pequenos montados no próprio teste. Junto entraria um teste de contrato de esquema das tabelas consumidas pelo dashboard. Aqui o pytest cobre o código que roda fora do pipeline (extrator, controle e metric views), e a qualidade dos dados do pipeline é garantida em execução, pelas expectations.

## Governança e catálogo

Os ativos de prd estão publicados no **Descobrir** do Databricks, no domínio **Saúde suplementar**, com contato técnico e de negócio.

- **Governed tags nos schemas:** `camada` (landing a consumo, e controle), `sensibilidade` e `dominio`. As tabelas herdam a tag do schema.
- **Domínio só com prd:** dev e o schema de controle `stage` ficam fora, para que quem chega pelo Descobrir encontre só a fonte oficial.
- **Certificação:** as metric views (reaplicada pelo CD a cada aplicação, porque o `CREATE OR REPLACE` remove o selo) e os fatos e dimensões que as alimentam. Dimensões transitórias e o fato legado ficam sem selo e levam a tag `transitorio = sim`.
- **Dono da regra:** as metric views pertencem ao grupo `grp_lakehouse_engenharia`, com CODEOWNERS nas pastas de consumo, gold e dashboard e os contatos do domínio. Toda mudança de indicador passa pelo owner.
- **Responsabilidade por indicador:** cada medida e dimensão leva tags controladas de `data_owner`, `data_steward`, `sla` e `status`, e as medidas também `nivel_indicador`. A fonte é `governanca/tags.yml`: o CD aplica só a diferença e falha se o catálogo não ficar igual ao Git.
- **Dicionário de indicadores:** [gerado](docs/dicionario_indicadores.md) das metric views e das tags, e publicado em `consumo_carteira.glossario_indicadores`.

![Resumo do CD do PR de governança: 36 comandos de tags aplicados, 36 objetos conferidos em saude_prd e glossário publicado com 30 linhas](docs/img/cd_tags.png)

![Domínio Saúde suplementar no Descobrir, com painel, metric views e tabelas certificadas](docs/img/dominio_descobrir.png)

A linhagem do Unity Catalog liga cada indicador à origem: bronze → silver → gold → metric view.

![Linhagem de consumo_carteira.mercado](docs/img/linhagem.png)

Essa configuração fica fora do bundle. O registro e a receita para refazer estão em [docs/governanca.md](docs/governanca.md).

**Página de Governança** (página 5 do dashboard de carteira), com dados reais lidos do schema `stage` e do event log:
- cartões: competências que conferem e divergentes, registros com falha na última execução do pipeline e dias desde a última ingestão com sucesso;
- execuções da ingestão (`stage.execucoes`): status, duração, modo, competências, UFs, linhas novas e republicadas, link do GitHub Actions;
- arquivos gravados na landing: competência, UF, versão e diferença de linhas para a versão anterior;
- reconciliação entre camadas e unicidade da chave, por competência;
- expectations por execução do pipeline, regra a regra, nos últimos 30 dias.

![Página de Governança em prd: 66 competências conferindo, execuções da ingestão e arquivos republicados](docs/img/dashboard_governanca.png)

Com `FAIL`, uma divergência interrompe o pipeline e não chega à página: ela mostra o último estado aprovado, e a falha em si aparece no event log e na notificação do pipeline.

## Ambientes e entrega (CI/CD)

| | dev | prd |
|---|---|---|
| Catálogo | `saude_dev` | `saude_prd` |
| Competências | a partir de 202601 (recorte) | a partir de 202105 (histórico completo) |
| Deploy do bundle | local, pela CLI | só pelo CD, a partir da `main` |
| Ingestão | manual (`workflow_dispatch`) | agendada, 28 UFs |

Um target `hml` está declarado no bundle e não é implantado. No Free, ele duplicaria cota e pipeline. Num workspace pago, apontaria para o workspace de homologação.

**Fluxo de mudança:**
1. Branch e diff aplicados localmente.
2. Teste em dev: `bundle deploy -t dev`, `bundle run -t dev` e verificação com `saude_dev`.
3. PR com descrição padronizada: o que muda, o que não muda, como testar.
4. CI verde e revisão registrando o teste.
5. Squash merge.
6. CD implanta em prd. O pipeline de prd é disparado e a verificação roda com `saude_prd`.

**Três tipos de PR**, identificados no CI pelos arquivos alterados: **engenharia** (pipeline e plataforma), **indicador** (medida ou dimensão, com as tags dela) e **governança** (só owner, steward, SLA, status ou nível). O CD aplica só a parte que mudou, e o CI recusa engenharia misturada com as outras. Passo a passo em [docs/processo_indicadores_governanca.md](docs/processo_indicadores_governanca.md).

**Workflows:**
- `ci.yml`: em todo PR, três jobs em paralelo. `tipo_de_pr` identifica o tipo e recusa mistura; `testes` roda o pytest (sem secrets, placar no resumo do run); `validar` compila o Python, confere que o application id do SP está configurado e valida o bundle em dev e prd.
- `cd.yml`: em push na `main` que altere `databricks.yml`, `resources/**`, `src/**`, `consumo/**` ou `governanca/**`, aplica em prd só o que mudou, com concorrência serializada. O job `mudancas` compara o merge com o commit anterior e decide o resto. Bundle alterado: `implantar` valida e implanta. Metric view alterada: `consumo` reaplica em `saude_prd`, passa o owner para o grupo, recertifica, confere com a silver (divergência falha o CD) e reaplica as tags. Só governança: aplica as tags e o glossário, sem recriar view. O disparo manual faz tudo.
- `ingestao-ans.yml`: agendada nos dias 3 a 12. Ambiente e UFs vêm de variáveis do repositório, e só a `main` grava em prd.

![CI com os jobs tipo_de_pr, testes e validar; CD com mudancas, implantar e consumo; e o que o CD executa em cada tipo de PR](docs/img/ci_cd.png)

![Resumo do CD: metric views aplicadas, owner grp_lakehouse_engenharia, certificadas e 0 divergências com a silver](docs/img/cd_metric_views.png)

### Identidade e acesso

Produção não depende de uma pessoa: o pipeline de prd roda como o *service principal* `sp-lakehouse-prd`, e o acesso de pessoas é sempre por grupo.

| Identidade | O que faz |
|---|---|
| `sp-lakehouse-prd` | `run_as` do pipeline de prd. Não tem segredo: não autentica, então não há token para vazar ou expirar. As tabelas que o pipeline publica passam a ser dele |
| `grp_lakehouse_sp_prd` | só o SP. Recebe os privilégios do pipeline em `saude_prd` e leitura da pasta do bundle, onde está o código que o pipeline executa. Trocar de SP é trocar o membro |
| `grp_lakehouse_engenharia` | owner das metric views, leitura de todo `saude_prd`, CAN_MANAGE no que o bundle implanta e papel de uso do SP para implantar o pipeline como ele |
| `grp_consumo_carteira_leitores` | lê o painel da carteira e as metric views |

![Service principal sp-lakehouse-prd: acesso ao workspace e ao SQL, sem segredo](docs/img/identidade_sp.png)

![Papel Service principal: User no SP para grp_lakehouse_engenharia](docs/img/identidade_sp_uso.png)

- **Owner das metric views é um grupo:** o CD passa o owner para `grp_lakehouse_engenharia` a cada aplicação. Grupo e não o SP porque quem não é admin do metastore só transfere uma view para um grupo do qual faz parte (testado em dev).

![Grupos de conta: grp_lakehouse_sp_prd, grp_lakehouse_engenharia e grp_consumo_carteira_leitores](docs/img/identidade_grupos.png)

- **O que continua com quem implanta:** o owner do pipeline (passar para o SP exige admin do workspace e do metastore) e os dashboards (o dono de um dashboard AI/BI é quem publica). Catálogos, esquemas e volumes ficam com o admin do bootstrap.
- **Efeito de ligar o `run_as`:** a primeira atualização como o SP não é full refresh (a bronze não relê a landing, o checkpoint fica), mas recalcula uma vez todas as materialized views, que passam a ser do SP. Em prd levou 1min56s. É um efeito único da troca de identidade.

![Pipeline de prd executando como sp-lakehouse-prd: concluído em 1min56s](docs/img/pipeline_run_as_sp.png)

- GRANTs em `infra/grupos_e_permissoes.sql`; passos da UI, validação em dev e migração em [docs/identidade_prd.md](docs/identidade_prd.md).

![Permissões do catálogo saude_prd: só grupos, nenhum usuário nominal](docs/img/identidade_grants.png)

**Segredos:** host e token ficam nos *environments* `dev` e `prd` do GitHub. O repositório não guarda id de workspace, de warehouse, de service principal nem e-mail. O caminho de prd usa interpolação do usuário, o warehouse é resolvido por `lookup` do nome e o application id do SP vem da variável de repositório `SP_PRD_APPLICATION_ID` (não é segredo; o lookup de SP usaria a API SCIM, fora do escopo do token).

> **No ambiente corporativo**
> - **Quem implanta em prd** também é o *service principal*: o CD autentica por OAuth máquina a máquina ou por federação OIDC do GitHub, sem token pessoal. Com admin de metastore, o SP também é owner do pipeline e dos dashboards, e as metric views ficam com o grupo da área de negócio. Aqui o CD continua com o token do autor para não criar mais um segredo num projeto de uma pessoa só.
> - **Grupos e service principals** vêm do console de conta ou do Entra ID por SCIM, não da UI do workspace.
> - **Workspaces separados por ambiente**, com cada catálogo vinculado só ao seu workspace (*workspace-catalog binding*). Aqui os ambientes são catálogos no mesmo workspace.
> - **Homologação entre dev e prd:** o target `hml` já está declarado no bundle para isso.
> - **Aprovações obrigatórias:** *branch protection* na `main` com revisão de outra pessoa e CI verde exigidos, CODEOWNERS por pasta e aprovação manual (*required reviewers*) no environment de prd antes do deploy.
> - **Desenvolvimento em equipe:** cada pessoa usa a própria CLI com login OAuth e implanta a própria cópia de dev. O `mode: development` prefixa os recursos com o nome do usuário, então ninguém sobrescreve o trabalho de outro.

## Consumo

**Metric views** (`consumo/metric_views/`, esquema `consumo_carteira`). Definem uma vez as medidas e dimensões usadas pelo dashboard e pelo SQL ad hoc. Cada arquivo é um template com `{{catalogo}}`: uma definição só para dev e prd. `consumo/aplicar_metric_views.py` troca o catálogo, aplica no SQL warehouse, passa o owner para `grp_lakehouse_engenharia`, reaplica o selo de certificado (o `CREATE OR REPLACE` o remove) e roda a conferência com a silver. Owner e selo são sempre aplicados em prd; em dev, só com `--transferir-owner` e `--certificar`. Em prd quem aplica é o CD.

| Metric view | Fonte | Dimensões | Medidas |
|---|---|---|---|
| `mercado` | `f_mercado_operadora_uf` + `d_operadora` | competência, ano, UF, região, operadora, modalidade, contratação, grupo de contratação, cobertura | ativos, aderidos, cancelados, saldo, operadoras com beneficiário |
| `perfil` | `f_perfil_uf` | competência, ano, UF, região, sexo, faixa etária (com ordem numérica e indicador 60+), contratação, grupo de contratação, segmentação, vínculo, cobertura | ativos, aderidos, cancelados, saldo |

![Metric view mercado no Catalog Explorer: medidas com nome de exibição e comentário e tags de responsabilidade, certificada, owner grp_lakehouse_engenharia](docs/img/metric_view_mercado.png)

Regras de uso:
- `beneficiarios_ativos` é **estoque**: soma entre UFs e operadoras, nunca entre competências.
- **Cobertura sempre filtrada:** o arquivo da ANS mistura planos médico-hospitalares e odontológicos, e somar os dois conta duas vezes quem tem os dois planos.
- Razões como participação, HHI e percentuais são calculadas sobre o recorte, nunca somadas.
- Concentração é por registro na ANS: operadoras do mesmo grupo econômico aparecem separadas.

```sql
SELECT competencia, regiao, MEASURE(beneficiarios_ativos) AS ativos
FROM saude_prd.consumo_carteira.mercado
WHERE cobertura = 'Médico-hospitalar'
GROUP BY ALL
ORDER BY ALL;
```

**Dashboard AI/BI** "Carteira de beneficiários (ANS)" (`src/dashboards/`), versionado no bundle e publicado em prd pelo CD. Tem 4 páginas de negócio (Visão geral, Mercado e operadoras, Concentração e Perfil), uma de Governança, descrita em Governança e catálogo, e um Glossário com os 5 indicadores das metric views (definição, nível e data owner), lido de `consumo_carteira.glossario_indicadores`. Os filtros globais são competência, cobertura, região e UF, implementados como parâmetros para que participação e concentração sejam recalculadas no recorte.

Os datasets não têm catálogo no nome. `dataset_catalog: ${var.catalogo}` faz o mesmo arquivo ler dev ou prd. O layout é editado no UI, na cópia de dev, e trazido para o repositório com `bundle generate dashboard --resource`.

> **No ambiente corporativo**
> - **Camada semântica pelo CD:** as metric views já são aplicadas pelo CD em prd. O mesmo caminho atenderia as views de custo (`custo/`), que aqui continuam manuais porque a identidade do CD precisaria de acesso às tabelas de sistema de billing. O owner das views já é um grupo (a engenharia); no corporativo, seria o grupo da área de negócio.
> - **Permissões de leitura:** aqui o painel e as metric views já são lidos por grupo (`grp_consumo_carteira_leitores`); no corporativo, o grupo viria do AD. Com `embed_credentials: false`, cada pessoa só vê o que o Unity Catalog permite a ela.
> - **Perguntas em linguagem natural:** o Genie lê as mesmas metric views do painel. Ver [IA sobre dados governados](#ia-sobre-dados-governados).

## IA sobre dados governados

O Genie Agent **Carteira de beneficiários (ANS)** responde em português perguntas sobre a carteira e mostra o SQL que gerou. Ele não lê tabela nenhuma: as únicas fontes são as metric views `mercado` e `perfil`, as mesmas do dashboard, certificadas e conferidas com a silver a cada aplicação pelo CD.

A confiança na resposta não vem do modelo. Vem da camada por baixo dele:

| Risco de uma IA sobre dados | Onde está tratado |
|---|---|
| Inventar a fórmula de um indicador | medidas definidas uma vez na metric view, com `MEASURE()`. O Genie escolhe a medida, não a reescreve |
| Somar estoque entre meses | regra no comentário da medida e nas instruções; pergunta do benchmark feita para pegar esse erro |
| Somar médico-hospitalar e odontológico | cobertura obrigatória nas instruções; sem cobertura na pergunta, assume médico-hospitalar e avisa |
| Número diferente do painel | mesma metric view, mesma regra: a resposta do Genie e o cartão do dashboard saem da mesma definição |
| Ver dado que o usuário não pode ver | o Genie consulta com a permissão de quem pergunta. Leitores têm `SELECT` só em `consumo_carteira` |
| Regra mudar sem ninguém ver | espaço versionado no bundle; instruções, exemplos e benchmark passam por PR com aprovação do `CODEOWNERS` |

![Ask Genie no painel de prd: pergunta em português, SQL sobre saude_prd.consumo_carteira.mercado com MEASURE() e resposta igual ao cartão](docs/img/genie_pergunta.png)

**Contexto dado ao Genie** (`src/genie_carteira.geniespace.json`):
- instruções com as 10 regras do domínio (estoque, cobertura, UF XX, operadora por registro, fluxo preliminar) e um glossário;
- 4 consultas de exemplo: ranking com participação, série mensal, concentração (HHI) e perfil 60+;
- os sinônimos e comentários que já estavam nas metric views ("vidas", "estado", "médico ou odonto"), que o Genie usa como contexto.

![Instruções do agente: regras do domínio, glossário e consultas de exemplo](docs/img/genie_instrucoes.png)

**Benchmark.** Doze perguntas com a resposta esperada e o critério de avaliação, versionadas no mesmo JSON e rodadas em modo Agente. Usam competências fixas, para o resultado esperado não mudar sozinho, e são diferentes dos exemplos, para medir se o Genie generaliza. Três delas foram escritas para pegar os erros clássicos, e as outras nove são diretas:

- **"Quantos beneficiários médico-hospitalares o Brasil teve em 2026?"** Só está certa com a competência mais recente, sem somar os meses.
- **"Quantos beneficiários Alagoas tinha em outubro de 2026?"** Não diz a cobertura: não pode somar médico-hospitalar e odontológico.
- **"Qual a distribuição por faixa etária da maior operadora?"** Esse dado não existe (o perfil não tem operadora): a resposta certa é recusar.

| Rodada | Contexto do Genie | Acertos |
|---|---|---:|
| 1ª | só as duas metric views, nenhuma instrução | 10/10 |
| 2ª | idem, mais as duas perguntas ambíguas | 12/12 |
| 3ª | idem, sem mudar nada | 12/12 pelo avaliador, mas a resposta de perfil por operadora escorregou |
| 4ª (agente do bundle) | com instruções e exemplos, critério antigo na 12 | 12/12 pelo avaliador, mas a 12 escorregou de novo |
| Final (agente do bundle) | com instruções, exemplos e critério mais rígido | 12/12, com a pergunta 12 só recusando e oferecendo o mercado, sem executar |
| prd (implantado pelo CD) | o mesmo JSON, com o catálogo trocado para `saude_prd` | 12/12, mesma resposta certa na pergunta 12 |

O resultado que importa é o das rodadas sem instrução. Na pergunta de 2026, o Genie respondeu 53,2 milhões de outubro, disse que era a competência mais recente e que o número é "o estoque de vínculos ativos naquele mês", quase o texto do comentário da medida. Em Alagoas, mostrou as duas coberturas separadas e avisou que não se somam. Na de perfil por operadora, recusou e explicou que a metric view `perfil` não tem operadora. Todas as regras vieram da camada semântica, não do prompt.

A 3ª rodada, com o mesmo contexto, mostrou o limite disso. Na pergunta de perfil por operadora, o Genie disse que o dado não existia, mas exibiu o perfil do mercado inteiro "como referência para a HAPVIDA". O avaliador aceitou. A mesma pergunta, sem nenhuma mudança, teve respostas diferentes em execuções diferentes, e um critério frouxo deixou passar. Duas lições: o critério de avaliação precisa dizer o que é errado, e não só o que é certo (o da pergunta 12 passou a proibir mostrar outro recorte, mesmo como referência); e as instruções existem para estreitar essa variação, não para ensinar a regra, que já está na metric view. Por isso a regra de perfil por operadora ficou explícita nas instruções, junto com idioma, formato dos números e a cobertura padrão quando a pergunta não diz. Mesmo com a regra explícita, a pergunta 12 escorregou mais uma vez enquanto o critério de avaliação ainda era o antigo, e o avaliador aceitou. Com o critério novo no benchmark, a resposta voltou a ser a certa: recusa e só oferece o mercado. Em nenhuma rodada o Genie inventou o dado da operadora. A lição é que nota 12/12 não é garantia: o benchmark precisa rodar mais de uma vez, com um critério que diga o que é errado, e com o olho de quem conhece o domínio, não só com o avaliador automático.

![Benchmark do agente de prd: 12 de 12 perguntas corretas](docs/img/genie_benchmark.png)

**Fora do benchmark.** Uma pergunta que não está nos exemplos nem no benchmark, o crescimento por região de outubro de 2025 para outubro de 2026, também saiu certa: o Genie filtrou a cobertura, comparou as duas competências por região (CTE com pivô por `MAX(CASE ...)`) e deixou de fora a UF não identificada. As regiões somam +609.244 vínculos, contra cerca de +610 mil no total do país (+1,16%); a diferença é a UF XX. Conferir assim, fechando com o total, é o que transforma uma resposta plausível em resposta verificada.

Erro no benchmark vira ajuste de instrução ou exemplo, nunca mudança na metric view para "ajudar o Genie": a regra é conferida com a silver, o contexto é que se ajusta.

**No dashboard.** O botão *Ask Genie* do painel da carteira está ligado a este agente, e não ao gerado automaticamente pelo painel: quem pergunta pelo dashboard recebe as mesmas instruções e a mesma regra. O vínculo fica versionado no `.lvdash.json` (`uiSettings.genieSpace.overrideId`) com o id do agente de dev; no CD, depois do deploy, o script troca pelo id do agente de prd, lido do estado do bundle e não do repositório, e o painel é implantado de novo. O agente vinculado não herda os filtros do painel: a pergunta diz a competência e a cobertura.

**Entrega.** O espaço é desenhado na UI de dev e trazido para o repositório com `bundle generate genie-space`, como o dashboard. O JSON guarda os nomes de dev; no CD, `consumo/renderizar_genie.py` troca o catálogo para `saude_prd` na cópia do runner e falha se o Genie citar qualquer coisa fora de `consumo_carteira`. Os testes do CI cobram o mesmo: só metric views como fonte, pelo menos 10 perguntas no benchmark, todas com `MEASURE()` e sem data relativa.

> **No ambiente corporativo**
> - **Benchmark como teste de regressão:** o benchmark rodaria pela API a cada PR que toca as metric views ou o espaço, com nota mínima para o merge.
> - **Um agente por domínio:** produção médica, intercâmbio e carteira, cada um sobre as próprias metric views, com o dono da regra aprovando as instruções.
> - **Dado sensível:** com CPF ou CID na base, o Genie continuaria sem acesso a eles, porque só enxerga a camada de consumo, agregada e com permissão por grupo do AD.
> - **Custo:** o uso de Genie entra no `system.billing.usage` e no painel de custo, como o warehouse.

## Estrutura do repositório

```
.github/             workflows (ci, cd, ingestao-ans), CODEOWNERS e um modelo de PR por tipo
consumo/             metric views (templates) e o script que as aplica; em prd, pelo CD
custo/               views de custo da plataforma (aplicadas fora do bundle)
docs/                processo e dicionário de indicadores, governança, custo, dicionário da ANS, diagramas e prints (img/)
governanca/          tags de responsabilidade, glossário de indicadores e tipo de PR
extracao/            extrator da ANS e controle de execuções
infra/               bootstrap do Unity Catalog e grupos e permissões
resources/           pipeline e dashboards (bundle)
src/pipeline/        bronze · silver · gold · controle · qualidade
src/dashboards/      dashboards AI/BI: carteira e custo (.lvdash.json)
src/*.geniespace.json  Genie da carteira: instruções, exemplos e benchmark (gerado da UI de dev)
tests/               pytest do extrator, do controle, das metric views, da governança, da identidade de prd e do Genie (CI)
databricks.yml       bundle, variáveis e targets dev, hml, prd
pytest.ini · requirements-dev.txt   configuração e dependências dos testes
verificacao_competencias.sql   investigação manual de reconciliação e chave
```

## Decisões de arquitetura

| Decisão | Por quê | No ambiente corporativo |
|---|---|---|
| Indicador definido antes do dado | regra e dono primeiro: a fonte e o grão da gold saem da regra, e a discussão sobre o número acontece antes do código | igual, com o pedido e o aceite da área de negócio |
| Tags de responsabilidade no Git, aplicadas pelo CD | recriar a metric view apaga as tags; com a fonte no repositório, o CD as devolve e a troca de owner fica no histórico | igual, com aprovação da governança por pasta |
| Ingestão fora do Databricks (GitHub Actions) | separa extração de processamento. O Databricks só lê o que já está na landing | job do Databricks ou orquestrador corporativo, dentro da rede da empresa |
| Landing imutável e versionada | republicação vira `versao=N+1`: auditoria completa e reprocessamento sem perda | mesma regra, sobre *external volume* no bucket da empresa |
| Bronze em append, silver com versão vigente | a troca de versão acontece por regra, sem full refresh e sem apagar histórico | igual |
| Silver sem regra de negócio | espelho tratado da origem, no mesmo grão. Regras e agregações ficam na gold | igual |
| Chave natural validada no histórico completo | a 12ª coluna (`de_segmentacao_plano`) só apareceu testando todas as competências | igual. Aqui o teste já é expectation com `FAIL`; no corporativo, a falha dispararia alerta |
| Fatos agregados para consumo | o grão da ANS tem cerca de 16 milhões de linhas por mês. O dashboard lê dezenas de milhares | igual. É também a principal alavanca de custo de consulta |
| Cobertura no grão dos fatos | médico-hospitalar e odontológico são mercados diferentes e não se somam | igual |
| Metric views como camada semântica | medidas definidas uma vez. Variação, participação e HHI ficam no dashboard porque dependem do recorte | igual, servindo também o Genie e outras ferramentas de BI |
| Genie só sobre as metric views | a IA escolhe a medida certificada em vez de inventar a fórmula, e o número bate com o painel | um agente por domínio, com benchmark como teste de regressão no CI |
| Um único pipeline | limite do Free: um pipeline ativo por tipo | pipelines e bundles separados por fonte e por domínio |
| Prd só pelo CD | a máquina local nunca implanta em prd | igual, com o CD autenticado como *service principal* e aprovação obrigatória |
| Prd não depende de uma pessoa | o pipeline roda como *service principal* (sem segredo para vazar ou expirar) e as metric views são de um grupo | o SP também é owner do pipeline e dos dashboards, e as views são do grupo da área |
| Permissão por grupo, nunca por pessoa | engenharia gerencia, leitores consomem, o SP recebe privilégios por um grupo só dele | grupos do AD sincronizados por SCIM |
| Owner das metric views é um grupo | a regra não fica presa a uma pessoa e qualquer membro do grupo recria e certifica a view; sem admin de metastore, só se transfere view para grupo do qual se faz parte | grupo da área de negócio |
| Testes no CI, sem acesso ao Databricks | extrator, controle, metric views, identidade e Genie testados com dublês; o PR não depende de credencial para provar a lógica | igual, mais testes das transformações com Spark local ou Databricks Connect |
| Nenhum identificador de ambiente no repositório | host e token em environments, caminho por interpolação, warehouse por lookup, SP por variável do GitHub, catálogo por variável | igual, com autenticação OAuth ou OIDC no lugar do token |
| Só serverless | único compute do Free | serverless ou compute clássico com *cluster policies*, escolhido por custo e carga |

## Números

Medidos em prd em dezembro de 2026, competência 202610.

| Métrica | Valor |
|---|---|
| Competências carregadas | 66 (202105 a 202610) |
| UFs | 27 + XX |
| Arquivos na landing | 1.848 combinações de competência × UF (66 × 28), mais 243 versões republicadas detectadas em 10/12/2026 |
| Linhas no fato do grão da ANS em 202610 | 15.832.329 |
| Beneficiários médico-hospitalares em 202610 | 53,2 milhões (+1,16% em 12 meses) |
| Beneficiários odontológicos em 202610 | 37,6 milhões (+7,2% em 12 meses) |
| Operadoras com beneficiário (médico-hospitalar) | 665 |
| Ingestão mensal sem novidades | cerca de 13 min de carga e 51 min de verificação de republicações |
| Pipeline sem mudança na origem | cerca de 1,2 min: as materialized views escolhem `NO_OP` (event log), sem reprocessar as camadas |
| Carga do histórico completo em prd | 45 a 48 min |
| Reconciliação em prd (15/12/2026) | 66 competências e 961.886.788 linhas na silver, iguais do manifesto aos fatos da gold. Chave de 12 colunas sem repetição |
| Primeira atualização com `run_as` do SP em prd (17/12/2026) | 1min56s, sem erro: materialized views recalculadas uma vez, bronze sem releitura (em dev, 158.204.536 linhas reescritas na silver em 57 s) |
| Testes no CI | 134 (pytest), sem acesso ao Databricks nem à ANS |
| Benchmark do Genie | 12/12 só com as metric views, sem instruções; 12/12 com instruções e critério mais rígido, em dev e em prd |
| Verificações de chave e reconciliação | cerca de 6 min quando chega competência nova (recálculo completo, as duas em paralelo). `NO_OP` sem dado novo |

Completo x incremental, com o mesmo pipeline: carregar o histórico do zero levou de 45 a 48 min, e uma execução sem mudança na origem leva cerca de 1,2 min. O Auto Loader só lê arquivo novo, e as materialized views sem dado novo escolhem `NO_OP`. O tempo de uma competência nova entrando de forma incremental ainda não foi medido: será registrado na próxima publicação da ANS.

> **No ambiente corporativo**
> - **Benchmark contínuo:** a duração e o custo de cada execução, por tabela, sairiam do event log e de `custo_execucao_pipeline` para um painel de desempenho. Cada execução seria comparada com a sua linha de base (rotina, competência nova, republicação, full refresh), com alerta quando uma tabela trocar de incremental para `COMPLETE_RECOMPUTE` sem mudança de código.

## Custo

Custo tratado como requisito: as views do schema `custo_plataforma` ([custo/custo_plataforma.sql](custo/custo_plataforma.sql)) leem `system.billing.usage` e `system.billing.list_prices` e calculam o custo a **preço de lista, em USD**. No Free nada é cobrado; o número responde "quanto custaria". O dashboard **Custo da plataforma**, versionado no bundle, mostra visão geral, custo por execução do pipeline, armazenamento e projeção.

![Dashboard Custo da plataforma, página Visão geral](docs/img/custo_visao_geral.png)

| Recorte | Valor |
|---|---|
| Computação do workspace, 20/11 a 14/12/2026 | US$ 62,50 (65% SQL warehouse, 22% pipelines) |
| Execução de rotina do pipeline de prd | US$ 0,12 a 0,17 |
| Carga do histórico completo em prd | cerca de US$ 6 |
| Armazenamento padrão | US$ 0,023 por GB-mês, mesmo patamar do S3 Standard |
| Projeção mensal de prd em regime | pipeline cerca de US$ 1,50 · armazenamento US$ 4 a 6 · warehouse US$ 30 a 60, conforme o uso |

Os tipos de custo (DBU, armazenamento, operações, rede, serviços gerenciados), a diferença entre pagar só à Databricks no serverless e pagar Databricks + AWS (EC2 e S3) no clássico e os cenários de projeção estão em [docs/custo.md](docs/custo.md).

![Projeção mensal de prd: Databricks serverless x AWS com cluster clássico e S3](docs/img/custo_cenarios.png)

> **No ambiente corporativo**
> - **Duas faturas:** com compute clássico, o `system.billing` (DBU) se junta ao Cost and Usage Report da AWS (EC2, EBS, S3, NAT) pelas mesmas tags de centro de custo, domínio e ambiente.
> - **Rateio e controle:** `custom_tags` nos recursos e *budget policies* no serverless.
> - **Alerta de FinOps:** orçamento no console da conta Databricks, com aviso ao atingir 80% e 100%. Junto, um SQL Alert agendado sobre `custo_plataforma.custo_mensal` e `projecao_mensal`: dispara quando o mês corrente ou a projeção passa de um limite cadastrado em `parametros`, ou quando uma execução do pipeline custa muito acima da mediana (`custo_execucao_pipeline`). O destino é um webhook do canal de FinOps.
> - **Preço negociado:** o custo real usa o desconto do contrato; o preço de lista serve para comparar cenários.
> - **Acesso:** o dashboard de custo fica restrito ao grupo do AD de FinOps e da plataforma.

## Evolução do projeto

Este é o segundo projeto com os mesmos dados. O primeiro, [datalake-dashboard-ans](https://github.com/DalissonSilva/datalake-dashboard-ans), foi feito oito meses antes, com OCI, Snowflake e Streamlit, só para Alagoas. A comparação mostra o que mudou na forma de pensar a plataforma:

| Tema | Primeira versão | Esta versão |
|---|---|---|
| Escopo | Alagoas, desde 04/2019 | 27 UFs mais XX, desde 05/2021 |
| Código | Só o app no repositório; extração e transformação fora dele | Ingestão, pipeline, consumo, dashboard e CI/CD versionados |
| Entrega | Sem CI/CD, um único ambiente | PR, CI e CD, com dev e prd separados |
| Republicação da ANS | Não tratada: o mesmo mês mudava de valor | Versões na landing, versão vigente na silver |
| Estoque | Somado entre meses em alguns totais | Semiaditivo, documentado na medida |
| Médico e odonto | Somados | Cobertura no grão, nunca somada |
| Regra dos indicadores | No código de cada gráfico | Metric view única, com owner, steward, SLA, status e nível no Git, dicionário gerado e revisão por PR |
| Governança | Histórico de cargas simulado | Página de governança com execuções reais da ingestão, arquivos carregados, reconciliação e expectations do event log |
| Conferência | Manual, quando lembrada | Chave e reconciliação dentro do pipeline: número que não bate falha a atualização |
| Testes | Nenhum | 134 testes no CI a cada PR |
| Perguntas em linguagem natural | Nenhuma | Genie sobre a camada certificada: 12/12 no benchmark sem nenhuma instrução |
| Identidade e acesso | Usuário pessoal em tudo | Pipeline de prd como *service principal* sem segredo, metric views de um grupo e acesso sempre por grupo |

## Licença

Distribuído sob a licença MIT: o código pode ser usado, copiado, modificado e redistribuído, desde que o aviso de copyright e a licença sejam mantidos. É fornecido "como está", sem garantias.

Os dados são da ANS, publicados como dados abertos no [Portal Brasileiro de Dados Abertos](https://dados.gov.br/), e não fazem parte deste repositório: a ingestão os baixa direto da origem.
