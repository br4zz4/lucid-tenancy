---
title: lucid-tenancy — iteração por tenant sai da fachada (tenants, within, within_each)
status: proposed
created: 2026-11-30
updated: 2026-11-30
owner: "@oporpino"
certainty: high
---

# lucid-tenancy — iteração por tenant sai da fachada

> **TLDR**: `Lucid::Tenancy` deixa de ser `Enumerable`; a lista de tenants vira dado puro (`Lucid::Tenancy.tenants`, uma relation que não troca de schema) e entrar em tenants vira verbo explícito no model (`org.within { }`, `Organization.within_each { }` que continua nas falhas e `within_each!` que para no primeiro erro). Release 0.5.0, quebra de API.

Repo: `br4zz4/lucid-tenancy`. Consumidor conhecido: `brazza.tech/lunetamagica` (4 call sites, migrados fora desta spec).

# what

Como dev de um app com `lucid-tenancy`, quero ler a lista de tenants sem trocar de schema e entrar em cada tenant com um verbo explícito no model, escolhendo se uma falha para tudo ou segue para os próximos, para não depender de ~50 métodos de `Enumerable` na fachada com regras de troca de schema implícitas e diferentes entre si.

## API resultante

```ruby
Lucid::Tenancy.tenants                       # tenant_class.all: relation, sem order, sem trocar de schema
Lucid::Tenancy.tenants.where(active: true)   # encadeável como qualquer relation
Lucid::Tenancy.tenants.each { |org| }        # each do AR: só itera registros, NÃO troca de schema

org.within { Student.count }                 # == Lucid::Tenancy.with(tenant: org) { Student.count }

Organization.within_each { |org| Student.count }               # continua nas falhas; retorna {tenant => exceção}
Organization.where(active: true).within_each(batch_size: 100) { }
Organization.within_each.select { User.exists?(account_id: id) } # Enumerator: bloco roda dentro de cada tenant

Organization.within_each! { |org| }          # para no primeiro erro e levanta a exceção original
Organization.within_each!.map { |org| Student.count }
```

Semântica:

- `within_each` e `within_each!` são métodos de classe trazidos pelo concern `Lucid::Tenancy::Tenant`; funcionam no model e em qualquer relation dele, respeitando o escopo (`where`, `limit` etc.).
- Ambos carregam os tenants via `find_each` (ordem pela PK, em lotes) e repassam `batch_size:`, `start:` e `finish:`.
- Para cada tenant: entra no schema (como `Lucid::Tenancy.with`), roda o bloco com o tenant como argumento, restaura o schema anterior, inclusive em erro. Dentro do bloco, `Lucid::Tenancy.current` é o tenant.
- `within_each!` (com bloco): na primeira exceção, restaura o schema anterior e propaga a exceção original; os tenants seguintes não rodam. Retorna `nil`.
- `within_each` (com bloco): resgata `StandardError` de cada tenant, registra em `ActiveRecord::Base.logger` com nível `error` (identificador do tenant, classe e mensagem da exceção) e segue para o próximo. Retorna um `Hash{tenant => exceção}`, vazio quando nada falhou. Nunca levanta por falha de tenant. Exceções fora de `StandardError` (`Interrupt`, `SignalException`, `NoMemoryError`) propagam.
- Sem bloco, ambos retornam um `Enumerator` que preserva o escopo da relation de origem; o bloco de `map`/`select`/`find`/etc. roda dentro do tenant. No `within_each`, o tenant que falhou fica fora do resultado (e é logado); no `within_each!`, a exceção propaga.
- `Lucid::Tenancy.tenants` levanta `Error::TenantNotFound` quando não há model de tenant (comportamento atual de `tenant_class`).
- O `each` da relation não é sobrescrito.

Saem da fachada `Lucid::Tenancy`: `each`, `map`, `find`, `select`, `first`, `count`, `size`, `to_a` e todo o resto de `Enumerable` (o módulo `Lucid::Tenancy::Collection` é removido). Ficam `with`, `shared`, `set`, `current`, `current_scope`, `provision`, `drop`, `baseline`, `pending`, `pending?`, `health`, `migrate`, `provisioned?`, `dump_schemas`, `configuration`/`configure`, `tenant_class`, `primary_db_name`.

## out of scope

