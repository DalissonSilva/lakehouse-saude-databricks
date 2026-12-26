## Indicador

<!-- Medida ou dimensão nova, ou mudança de fórmula. Coluna nova na gold vai antes, em PR de engenharia. -->

- **Nome técnico e de exibição:**
- **Pergunta de negócio que responde:**
- **Regra em português** (o que entra e o que fica fora):
- **O que muda no número** (antes e depois, numa competência conhecida):

## Governança

- **Owner, steward, SLA:** <!-- padrão da metric view ou exceção em tags.yml -->
- **Nível:** <!-- estrategico, tatico ou operacional -->
- **Status:** <!-- medida nova entra em_validacao; vira oficial com o aceite do owner -->

## Validação em dev

- [ ] `python governanca/glossario.py` (atualiza o dicionário)
- [ ] `python consumo/aplicar_metric_views.py --catalogo saude_dev`: 0 divergências
- [ ] `python governanca/aplicar_tags.py --catalogo saude_dev`
- [ ] Número conferido com uma fonte conhecida
- [ ] Aceite do owner da regra