- Migrar os 4 call sites do lunetamagica (`lib/tasks/contract_templates.rake:15`, `app/ports/controllers/public/prospections_controller.rb:180`, `app/ports/controllers/public/nationalities_controller.rb:34`, `app/core/cases/account/list_schools.rb:9`): vira issue no lunetamagica, feita no bump da tag.
- Deprecation de `Lucid::Tenancy.each` e afins: quebra direta na 0.5.0 (pré-1.0, um consumidor conhecido).
- Migrations "tudo ou nada" (uma transação para shared + template + todos os tenants): spec própria, entrevistada depois desta. `Migrator` mantém o comportamento atual (para no primeiro erro, schemas anteriores já commitados).
- Rakes e `Migrator` continuando em falhas: continuam parando no primeiro erro.
- Order customizado em `within_each`: sempre pela PK (`find_each`).

## acceptance criteria

    Cenário: Lucid::Tenancy não é mais Enumerable
      Quando chamo Lucid::Tenancy.each, .map, .count ou .to_a
      Então levanta NoMethodError
      E Lucid::Tenancy não inclui Enumerable e a constante Lucid::Tenancy::Collection não existe

    Cenário: tenants é uma relation que não troca de schema
      Dado os tenants "alfa", "beta" e "gama" e o schema atual "alfa"
      Quando chamo Lucid::Tenancy.tenants.where.not(subdomain: "beta").to_a
      Então recebo "alfa" e "gama" como registros do model de tenant
      E o search_path continua o de "alfa" durante e depois da consulta
      E Lucid::Tenancy.tenants não tem order aplicado

    Cenário alternativo: tenants sem model de tenant
      Dado que não há config.tenant_model nem model incluindo Lucid::Tenancy::Tenant
      Quando chamo Lucid::Tenancy.tenants
      Então levanta Lucid::Tenancy::Error::TenantNotFound

    Cenário: each da relation não troca de schema
      Dado o schema atual compartilhado
      Quando chamo Lucid::Tenancy.tenants.each { current_schema }
      Então todo bloco roda no schema compartilhado

    Cenário: within entra no tenant do registro
      Dado o tenant "beta" com um aluno e o schema atual "alfa"
      Quando chamo beta.within { Student.count }
      Então o valor retornado é a contagem de "beta"
      E dentro do bloco Lucid::Tenancy.current == beta
      E depois o search_path volta para o de "alfa", inclusive quando o bloco levanta

    Cenário: within_each roda o bloco dentro de cada tenant, em ordem de PK
      Dado os tenants criados na ordem "zzz", "beta", "gama"
      Quando chamo Organization.within_each { |org| [org.subdomain, current_schema, Lucid::Tenancy.current] }
      Então os blocos rodam em "zzz", "beta", "gama", cada um no schema do próprio tenant, com current igual ao tenant
      E o retorno é {} e o schema anterior é restaurado

    Cenário: within_each respeita o escopo da relation e os lotes
      Quando chamo Organization.where.not(subdomain: "beta").within_each(batch_size: 1) { |org| }
      Então só "zzz" e "gama" são visitados
      E com start:/finish: só os tenants nesse intervalo de PK são visitados

    Cenário: within_each continua quando um tenant falha
      Dado que o bloco levanta RuntimeError("boom") em "beta"
      Quando chamo Organization.within_each { |org| ... }
      Então "zzz", "beta" e "gama" são visitados
      E o retorno é { beta => #<RuntimeError: boom> }
      E ActiveRecord::Base.logger recebe um error com "beta", "RuntimeError" e "boom"
      E nada é levantado e o schema anterior é restaurado

    Cenário alternativo: within_each não engole Interrupt
      Dado que o bloco levanta Interrupt em "beta"
      Quando chamo Organization.within_each { }
      Então Interrupt propaga, "gama" não roda e o schema anterior é restaurado

    Cenário: within_each! para no primeiro erro
      Dado que o bloco levanta RuntimeError("boom") em "beta"
      Quando chamo Organization.within_each! { |org| ... }
      Então levanta a mesma RuntimeError("boom")
      E "gama" não é visitado e o schema anterior é restaurado

    Cenário: within_each! sem erro
      Quando chamo Organization.within_each! { |org| }
      Então todos os tenants são visitados e o retorno é nil

    Cenário: Enumerator preserva escopo e roda o bloco dentro do tenant
      Dado que só "gama" tem o aluno "aluno de gama"
      Quando chamo Organization.where.not(subdomain: "zzz").within_each.select { Student.exists?(name: "aluno de gama") }
      Então recebo [gama]
      E Organization.within_each!.map { Student.count } devolve a contagem de cada tenant em ordem de PK

    Cenário alternativo: Enumerator do within_each pula o tenant que falhou
      Dado que o bloco levanta em "beta"
      Quando chamo Organization.within_each.map { |org| org.subdomain }
      Então recebo ["zzz", "gama"] e o erro de "beta" é logado

    Cenário: query cache não vaza entre tenants
      Dado ActiveRecord::Base.cache ligado
      Quando a mesma consulta roda em Organization.within_each { }
      Então cada tenant recebe o próprio resultado

    Cenário: Migrator lista schemas sem trocar de schema por tenant
      Quando rodo db:migrate com 3 tenants provisionados
      Então a lista de schemas vem de Lucid::Tenancy.tenants sem nenhum SET search_path para os tenants antes de migrar cada um
      E todos os tenants são migrados como antes

    Cenário: rake baseline sem identificador
      Quando rodo lucid:tenancy:baseline sem argumento
      Então faz baseline de todos os tenants vindos de Lucid::Tenancy.tenants

# why

`Lucid::Tenancy` faz `extend Collection` (`lib/lucid/tenancy.rb:44`), um `Enumerable` em que o bloco de cada elemento roda no schema do tenant. Isso pendura ~50 métodos na fachada, com regras de troca de schema implícitas e inconsistentes: `count` não troca, `count { }` troca, `to_a` não troca, `select { }` troca. O próprio gem paga o preço: `migrator.rb:111` faz `Lucid::Tenancy.map { |t| t.schema_name }`, trocando o `search_path` em cada tenant só para ler o nome do schema. Separar "a lista de tenants" (dado, relation) de "entrar num tenant" (verbo explícito no model) deixa a fachada com só as operações de tenancy (`with`, `set`, `provision`...), torna a troca de schema sempre visível no nome do método e dá ao chamador a escolha explícita entre parar no primeiro erro (`!`, como `save!`) ou seguir e receber as falhas.

# how

Regras: TDD (o tester escreve os testes a partir dos cenários, antes da implementação), minitest contra PostgreSQL real como o resto da gem, sem comentários explicativos, YARD nos métodos públicos, docs em inglês.

**Feature flag:** não. Gem: o PR 1 é aditivo; a quebra (PR 2) sai numa versão nova (0.5.0) que o consumidor adota ao trocar a tag.

**Telas:** sem telas.

**Staging:** `staging: none` (gem).

**Validação local:** só os arquivos de teste tocados, `bundle exec ruby -Itest <arquivo>`; a suíte completa roda no CI do PR (ubuntu e macOS).

## Desenho

- `Lucid::Tenancy.tenants` (`lib/lucid/tenancy.rb`): `tenant_class.all`.
- `Lucid::Tenancy::Tenant` (`lib/lucid/tenancy/tenant.rb`):
  - instância: `within(&block)` → `Lucid::Tenancy.with(tenant: self, &block)`.
  - `class_methods`: `within_each(batch_size: 1000, start: nil, finish: nil, &block)` e `within_each!(...)`. Capturam `all` (a relation com o escopo atual) antes de qualquer coisa; sem bloco, retornam `relation.enum_for(:within_each, ...)` / `enum_for(:within_each!, ...)` a partir da relation capturada, para que o `Enumerator` avaliado depois mantenha o escopo. Iteram com `relation.find_each(batch_size:, start:, finish:)` e envolvem cada `yield` em `Lucid::Tenancy.with(tenant:)`.
  - `within_each` resgata `StandardError` por tenant, loga em `ActiveRecord::Base.logger&.error("lucid-tenancy: tenant #{tenant.tenant_identifier} failed: #{e.class}: #{e.message}")` e acumula em `Hash`, que é o retorno. `within_each!` não resgata e retorna `nil`.
- `Migrator.each_scope` (`migrator.rb:111`): `Lucid::Tenancy.tenants.map(&:schema_name)`.
- Rake `lucid:tenancy:baseline` (`lib/tasks/lucid_tenancy.rake:28`): `Lucid::Tenancy.tenants.to_a`.
- Remove `lib/lucid/tenancy/collection.rb`, o `require` e o `extend Collection`.

## PR 1 — tenants, within e within_each (branch: `feat/tenant-iteration-1`, base: `main`)
**Entrega:** API nova aditiva; uso interno migrado para `tenants`. `Collection` ainda existe e continua funcionando.
**Arquivos:** Modify `lib/lucid/tenancy.rb` (`tenants`), `lib/lucid/tenancy/tenant.rb` (`within`, `within_each`, `within_each!`), `lib/lucid/tenancy/migrator.rb` (linha 111), `lib/tasks/lucid_tenancy.rake` (linha 28) — Test (tester): Create `test/lucid/tenancy/tenants_test.rb` (cenários de `tenants`, `each` da relation, sem model), `test/lucid/tenancy/within_test.rb` (cenários de `within`, `within_each`, `within_each!`, Enumerator, lotes, logger, `Interrupt`); Modify `test/lucid/tenancy/migrator_test.rb` (sem `SET search_path` por tenant ao listar schemas), `test/lucid/tenancy/rake_tasks_test.rb` (baseline sem argumento) — Docs: esta spec já commitada.
**Passos:** tester escreve os testes (vermelhos) → implementação mínima → verdes → commit `feat: add tenants, within and within_each`
**Pronto para prod:** só adiciona API; o comportamento do `Migrator` e do rake é o mesmo, com menos trocas de schema.
**Valida:** `bundle exec ruby -Itest test/lucid/tenancy/tenants_test.rb && bundle exec ruby -Itest test/lucid/tenancy/within_test.rb && bundle exec ruby -Itest test/lucid/tenancy/migrator_test.rb && bundle exec ruby -Itest test/lucid/tenancy/rake_tasks_test.rb`

## PR 2 — remove Collection, docs e release 0.5.0 (branch: `feat/tenant-iteration-2`, base: `feat/tenant-iteration-1`)
**Entrega:** `Lucid::Tenancy` deixa de ser `Enumerable`; docs, CHANGELOG e versão 0.5.0.
**Arquivos:** Delete `lib/lucid/tenancy/collection.rb` — Modify `lib/lucid/tenancy.rb` (remove `require` e `extend Collection`), `lib/lucid/tenancy/version.rb` (0.4.0 → 0.5.0) — Test (tester): Delete `test/lucid/tenancy/collection_test.rb`; Create `test/lucid/tenancy/facade_test.rb` (cenário "não é mais Enumerable"); Modify `test/lucid/tenancy/query_cache_test.rb:64` (`Organization.within_each`) e qualquer outro teste que use `Lucid::Tenancy.each`/`to_a`/`count` (`grep -rnE "Lucid::Tenancy\.(each|map|find|select|first|count|size|to_a)([^_a-z]|$)" test lib`) — Docs: `CHANGELOG.md`, `README.md:30`, `docs/switching.md` (seção "Enumerable" vira "Entering tenants"), `docs/tenant-model.md` (`within`, `within_each`, `within_each!`), `docs/migrating-from-hotel.md:9`, `docs/decisions.md:29` (vocabulário: `each` → `tenants`, `within`, `within_each`).
**Passos:** tester ajusta/remove testes (o de fachada fica vermelho) → remove `Collection` → verdes → docs → commit `feat!: remove Enumerable from Lucid::Tenancy` → tag `v0.5.0` após merge.
**CHANGELOG `## 0.5.0`:** lista `tenants`, `within`, `within_each`, `within_each!` e a remoção, com "Upgrading from 0.4.0" em tabela antes → depois:

| 0.4.0 | 0.5.0 |
|---|---|
| `Lucid::Tenancy.each { \|t\| ... }` | `Organization.within_each! { \|t\| ... }` (para no erro, como antes) ou `within_each` (segue e retorna as falhas) |
| `Lucid::Tenancy.map/select/find { ... }` | `Organization.within_each!.map/select/find { ... }` |
| `Lucid::Tenancy.to_a` / `.count` / `.size` | `Lucid::Tenancy.tenants.to_a` / `.count` / `.size` |
| `Lucid::Tenancy.with(tenant: org) { }` | continua; `org.within { }` é o atalho |

**Pronto para prod:** sem a nova tag o consumidor não muda; com a tag, a tabela de upgrade cobre todos os usos removidos.
**Valida:** `bundle exec ruby -Itest test/lucid/tenancy/facade_test.rb && bundle exec ruby -Itest test/lucid/tenancy/query_cache_test.rb && ! grep -rnE "Lucid::Tenancy\.(each|map|find|select|first|count|size|to_a)([^_a-z]|$)" lib test README.md docs/*.md` (o `CHANGELOG.md` fica de fora: a tabela de upgrade cita a API antiga de propósito)

## Pós-merge
- Builder abre issue no `brazza.tech/lunetamagica` (`br4zz4:issue`) listando os 4 call sites e a troca sugerida (`list_schools.rb:9` usa `select` com bloco dentro do tenant → `Organization.within_each!.select { ... }`).

## SEQUENCE
1. #<pr1> — tenants, within e within_each
2. #<pr2> — remove Collection e release 0.5.0
Merge in this order: #<pr1> #<pr2>

# definition of done

- [ ] Todo cenário de "acceptance criteria" foi validado (automatizado ou verificado com comando exato)
- [ ] Testes automáticos passando — testes tocados verdes localmente e CI do PR verde (ubuntu e macOS); a suíte completa roda só no CI
- [ ] Toda task do "how" executada
- [ ] Documentação atualizada (`CHANGELOG.md`, `README.md`, `docs/switching.md`, `docs/tenant-model.md`, `docs/migrating-from-hotel.md`, `docs/decisions.md`)
- [ ] Staging: `staging: none` (gem)
- [ ] Cada PR da sequência validado isoladamente (build e testes verdes sem os PRs seguintes)
- [ ] Último PR liga a funcionalidade e remove código temporário (`Collection` removido, tag `v0.5.0` publicada)
- [ ] Fachada sem `Enumerable` e sem `Collection` (`test/lucid/tenancy/facade_test.rb`)
- [ ] `tenants` é relation sem order, não troca de schema, `each` do AR intacto e `TenantNotFound` sem model (`test/lucid/tenancy/tenants_test.rb`)
- [ ] `within` entra no tenant, retorna o valor do bloco e restaura em erro (`test/lucid/tenancy/within_test.rb`)
- [ ] `within_each` em ordem de PK, com escopo, `batch_size`/`start`/`finish`, continua nas falhas, retorna `{tenant => exceção}`, loga `error` e não engole `Interrupt` (`test/lucid/tenancy/within_test.rb`)
- [ ] `within_each!` para no primeiro erro com a exceção original e retorna `nil` sem erro (`test/lucid/tenancy/within_test.rb`)
- [ ] Enumerator de `within_each`/`within_each!` preserva escopo, roda o bloco no tenant e pula o tenant que falhou no `within_each` (`test/lucid/tenancy/within_test.rb`)
- [ ] Query cache não vaza entre tenants no `within_each` (`test/lucid/tenancy/query_cache_test.rb`)
- [ ] `Migrator` lista schemas via `tenants` sem `SET search_path` por tenant (`test/lucid/tenancy/migrator_test.rb`)
- [ ] `lucid:tenancy:baseline` sem argumento usa `tenants` (`test/lucid/tenancy/rake_tasks_test.rb`)
- [ ] Nenhum uso de `Lucid::Tenancy.each/map/find/select/first/count/size/to_a` em `lib`, `test`, `README.md` e `docs/*.md` (grep do PR 2 vazio)
- [ ] Issue aberta no lunetamagica com os 4 call sites
- [ ] Banner `FINISHED` impresso como última saída (`br4zz4:finish`, Step 7), só com todos os itens acima marcados

## documentation

- `CHANGELOG.md`: seção `## 0.5.0` com tabela de upgrade.
- `README.md`: exemplo da linha 30 com `within_each`.
- `docs/switching.md`: seção "Enumerable" substituída por "Entering tenants" (`tenants`, `within`, `within_each`, `within_each!`).
- `docs/tenant-model.md`: métodos de instância e de classe do concern.
- `docs/migrating-from-hotel.md`: `Hotel.guests.each` → `Organization.within_each!`.
- `docs/decisions.md`: vocabulário atualizado.
