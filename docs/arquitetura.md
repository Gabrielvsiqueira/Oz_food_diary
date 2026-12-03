# Arquitetura — Entregas 2 e 3

Documento de decisões de arquitetura do Oz para as fases de banco de dados,
autenticação, API externa e recursos nativos. Nada aqui está implementado
ainda; serve de referência para a implementação e para o relatório.

> **Status:** Entregas 2 e 3 implementadas. A [Publicação](#10-publicação) é
> a fase atual; a [Monetização](#11-monetização) começa pelo banner do AdMob, e
> a [Visão futura](#12-visão-futura) fica para depois.

---

## Sumário

1. [Requisitos das entregas](#1-requisitos-das-entregas)
2. [Visão geral](#2-visão-geral)
3. [Decisões e justificativas](#3-decisões-e-justificativas)
4. [Modelo de dados](#4-modelo-de-dados)
5. [Sincronização offline-first](#5-sincronização-offline-first)
6. [Autenticação e sessão](#6-autenticação-e-sessão)
7. [Leitura de código de barras](#7-leitura-de-código-de-barras)
8. [Lembretes de refeição](#8-lembretes-de-refeição)
9. [Evolução de peso e histórico de metas](#9-evolução-de-peso-e-histórico-de-metas)
10. [Publicação](#10-publicação)
11. [Monetização](#11-monetização)
12. [Visão futura](#12-visão-futura)
13. [Ordem de implementação](#13-ordem-de-implementação)
14. [Novas dependências](#14-novas-dependências)

---

## 1. Requisitos das entregas

| Entrega | Requisito                                                                 | Como o Oz atende                                                          |
| ------- | ------------------------------------------------------------------------- | ------------------------------------------------------------------------- |
| **2**   | Integração com banco de dados (online ou offline)                         | SQLite local (drift) + Postgres no Supabase, sincronizados                |
| **2**   | Autenticação protegendo o acesso às funcionalidades                       | Supabase Auth (e-mail/senha e Google) com regras de acesso por usuário    |
| **3**   | API externa via HTTP **ou** Cloud/Lambda Functions                        | API HTTP da Open Food Facts, consultada pelo app pelo código de barras    |
| **3**   | Recursos nativos que façam sentido para o app                             | Câmera (código de barras e foto da refeição), galeria e notificações locais (lembretes) |

---

## 2. Visão geral

```mermaid
flowchart TB
    subgraph App[App Flutter]
        UI[Pages / Widgets] --> C[Controllers]
        C --> R[Repositories]
        R --> DB[(SQLite local<br/>drift)]
        S[SyncService] <--> DB
        CAM[Câmera<br/>mobile_scanner] --> R
        N[Notificações locais] -.-> C
    end

    subgraph Supabase
        AUTH[Auth]
        PG[(Postgres<br/>+ RLS)]
    end

    OFF[Open Food Facts]

    S <-->|HTTPS + JWT| PG
    R -->|login / refresh| AUTH
    R -->|HTTPS: código de barras| OFF
```

**A UI só lê e grava no SQLite local.** Toda gravação é instantânea e
funciona offline; o `SyncService` envia e recebe mudanças do servidor em
segundo plano. A interface `Repository` continua sendo a fronteira: os
controllers não sabem se o dado veio do disco ou da rede.

---

## 3. Decisões e justificativas

| Decisão                         | Escolha                                      | Por quê                                                                                                          |
| ------------------------------- | -------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| Banco local                     | **SQLite com drift**                         | Funciona offline, UI responde na hora, busca local rápida; drift dá tipagem, migrations e streams       |
| Backend                         | **Supabase**                                 | Postgres relacional (mesmo formato do SQLite local), Auth e Edge Functions inclusos, sem lock-in (Postgres comum) |
| Alternativas descartadas        | Firebase; backend próprio                    | Firestore é NoSQL e já tem cache offline próprio (SQLite ficaria redundante); backend próprio aumenta risco de falha, deploy e segurança para um dev só |
| Sincronização                   | **Implementação própria**                    | Dados são de um único usuário, conflitos são raros; simples de explicar; evita mais um serviço (ex.: PowerSync)  |
| Conflitos                       | **Última edição vence** (por `updated_at`)   | Só acontece se o mesmo usuário editar o mesmo registro em dois aparelhos offline                                 |
| IDs                             | **UUID gerado no app**                       | Registro criado offline já tem ID definitivo; reenvios caem na mesma linha                                       |
| Idempotência                    | **PK + constraints únicas + upsert**         | Reenvio da fila nunca duplica; `UNIQUE` em chaves naturais cobre duplicatas com IDs diferentes                   |
| Exclusão                        | **Soft delete** (`deleted_at`)               | A exclusão precisa chegar aos outros aparelhos                                                                   |
| Catálogo de alimentos           | **Tabelas do IBGE (POF 2008-2009), embarcadas no app** | 1.566 alimentos, ~580 KB; busca funciona offline. Ver [Catálogo de alimentos](#catálogo-de-alimentos)              |
| Enums no Postgres               | **`text` + `CHECK`**                         | Mais fácil acrescentar valores que `CREATE TYPE ... AS ENUM`                                                     |
| Leitura nas regras de acesso    | **Função `can_read_user(target)`**           | Hoje só compara com `auth.uid()`; na [plataforma para nutricionistas](#plataforma-para-nutricionistas) basta trocar a função, sem reescrever as policies |

> **Sobre escala:** um contador de calorias gera pouca carga. Com 10 mil
> usuários ativos/dia, ~5 refeições de ~3 alimentos cada, são ~150 mil linhas
> novas por dia — trivial para um Postgres gerenciado. Como o app é
> offline-first, uma queda do servidor não interrompe o uso. Os riscos reais
> são segurança (RLS), limites do plano gratuito (o projeto **pausa após
> ~1 semana sem uso**) e manutenção.

---

## 4. Modelo de dados

### Colunas comuns

Toda tabela de dados do usuário tem:

| Coluna              | Tipo          | Origem   | Uso                                                                  |
| ------------------- | ------------- | -------- | -------------------------------------------------------------------- |
| `id`                | `uuid` PK     | App      | Identidade do registro, igual no aparelho e no servidor              |
| `user_id`           | `uuid`        | App      | Dono do registro; base das regras de acesso (RLS)                    |
| `created_at`        | `timestamptz` | App      | Data de criação                                                      |
| `updated_at`        | `timestamptz` | App      | Decide qual edição vence num conflito                                |
| `deleted_at`        | `timestamptz` | App      | Exclusão lógica; `null` = ativo                                      |
| `server_updated_at` | `timestamptz` | Servidor | Preenchido por trigger com `now()`; cursor do "o que mudou desde X?" |

> **Por que duas datas de atualização?** O cursor de download usa o relógio
> do **servidor**. Se usasse o do celular, uma edição feita offline ontem e
> enviada hoje teria data antiga e nunca seria baixada pelos outros
> aparelhos. O `updated_at` do app serve só para resolver conflitos.

### Tabelas do servidor (Postgres)

```sql
-- Perfil: id é o próprio usuário do Auth
profiles (
  id              uuid PK REFERENCES auth.users,
  name            text NOT NULL,
  goal            text NOT NULL CHECK (goal IN ('lose','maintain','gain')),
  gender          text NOT NULL CHECK (gender IN ('male','female')),
  birth_date      date NOT NULL,  -- estimada a partir da idade informada
  activity_level  text NOT NULL CHECK (activity_level IN
                    ('sedentary','light','moderate','heavy','athlete')),
  height_cm       numeric NOT NULL CHECK (height_cm BETWEEN 100 AND 250),
  -- + colunas comuns (exceto user_id, que é o próprio id)
)

-- Histórico de metas: a meta vigente é a de maior effective_from <= hoje
nutrition_goals (
  calories        int     NOT NULL CHECK (calories > 0),
  carbs_g         numeric NOT NULL CHECK (carbs_g >= 0),
  protein_g       numeric NOT NULL CHECK (protein_g >= 0),
  fat_g           numeric NOT NULL CHECK (fat_g >= 0),
  effective_from  date    NOT NULL,
  UNIQUE (user_id, effective_from)
)

-- Peso: uma medição por dia; o peso atual é a mais recente
weight_entries (
  measured_on     date    NOT NULL,
  weight_kg       numeric NOT NULL CHECK (weight_kg BETWEEN 30 AND 300),
  UNIQUE (user_id, measured_on)
)

meals (
  type            text NOT NULL CHECK (type IN
                    ('breakfast','lunch','dinner','snack')),
  eaten_at        timestamptz NOT NULL,
  local_date      date NOT NULL   -- dia no fuso do usuário; agrupa a Home
)

meal_items (
  meal_id         uuid NOT NULL REFERENCES meals ON DELETE CASCADE,
  food_id         text NULL,   -- sem FK: o catálogo vive no app
  position        int  NOT NULL,
  -- cópia do alimento: correções na base não alteram o histórico
  food_name       text    NOT NULL,
  food_emoji      text    NOT NULL,   -- sem uso desde a versão 5 do app (vazio)
  kcal_100g       numeric NOT NULL,
  carbs_100g      numeric NOT NULL,
  protein_100g    numeric NOT NULL,
  fat_100g        numeric NOT NULL,
  portion_unit    text    NOT NULL,
  portion_grams   numeric NOT NULL CHECK (portion_grams > 0),
  quantity        numeric NOT NULL CHECK (quantity > 0)
)

-- Catálogo: público (owner_id null) ou criado pelo usuário
foods (
  id              text PK,            -- 'ibge-…' no catálogo; uuid nos custom
  source          text NOT NULL CHECK (source IN ('ibge','off','custom')),
  source_ref      text NULL,          -- código no IBGE ou na OFF
  barcode         text NULL UNIQUE,
  owner_id        uuid NULL REFERENCES auth.users,
  name            text NOT NULL,
  kcal_100g       numeric NOT NULL,
  carbs_100g      numeric NOT NULL,
  protein_100g    numeric NOT NULL,
  fat_100g        numeric NOT NULL,
  UNIQUE (source, source_ref)
)

food_portions (
  food_id         text NOT NULL REFERENCES foods ON DELETE CASCADE,
  unit            text NOT NULL,      -- PortionUnit, + 'serving' (porção da embalagem)
  grams           numeric NOT NULL CHECK (grams > 0),
  position        int  NOT NULL,      -- ordem de exibição; a primeira é a sugerida
  PRIMARY KEY (food_id, unit, grams)
)
```

Observações:

- **ID dos itens:** UUID v5 de `meal_id` + `position`. Editar a refeição
  reaproveita as mesmas linhas; itens que sobram de uma versão maior viram
  exclusões lógicas.
- `meal_items.user_id` é redundante com `meals.user_id` de propósito: a regra
  de acesso fica direta, sem subconsulta.
- `profiles` perde a coluna de peso; o peso atual vem de `weight_entries`.
- `DailyLog` **não vira tabela**: é o agrupamento de `meals` por `local_date`.
  Guardar o dia local evita que uma refeição das 23h caia no dia seguinte por
  causa do fuso.
- Novo valor em `PortionUnit`: `serving` (porção informada na embalagem, vinda
  da Open Food Facts).

### Regras de acesso (RLS)

A leitura de dados do usuário passa sempre por uma função, para que o acesso
possa ser ampliado no futuro sem reescrever as policies:

```sql
create function can_read_user(target uuid) returns boolean
  language sql stable security definer
  as $$ select target = auth.uid() $$;
```

| Tabela                                                                        | Leitura                               | Escrita                                  |
| ----------------------------------------------------------------------------- | ------------------------------------- | ---------------------------------------- |
| `profiles`                                                                    | `can_read_user(id)`                   | `id = auth.uid()`                        |
| `nutrition_goals`, `weight_entries`, `meals`, `meal_items`                    | `can_read_user(user_id)`              | `user_id = auth.uid()`                   |
| `foods`, `food_portions`                                                      | Não existem no servidor por enquanto: o catálogo e os produtos lidos ficam só no aparelho (ver seção 7) | — |

### Banco local (drift)

As mesmas tabelas (`lib/database/tables.dart`), com as diferenças:

| Item                 | Local                                                                                       |
| -------------------- | ------------------------------------------------------------------------------------------- |
| `user_id`            | **Não existe**: o banco local só guarda dados de um usuário (apagado no logout); o envio preenche com `auth.uid()` |
| `is_dirty` (bool)    | Linha alterada localmente e ainda não enviada                                               |
| `server_updated_at`  | Guardado como veio do servidor (não é gerado localmente)                                    |
| Datas sem horário    | Texto `AAAA-MM-DD` (`DateOnlyConverter`), imune a fuso; ordena corretamente como texto     |
| Timestamps           | Texto ISO-8601 (`store_date_time_values_as_text`), com milissegundos                        |
| `foods.search_name`  | Nome e palavras-chave, minúsculos e sem acentos; a busca usa `LIKE '%termo%'` para cada palavra |
| `sync_state`         | Tabela de uma linha com o último `server_updated_at` recebido (etapa 3)                     |
| `meal_photos`        | Foto de cada refeição (nome do arquivo); **só local**, não sincroniza                      |
| `reminder_settings`  | Horário e liga/desliga de cada lembrete; **só local**, não sincroniza                       |
| Seed                 | Catálogo em `assets/data/foods.json`, inserido quando o banco é criado e na migração para a versão 5 |

> **Busca:** com cerca de 1.500 alimentos, `LIKE` numa coluna já
> normalizada é rápido e mantém o comportamento atual (encontra "rroz" em
> "Arroz"). FTS5 só busca por início de palavra; fica como opção se o
> catálogo crescer muito.

### Catálogo de alimentos

| Fonte | Uso | Licença |
| --- | --- | --- |
| **IBGE**, POF 2008-2009: *Tabelas de Composição Nutricional dos Alimentos Consumidos no Brasil*, 2011 (Tabela 1) | Energia, proteína, gordura e carboidrato por 100 g de 1.121 alimentos, em cada preparo (cru, cozido, frito, ao molho…) | Publicação pública do IBGE, citando a fonte |
| **IBGE**, POF 2008-2009: *Tabela de Medidas Referidas para os Alimentos Consumidos no Brasil*, 2011 | Medidas caseiras (unidade, fatia, concha, copo…) em gramas e a medida padrão de cada alimento | Publicação pública do IBGE, citando a fonte |
| ~~TACO~~ 4ª ed. (NEPA/UNICAMP) | **Substituída** pelo IBGE na versão 5 do banco local | Reprodução permitida citando a fonte |
| ~~TBCA~~ (USP/FoRC) | **Não usada** | O site proíbe reprodução e alteração do material, e uso comercial exige autorização dos coordenadores |

- **Por que o IBGE no lugar da TACO:** a TACO tem 592 alimentos, quase todos
  ingredientes (228 crus) e só 119 com medida caseira; faltavam pratos e
  produtos comuns (pizza, pão de queijo, sushi, granola, iogurte natural,
  pasta de amendoim). A tabela do IBGE foi feita a partir do que os
  brasileiros dizem comer, usa principalmente os valores da própria TACO e
  traz 1.566 alimentos no Oz, 1.545 com medidas caseiras.
- `tool/food_catalog/build_catalog.py` gera `assets/data/foods.json` a partir
  das planilhas oficiais (`ibge_composicao_tab01.zip` e
  `ibge_medidas_bd.zip`, baixadas do FTP do IBGE sem alteração). Como estão
  em `.xls`, o script precisa do pacote `xlrd`.
- **Preparos:** o IBGE só muda os valores quando o preparo muda a composição
  (fritura, molho, sopa). Os preparos com os mesmos valores do preparo base
  viram **um alimento só** ("Ovo de galinha"), e os nomes deles entram como
  palavras de busca (`keywords`): "ovo cozido" encontra "Ovo de galinha". Os
  outros ganham nome próprio, com o preparo no gênero do alimento ("Banana,
  frita", "Ovo de galinha, frito").
- **Medidas caseiras:** a medida padrão do IBGE é a sugerida (fatia para
  pizza, concha para feijão, unidade para pão), seguida de até quatro
  outras. Pratos, garrafas e medidas vagas (punhado, garfada) ficam de fora,
  e as colheres têm limite de gramas, porque algumas medidas do IBGE foram
  estimadas a partir de outras e saíram absurdas (colher de chá de 110 g).
- **Nomes regionais:** uma lista curta de apelidos entra nas palavras de
  busca ("pão francês" encontra "Pão de sal").
- **Fora do catálogo:** os 9 alimentos sem calorias informadas (adoçantes e
  refrigerantes diet/light). Nos macros, "-" (valor ausente) vale zero, como
  o "NA" da TACO (carboidrato da carne, gordura do açúcar).
- **Correção:** o código 8500904 aparece como "Lasanha pronta light" na
  tabela de composição, mas é a lasanha comum (a tabela de medidas o chama de
  "LAZANHA", e o light é o 8508004).
- **Migração (versão 5):** apaga os alimentos `source = 'taco'` e as medidas
  deles e insere o catálogo do IBGE (`source = 'ibge'`, id
  `ibge-{código}-{preparo}`). As refeições não mudam, porque cada item guarda
  uma cópia do alimento; os produtos do código de barras ficam.
- **Sem emoji:** a TACO e o IBGE não têm imagem dos alimentos, e adivinhar o
  emoji pelo nome errava muito (macaxeira com maçã, carne de soja com bife).
  No lugar, a busca, os itens da refeição e o painel de quantidade mostram
  uma **barra de macros**: quanto das calorias vem de carboidrato, proteína
  e gordura (4, 4 e 9 kcal por grama), calculada dos próprios valores. Nas
  bebidas alcoólicas, as calorias que os macros não explicam (ao menos 25% e
  10 kcal a cada 100 g) aparecem como **álcool**; sem nada para dividir
  (café, chá, refrigerante zero), a barra não aparece. A
  coluna `meal_items.food_emoji` fica vazia até a próxima migração do
  Supabase, porque o servidor ainda a exige.
- **Busca:** primeiro os alimentos que o usuário mais registrou, depois os
  que começam pela palavra buscada ("Ovo de galinha" antes de "Ovomaltine" e
  de "Arroz com ovo") e, por fim, os de nome mais curto.
- O crédito das fontes aparece no fim da lista da busca de alimentos.

---

## 5. Sincronização offline-first

### Gravação local

1. O repositório grava no SQLite com `updated_at = agora` e `is_dirty = true`.
2. A UI atualiza na hora (streams do drift).
3. O `SyncService` é agendado para rodar alguns segundos depois.

Usar `is_dirty` em vez de uma fila de operações faz com que cinco edições
offline da mesma refeição subam **uma vez**, com o estado final, sem depender
da ordem das operações.

### Envio (push)

```mermaid
sequenceDiagram
    participant App as SyncService
    participant DB as SQLite
    participant PG as Postgres

    App->>DB: linhas com is_dirty = true
    App->>PG: rpc push_changes(jsonb)
    Note over PG: uma transação:<br/>upsert de cada tabela<br/>ON CONFLICT (id) DO UPDATE<br/>WHERE excluded.updated_at > atual.updated_at
    PG-->>App: ok
    App->>DB: is_dirty = false (só se updated_at não mudou nesse meio-tempo)
```

- **Uma transação por envio.** Refeição e itens sobem juntos; nunca aparece uma
  refeição sem itens em outro aparelho.
- **Idempotente.** Se a resposta se perder e o app reenviar, o `ON CONFLICT`
  cai na mesma linha.
- **Edição antiga não sobrescreve nova.** O `WHERE excluded.updated_at > ...`
  ignora reenvios desatualizados.
- **Duplicatas com IDs diferentes.** Para registros com chave natural
  (`weight_entries`, `nutrition_goals`), o ID é um **UUID v5 derivado de
  `user_id` + data**. Dois aparelhos que registram o peso do mesmo dia offline
  geram o mesmo ID, e o conflito é resolvido pela PK.

- **O dono vem da sessão.** A função usa `auth.uid()` como `user_id` e roda
  com as permissões de quem chama, então a RLS continua valendo: um usuário
  não consegue gravar nem sobrescrever linhas de outro.
- Migration: `supabase/migrations/20261028000000_push_changes.sql`.

### Download (pull)

1. `SELECT ... WHERE server_updated_at > :cursor - 5 min` em cada tabela do
   usuário, filtrando pelo dono (`user_id`, ou `id` em `profiles`), em ordem de
   `server_updated_at` e `id`, em páginas de 500.
2. Para cada linha recebida: se a linha local estiver `is_dirty` e tiver
   `updated_at` maior, mantém a local (ela sobe no próximo push). Se já tiver
   o mesmo `server_updated_at`, ignora. Senão, aplica com `is_dirty = false`.
3. Atualiza o cursor em `sync_state` com o maior `server_updated_at` recebido.

A **margem de 5 minutos** cobre uma transação que começou antes da última
busca (o `now()` do Postgres é o início da transação) mas só terminou depois
dela. As linhas repetidas pela margem são ignoradas no passo 2.

O filtro pelo dono importa para a futura plataforma de nutricionistas: com
`can_read_user` liberando pacientes, o aparelho do nutricionista não baixaria
os dados deles para o próprio diário.

### Quando o sync roda

- Ao abrir o app e após o login.
- Quando a conexão volta (`connectivity_plus`) e quando o app volta para a
  tela.
- 3 segundos após cada gravação local (debounce), para juntar edições
  seguidas num envio só.
- Ao puxar a lista da Home para baixo.
- Antes do logout (ver abaixo).

Só roda uma sincronização por vez: um pedido no meio de outra espera por
ela, e uma gravação feita durante o envio sobe logo em seguida.

### Implementação

| Peça | Papel |
| ---- | ----- |
| `SyncService` (`lib/services`) | Push e pull. As tabelas têm os mesmos nomes e colunas nos dois lados (só os `*_100g` dos itens mudam), então a conversão é a mesma para todas. |
| `SyncRemote` / `SupabaseSyncRemote` (`lib/repositories`) | Chamada à função `push_changes` e leitura das tabelas; falhas viram `SyncOfflineFailure` ou `SyncServerFailure`. |
| `SyncController` (`lib/controllers`) | Gatilhos, estado (`idle`, `syncing`, `offline`, `failed`), registros pendentes e parada no logout. |
| `sync_state` (drift, versão 2 do banco) | Cursor do pull por tabela; só existe no aparelho. |

**Na tela:**
- O Perfil mostra o estado da sincronização: "Tudo sincronizado", "X
  alterações aguardando envio", "Sem conexão" ou "Não foi possível
  sincronizar". Tocar sincroniza na hora.
- A Home sincroniza ao ser puxada para baixo.

**Entrar em outro aparelho:** depois do login, o app baixa os dados antes de
decidir a próxima tela. Se a conta já tem perfil, vai direto para a Home; o
onboarding fica só para contas novas. Se o download falhar e não houver
perfil, o app avisa e não abre o onboarding, porque ele criaria um perfil
por cima do que já está na conta.

---

## 6. Autenticação e sessão

```mermaid
flowchart TD
    Open[App abre] --> Has{Sessão salva?}
    Has -->|Não| Welcome[Boas-vindas / Login]
    Has -->|Sim| Profile{Perfil neste aparelho?}
    Profile -->|Não| Onboarding[Onboarding sem 'Crie sua conta']
    Profile -->|Sim| Main[Main — funciona offline]
    Main --> Online{Online?}
    Online -->|Sim| Refresh[Renova token]
    Refresh -->|ok| Sync[Sync]
    Refresh -->|recusado: conta excluída,<br/>senha trocada| Logout
    Online -->|Não| Main
```

- **Login offline:** a tela de entrada verifica se **existe uma sessão salva**,
  e não se o token de acesso (~1 h) ainda é válido. Um usuário que já fez login
  continua usando o app e registrando refeições sem internet. O token é
  renovado quando a rede volta.
- **O primeiro login exige internet.**
- **Armazenamento da sessão:** `flutter_secure_storage` (Keychain no iOS,
  Keystore no Android), no lugar do SharedPreferences padrão do Supabase.
- **Provedores:** e-mail/senha e Google. O Google usa o login nativo
  (`google_sign_in`) e entrega o ID token ao Supabase
  (`signInWithIdToken`), sem abrir navegador.
- **Confirmação de e-mail desligada** no Supabase por enquanto: o cadastro já
  entra no app. Ligar antes de publicar exige uma tela "confirme seu e-mail".
- **Onboarding:** a tela "Crie sua conta" cria a conta de verdade; as
  respostas viram o primeiro `profiles`, `nutrition_goals` e `weight_entries`,
  com o id do usuário do Auth.
- **Entrar sem perfil no aparelho:** o app baixa os dados da conta primeiro
  (seção 5). Se não houver perfil (conta nova pelo Google), pede o
  onboarding, pulando "Crie sua conta"; o nome vem da conta.
- **Sessão encerrada pelo servidor** (senha trocada, conta excluída em outro
  aparelho): o app apaga os dados locais e volta para as boas-vindas com um
  aviso.
- **Excluir conta** (exigência da App Store): botão no Perfil chama a função
  `delete_account()`, que apaga o usuário do Auth; os dados vão junto em
  cascata. Exige internet.
- **Sem Supabase configurado no build**, o app usa a sessão local
  (`LocalSessionRepository`) com a conta de demonstração: útil para
  desenvolver e para os testes.
- Configuração passo a passo: [`docs/configuracao-supabase.md`](configuracao-supabase.md).

### Logout

1. Confirma a saída ("Seus dados ficam salvos na sua conta…").
2. Tenta sincronizar, com um indicador "Enviando seus dados…".
3. Se ainda houver linhas `is_dirty` (ex.: sem internet), avisa:
   *"X alterações ainda não foram enviadas para sua conta. Se sair agora,
   elas serão perdidas."* O usuário escolhe entre cancelar e **sair mesmo
   assim** (decisão: avisar e deixar sair, sem prender o usuário no app).
4. Para a sincronização em andamento, para ela não gravar mais nada.
5. Apaga as **tabelas do usuário** e `sync_state`. O catálogo fica, pois é
   igual para todos.
6. Cancela os lembretes agendados (Entrega 3).

O motivo de apagar é **privacidade**: outra pessoa pode entrar no mesmo
aparelho, e os dados de usuários diferentes não podem se misturar.

---

## 7. Leitura de código de barras

```mermaid
flowchart TD
    Scan[Câmera lê o código<br/>ou o usuário digita] --> Local{Existe no SQLite?}
    Local -->|Sim| Show[Escolhe a quantidade — funciona offline]
    Local -->|Não| OFF[GET Open Food Facts]
    OFF -->|sem conexão / erro| Msg[Avisa e mantém a busca do catálogo]
    OFF -->|completo| Save[Salva em foods no SQLite] --> Show
    OFF -->|faltam dados| Form[Formulário já preenchido]
    OFF -->|não achou| Ask{Cadastrar?}
    Ask -->|Sim| Blank[Formulário em branco]
    Form --> Save
    Blank --> Save
```

- O catálogo do IBGE não tem código de barras; a leitura serve para **produtos
  industrializados**.
- **API:** `GET https://world.openfoodfacts.org/api/v2/product/{código}`,
  pública e sem chave, pedindo só os campos usados (`fields=`). Produto
  inexistente volta como HTTP 404; código inválido, como 200 com
  `status: 0`. Os dois viram "não encontrado".
- **User-Agent:** a Open Food Facts pede que o app se identifique; o Oz manda
  `Oz/1.0.0 (URL do repositório)`, sem dados do usuário.
- **Falhas:** sem conexão ou com o servidor demorando mais de 10 s, o app
  avisa "Sem conexão"; erros HTTP e respostas ilegíveis viram "Não foi
  possível buscar o produto". Os dois são falhas tipadas
  (`ProductLookupFailure`), com a mensagem na camada de View.
- **Normalização:** nome em português quando houver, com a marca somada se
  não aparece no nome; números em texto são aceitos e negativos descartados;
  energia só em kJ é convertida para kcal. A Open Food Facts informa bebidas
  a cada 100 ml, tratados como 100 g.
- **Dados incompletos:** se faltar nome ou algum dos quatro valores, abre o
  formulário já preenchido com o que veio. Produto desconhecido pode ser
  cadastrado em branco (`source = 'custom'`).
- **Porção da embalagem:** `serving_quantity` (ex.: 20 g) vira uma
  `food_portions` com `unit = 'serving'` ("porção").
- **Cache local:** o produto é gravado em `foods` (id `off-{código}` ou
  `custom-{código}`, coluna `barcode` única) e passa a aparecer na busca por
  nome. A segunda leitura do mesmo código não usa a internet. O logout não
  apaga esses produtos, assim como o catálogo.
- **Sincronização:** os produtos ficam só no aparelho. As refeições continuam
  sincronizando normalmente, porque cada item guarda uma cópia do nome e dos
  nutrientes do alimento.
- **Por que não uma Edge Function:** o plano inicial era passar por uma
  função `food-lookup` no Supabase, com a tabela `foods` no Postgres como
  cache compartilhado entre usuários. Chamar a API direto tem menos peças
  (nada para publicar no servidor) e atende o requisito de API HTTP da
  Entrega 3; a Edge Function fica como evolução se o limite de requisições da
  Open Food Facts virar problema.
- **Pacote:** `mobile_scanner` (ML Kit no Android, Vision no iOS), lendo só
  EAN-13, EAN-8, UPC-A e UPC-E. A permissão da câmera é pedida ao abrir o
  leitor; negada, a tela explica e oferece "Digitar código" (também útil no
  emulador). Há botão de lanterna quando o aparelho tem uma.
- **Implementação:** `OpenFoodFactsRepository` (HTTP e conversão),
  `BarcodeLookupService` (aparelho primeiro, depois a API, e gravação),
  `BarcodeScannerPage`, `ProductFormPage` e o fluxo na `FoodSearchPage`.
- **Crédito:** os dados da Open Food Facts são ODbL; a fonte aparece no fim
  da lista da busca de alimentos, junto com o IBGE.

### Foto da refeição

- **Para quê:** registro visual opcional do que foi comido; a miniatura
  aparece no card da refeição na Home.
- **Como:** no formulário da refeição, "Adicionar foto" abre "Tirar foto"
  (câmera nativa) ou "Escolher da galeria", pelo `image_picker`. A foto é
  reduzida no próprio seletor (lado maior de 1600 px, qualidade 80) e só é
  guardada ao salvar a refeição; cancelar descarta a troca.
- **Onde fica:** o arquivo é copiado para `Documentos do app/meal_photos/`
  (`MealPhotoStorage`) com o nome `{meal_id}-{horário}.jpg`, e a tabela local
  `meal_photos` guarda só o nome do arquivo, porque a pasta do app muda entre
  instalações no iOS.
- **Só no aparelho:** a foto não sincroniza. A tabela fica fora das
  `userTables`, então não conta como pendência e não vai no `push_changes`.
  Mandar para o Supabase Storage fica como evolução.
- **Miniatura:** o card decodifica a foto já pequena, com o lado menor no
  tamanho do quadrado (`_CoverFileImage`), para o `BoxFit.cover` não precisar
  ampliá-la.
- **Limpeza:** trocar ou remover a foto apaga o arquivo anterior; excluir a
  refeição apaga a foto; o logout apaga a pasta inteira
  (`AppDatabase.clearUserFiles`). Ao abrir o app, `prunePhotos` apaga fotos de
  refeições excluídas em outro aparelho e arquivos que sobraram de uma
  gravação interrompida.
- **Permissões:** no iOS, textos de uso da câmera e da galeria no
  `Info.plist`. No Android, a galeria usa o seletor de fotos do sistema (sem
  permissão) e a câmera pede permissão na hora, porque o app já declara
  `CAMERA` por causa do leitor. Negado o acesso, o app avisa num `SnackBar`
  (`PhotoPickerFailure`).

---

## 8. Lembretes de refeição

- **Agendados no próprio aparelho** com `flutter_local_notifications` +
  `timezone` (fuso do aparelho pelo `flutter_timezone`): não dependem de
  servidor e funcionam offline.
- **Horários configuráveis** por refeição na tela "Lembretes de refeição",
  aberta pelo Perfil: café 8h, almoço 12h30 e jantar 19h30 ligados; lanche
  16h desligado. Cada um tem um seletor de horário e um liga/desliga.
- **Não incomodar quem já registrou:** os lembretes são agendados um a um para
  os **próximos 7 dias** (não como alarme diário repetido), pela função pura
  `planReminders`. Uma refeição registrada hoje tira só o lembrete de hoje
  daquele tipo. 4 refeições × 7 dias = 28 agendamentos, abaixo do limite de
  64 do iOS.
- **Quando reagenda** (`ReminderController`): ao entrar na conta, a cada
  refeição de hoje salva ou excluída (stream do drift), ao mudar um horário
  e quando o app volta para a tela (a janela de 7 dias anda; num dia novo, as
  refeições de "hoje" são outras). Os agendamentos ficam em fila para não se
  sobreporem.
- **Android:** agendamento inexato (`inexactAllowWhileIdle`), que pode
  atrasar alguns minutos mas dispensa a permissão de alarme exato. Receptores
  do plugin no `AndroidManifest.xml` reagendam depois que o aparelho
  reinicia, e o Gradle liga o *desugaring* que o plugin exige.
- **iOS:** o `AppDelegate` define o delegate de notificações, para o aviso
  aparecer mesmo com o app aberto.
- **Permissão:** pedida no fim do onboarding ("Começar"), obrigatória no
  Android 13+ e no iOS. Quem entra pelo login num aparelho novo vê na tela
  de lembretes um aviso "Notificações desativadas" com "Permitir"; ligar um
  lembrete sem permissão também a pede. Negada de vez, o app orienta a
  liberar nos ajustes. Ao voltar para o app, a permissão é verificada de
  novo.
- **Configuração só local** (`reminder_settings`, banco local versão 4): cada
  aparelho tem a sua. O logout cancela todos os lembretes e volta ao padrão.

---

## 9. Evolução de peso e histórico de metas

- **Peso:** `weight_entries`, uma medição por dia. O perfil mostra o mais
  recente. Ao registrar um peso novo, as metas são recalculadas (com
  confirmação, como hoje no Perfil).
- **Aba Evolução** (entre Metas e Perfil): resumo com peso atual, início do
  período e variação; filtros de período (30 dias, 90 dias, tudo); gráfico;
  lista das medições com a diferença para a anterior; e o botão "Registrar
  peso", que abre um campo com o peso atual.
- **Gráfico:** linha do peso ao longo do tempo com `fl_chart`. O eixo X é em dias desde a primeira
  medição, para que semanas sem medição apareçam com o espaço certo; o toque
  mostra peso e data.
- **Atualização:** `ProfileRepository.watchWeightHistory()` é um stream do
  drift, então um peso salvo no Perfil ou baixado pela sincronização aparece
  no gráfico na hora (`WeightHistoryController`).
- **Poucos dados:** com uma medição só (ou nenhuma no período), a aba mostra
  um aviso em vez de um gráfico vazio.
- **Registrar:** pela aba Evolução, escolhendo o dia (hoje por padrão, ou um
  dia esquecido, até a data de nascimento estimada), ou alterando o peso no Perfil
  (sempre hoje). A medição daquele dia é criada ou substituída. O peso atual
  é sempre o da medição mais recente: só quando o dia registrado não é
  anterior à última medição e o peso muda é que as metas são recalculadas,
  com confirmação; um dia antigo entra só no histórico. O Perfil acompanha o `ProfileController`, então um peso
  registrado na Evolução (ou baixado pela sincronização) já aparece no campo
  e salvar o Perfil não volta ao peso antigo.
- **Metas:** `nutrition_goals` guarda o histórico (`effective_from`). Toda
  alteração — manual na aba Metas ou recálculo pelo peso — cria ou atualiza a
  linha do dia. Permite, no futuro, um gráfico de meta × consumido.

---

## 10. Publicação

Primeira publicação no **Google Play**; o iOS fica para quando houver usuários
que justifiquem os US$ 99 por ano.

### Identidade do app

| Decisão                    | Escolha                                                       |
| -------------------------- | ------------------------------------------------------------- |
| ID (Android e iOS)         | **`dev.gabesiqueira.oz`**, do domínio `gabesiqueira.dev` ao contrário |
| Nome na tela inicial       | **Oz**                                                        |
| Nome na loja               | **Oz - Contador de calorias**                                 |
| Conta no Google Play       | Pessoal                                                       |
| Responsável pelos dados    | Gabriel Vitor Siqueira (controlador, na LGPD)                 |
| Contato público            | `gabesiqueira25@gmail.com`                                    |
| Idade mínima               | **18 anos**                                                   |

- O ID **não muda depois de publicado** (outro ID é outro app). O nome na loja
  e o da tela inicial podem mudar a qualquer momento.
- Ninguém verifica o domínio do ID; ele só garante que o nome é único. O
  domínio precisa ser do desenvolvedor de verdade para o `app-ads.txt` e para
  as páginas públicas, e **precisa continuar renovado**: sem a política no
  ar, o Play pode suspender o app.
- Idade mínima de 18 anos porque contagem de calorias tem risco com
  transtornos alimentares, e anúncio para menores tem regras próprias.
- **Conta pessoal:** antes da produção, o Play exige um teste fechado com
  pelo menos 12 testadores por 14 dias seguidos.

### Páginas públicas (`gabesiqueira.dev`)

| Endereço                 | Para quê                                                              |
| ------------------------ | --------------------------------------------------------------------- |
| `/oz/privacidade`        | Política de privacidade (loja, tela de consentimento do Google, app) |
| `/oz/termos`             | Termos de uso                                                         |
| `/oz/excluir-conta`      | Pedido de exclusão fora do app, exigido pelo Google Play              |
| `/app-ads.txt`           | Confirma ao AdMob que os anúncios do app são do desenvolvedor         |

O `.dev` só funciona com HTTPS, o que o Google exige nessas páginas. O
domínio cadastrado como site do desenvolvedor no Play Console tem que ser o
mesmo do `app-ads.txt`.

### Política de privacidade

Dados de saúde são **dados pessoais sensíveis** (LGPD, art. 11): a base legal é
o **consentimento específico**. O que a política cobre:

| Tema                         | No Oz                                                                 |
| ---------------------------- | --------------------------------------------------------------------- |
| Dados coletados              | E-mail e nome; perfil (sexo, idade, altura, peso); refeições, metas e histórico de peso |
| Só no aparelho               | Fotos das refeições, lembretes, produtos do código de barras          |
| Finalidade                   | Calcular metas e registrar a alimentação; exibir anúncios            |
| Base legal                   | Consentimento específico (dados de saúde); execução do serviço (conta) |
| Compartilhamento             | Supabase (armazenamento); Google (login e AdMob); Open Food Facts recebe só o código de barras |
| Onde ficam                   | Supabase em **South America (São Paulo)**; o Google processa dados fora do Brasil, então a política cita a transferência internacional (art. 33) |
| Retenção                     | Até o usuário excluir a conta, o que apaga tudo no servidor          |
| Direitos do titular          | Acesso, correção, exclusão e revogação do consentimento (art. 18), pelo e-mail de contato |
| Idade                        | Uso só por maiores de 18 anos                                         |

Os **termos de uso** dizem que o app não substitui nutricionista ou médico,
que os valores nutricionais são estimativas e que o uso é para maiores de
18 anos. Revisão por advogado fica para quando o app gerar receita.

### Mudanças no app

- **Consentimento registrado** (✅ implementado): tabela própria
  `privacy_consents`, uma linha por usuário e versão da política
  (`policy_version`, `accepted_at`).
  - **Por que não colunas em `profiles`:** o perfil segue "última edição
    vence", então uma edição offline antiga poderia sobrescrever o aceite, e
    cada aceite novo apagaria o anterior. A LGPD (art. 8º, § 2º) põe no
    controlador o ônus de provar o consentimento: um registro que não muda,
    com o histórico das versões, é a prova mais sólida.
  - **Só inserção no servidor:** a RLS tem policy de leitura e de criação,
    sem update nem delete; o `push_changes` grava com `on conflict do
    nothing`. As linhas só somem com a exclusão da conta (cascata).
  - **ID determinístico:** UUID v5 de usuário + versão (`privacyConsentId`).
    Aceitar de novo, em qualquer aparelho, cai na mesma linha, e o primeiro
    aceite é o que fica.
  - **No aparelho:** tabela `privacy_consents` (banco local versão 6) com as
    colunas de sync, na lista `userTables`: sobe no push e desce no pull como
    as outras; o logout apaga.
  - **Onde aparece:** caixa de seleção na etapa "Crie sua conta" (o botão só
    libera com ela marcada; o aceite é gravado logo depois do cadastro) e a
    tela `ConsentPage` para quem entra sem passar pelo cadastro (conta nova
    pelo Google, contas antigas) ou quando a versão muda. O splash e o
    `enterAfterSignIn` verificam o aceite; o splash sincroniza antes de pedir,
    caso o aceite tenha sido feito em outro aparelho. "Não aceito" leva ao
    logout (`confirmAndSignOut`, o mesmo fluxo do Perfil).
  - **Nova versão da política:** aumentar `LegalConstants.privacyPolicyVersion`
    faz todos aceitarem de novo uma vez.
  - Migration `20261124000000_privacy_consents.sql`, que também torna
    `meal_items.food_emoji` opcional. **Precisa rodar no Supabase antes de
    publicar o app**: sem a tabela, o download falha e o `push_changes` antigo
    descartaria os aceites.
- **Idade mínima** (✅ implementado): `NutritionConstants.minAge` = 18; o
  seletor do onboarding e o do Perfil começam em 18, com o aviso "O Oz é para
  maiores de 18 anos" no onboarding. Perfis antigos com idade menor abrem o
  seletor do Perfil já em 18.
- **Links no Perfil** (✅ implementado): política e termos abrem no navegador
  (`url_launcher`), ao lado de "Excluir conta".
- **Identidade:** troca do ID nas duas plataformas, nome "Oz" e o ícone.

### Ícone

**Anel verde com o logo "Oz" sobre fundo escuro:** um anel fino de três
arcos iguais na cor principal do app (`#66D97A`) e, dentro dele, o mesmo logo
da tela inicial (`OzLogo`: "O" branco e "z" verde, em Georgia Itálico), sobre
o fundo do app (`#0C0B09`). As três aberturas do anel lembram os três macros.
A primeira versão tinha só o anel grosso com as cores dos macros; o logo
dentro deixa o ícone reconhecível como o Oz, e uma cor só no anel combina com
o resto do app e continua legível em tamanho pequeno.

- ✅ Implementado. A arte é desenhada pelo próprio Flutter
  (`tool/app_icon/render_icons_test.dart`, com as cores de `AppColors`), sem
  depender de editor de imagem. Ela gera, em `assets/icon/`, o ícone inteiro
  de 1024 px (`icon.png`), o primeiro plano do adaptativo
  (`icon_foreground.png`) e a versão monocromática (`icon_monochrome.png`), e
  o ícone da ficha do Google Play em `store/play_icon_512.png`.
- O `flutter_launcher_icons` (configurado no `pubspec.yaml`) gera a partir
  delas os ícones de todos os tamanhos do Android e do iOS.
- Android: ícone adaptativo (anel e logo na frente, fundo `#0C0B09` atrás).
  O anel ocupa 46% do lado, dentro da área segura de 66 dp (de 108 dp) para
  não ser cortado por nenhuma máscara; por isso a margem extra do gerador fica em 0.
  Versão monocromática para os ícones temáticos do Android 13+.
- iOS: sem transparência (fundo `#0C0B09`).
- O script lê a Georgia Itálico do macOS
  (`/System/Library/Fonts/Supplemental/Georgia Italic.ttf`), a mesma fonte do
  `OzLogo`; por isso só roda num Mac. A fonte vira desenho na imagem e não é
  distribuída com o app.
- Para mudar o desenho: editar o script, rodar
  `flutter test tool/app_icon/render_icons_test.dart` e
  `flutter pub run flutter_launcher_icons`. O gerador troca por engano um ajuste do
  `project.pbxproj` do iOS (`ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS`
  vira `AppIcon`); essa mudança deve ser desfeita.

### Fora do código

- **Chave de assinatura do Android:** gerada uma vez, com backup fora do
  computador e nunca no git.
- **Login com Google:** o ID novo pede clientes OAuth novos (o Android usa ID
  + SHA-1; o iOS, o bundle ID). Cadastrar os SHA-1 do debug, da chave de
  *upload* e da *Play App Signing*; sem o último, o login funciona no debug e
  falha na versão da loja. A tela de consentimento OAuth vai de "teste" para
  "produção", com o link da política.
- **Play Console:** segurança dos dados (igual à política), declaração de app
  de saúde, classificação indicativa, público-alvo 18+, "contém anúncios".
- **Material da loja:** ícone de 512 px, imagem de destaque e capturas de
  tela.

---

## 11. Monetização

Implementada **depois da Entrega 3**, para que as entregas não dependam disso.

| Decisão              | Escolha                                                                                   |
| -------------------- | ----------------------------------------------------------------------------------------- |
| Modelo               | **Híbrido**: gratuito com banner discreto na Home + plano premium                         |
| Lançamento           | **Android primeiro** (US$ 25 uma vez); iOS quando houver usuários que justifiquem a conta |
| Preço de referência  | **R$ 9,90/mês** ou **R$ 59,90/ano**                                                       |
| Compras              | RevenueCat (`purchases_flutter`)                                                          |
| Anúncios             | AdMob (`google_mobile_ads`); sem anúncio de tela cheia ao salvar refeição                 |

| Gratuito                                  | Premium                                              |
| ----------------------------------------- | ---------------------------------------------------- |
| Registro de refeições e busca de alimentos | Sem anúncios                                         |
| Metas e recálculo                         | Gráficos com histórico completo (grátis: 30 dias)    |
| Sincronização entre aparelhos             | Comparativo meta × consumido                         |
| Lembretes de refeição                     | Exportar dados em CSV                                |
| Leitura de código de barras               | Alimentos personalizados ilimitados                  |
| Gráfico de peso (30 dias)                 | Sugestões de refeição ([Visão futura](#sugestões-de-refeição)) |

O que afeta a arquitetura:

- **Custos de publicação:** Apple Developer Program **US$ 99 por ano**
  (renovação anual, necessário inclusive para TestFlight); Google Play
  **US$ 25 uma única vez**.
- **Exigências da Apple que afetam a autenticação:** o app precisa permitir
  **excluir a conta pelo próprio app** e ter política de privacidade. Se houver
  compras: botão "Restaurar compras" e termos da assinatura visíveis.
- **Se houver anúncios:** consentimento de rastreamento no iOS (ATT) e
  consentimento LGPD/GDPR (UMP do Google).
- **Se houver assinatura:** uma tabela `entitlements` no Supabase atualizada por
  webhook (Edge Function) e um `EntitlementController` no app expondo
  `isPremium`, com cache local para funcionar offline.

### Anúncios na Home (AdMob)

✅ Implementado com o `google_mobile_ads` (banner adaptativo grande e UMP).

- **Formato:** um **banner adaptativo fixo no rodapé da Home**, logo acima da
  barra de navegação, só na aba Home. Longe do botão de adicionar refeição e
  de outros botões: o AdMob pune cliques acidentais.
- **Onde não entra:** login, onboarding, formulários e telas de tela cheia ao
  salvar refeição.
- **Arquitetura:** `AdService` (`lib/services/ads/`) atrás de uma interface:
  `GoogleAdService` no app, `DisabledAdService` nos testes e onde não há
  AdMob, então os testes de widget não carregam o SDK. O widget
  `HomeBannerAd` fica no `bottomNavigationBar` do Scaffold da Home: aparece
  só nessa aba, e o botão de adicionar refeição flutua acima dele, com uma
  folga de 8 px. A flag `showAds` depois vem do `EntitlementController`
  (premium = sem anúncio).
- **Sem anúncio, sem espaço:** sem internet ou sem anúncio disponível, o
  espaço do banner fecha, sem quadro vazio.
- **Configuração:**
  - **App ID:** Android pelo `manifestPlaceholders` do `build.gradle.kts`,
    lendo `admob.appId` do `android/local.properties` (fora do git); iOS pelo
    `GADApplicationIdentifier` do `Info.plist`, com `ADMOB_APP_ID` no
    `ios/Flutter/Secrets.xcconfig`. Sem eles, os App IDs de teste do Google.
  - **Blocos do banner:** `ADMOB_BANNER_ANDROID` e `ADMOB_BANNER_IOS` no
    `config/dev.json` (`--dart-define-from-file`). Vazios, o debug usa os
    **blocos de teste do Google** (clicar no próprio anúncio real pode banir
    a conta) e a versão de release fica **sem anúncios**, para nunca publicar
    com bloco de teste.
- **Consentimento:** o UMP mostra o formulário onde a lei exige (Europa,
  Reino Unido). Ele só roda quando a Home abre pela primeira vez, nunca no
  login ou no onboarding; depois o SDK é inicializado. Os pedidos são sempre
  de **anúncios não personalizados** (`nonPersonalizedAds: true`), coerente
  com o cuidado com dados de saúde: rendem menos, e a escolha pode ser
  revista quando houver receita. O ATT do iOS entra junto com o iOS.
- **Conteúdo dos anúncios:** bloquear no painel do AdMob as categorias
  sensíveis que não combinam com um app de alimentação (por exemplo,
  produtos para emagrecer), conferindo os nomes das categorias no painel.
- **Fora do código:** conta no AdMob com os dados fiscais, cadastro do app
  (com anúncios limitados até vincular à loja) e o `app-ads.txt` no domínio.

---

## 12. Visão futura

Ideias para depois da Entrega 3. Nada aqui entra nas entregas da faculdade;
fica registrado para que as decisões de agora não impeçam essa evolução.

### Plataforma para nutricionistas

O nutricionista acompanha os pacientes por um **painel web**: refeições,
peso, metas e, numa segunda etapa, o plano alimentar que ele mesmo monta.

**Modelo de negócio:** o nutricionista assina o plano profissional; os
pacientes vinculados a ele ganham o premium sem custo. Cada profissional traz
vários pacientes, o que faz o app crescer sem depender só de anúncios.

**Primeiro produto (MVP):**

1. O paciente gera um código de convite no app.
2. O nutricionista usa o código no painel e passa a ver refeições, peso e
   metas, **somente leitura**.
3. Depois: plano alimentar montado no painel, exibido no app do paciente com
   comparativo previsto × consumido.

**Impacto na arquitetura:**

- Nova tabela de vínculo, por exemplo
  `care_links (nutritionist_id, patient_id, status, consented_at, revoked_at)`.
- `can_read_user` passa a ser: o próprio usuário **ou** existe vínculo ativo
  com consentimento. As policies das tabelas não mudam.
- A escrita continua só do dono: o nutricionista não altera registros do
  paciente.
- Tabelas próprias para o plano alimentar (`diet_plans`, itens por refeição),
  escritas pelo nutricionista e lidas pelo paciente.
- O painel é web (o nutricionista atende no computador); Flutter Web ou um
  front separado, a decidir.

**Cuidados:**

- **LGPD:** dados de saúde são dados pessoais sensíveis (art. 11).
  Consentimento específico para o compartilhamento, revogação a qualquer
  momento e registro de cada acesso do profissional.
- **Verificação do CRN** no cadastro do nutricionista.
- **Concorrência:** já existem ferramentas no Brasil (ex.: Dietbox, WebDiet)
  com app para o paciente. O diferencial do Oz seria o registro diário
  prático. Validar com alguns nutricionistas antes de construir.

### Sugestões de refeição

No Brasil, **prescrever dieta é atividade exclusiva do nutricionista**
(Lei 8.234/1991). Por isso o app **não gera dietas** sozinho; a ideia vira
duas funcionalidades seguras:

1. **Sugestões para completar o dia (premium):** "Faltam 40 g de proteína
   hoje. Opções que você costuma comer: frango (150 g), ovos (3 un.)…".
   Feito com regras simples a partir dos alimentos que o próprio usuário mais
   registra: sem IA, sem custo por uso e funcionando offline.
2. **Rascunho de plano por IA, revisado pelo nutricionista:** no painel, a IA
   sugere um plano com base no histórico do paciente; o nutricionista ajusta e
   aprova. Poupa tempo do profissional e mantém um responsável técnico pela
   prescrição.

---

## 13. Ordem de implementação

| # | Etapa                                                                 | Entrega |
| - | --------------------------------------------------------------------- | ------- |
| 1 | drift: schema local, seed do catálogo, repositórios lendo/gravando no disco ✅ | 2       |
| 2 | Supabase: migrations, RLS, Auth e telas de login/cadastro reais ✅    | 2       |
| 3 | `SyncService` (push, pull, logout seguro) ✅                          | 2       |
| 4 | Registro de peso + gráfico de evolução + histórico de metas           | 3       |
| 5 | Lembretes de refeição ✅                                              | 3       |
| 6 | Leitura de código de barras + API da Open Food Facts ✅                | 3       |
| 7 | Foto da refeição (câmera e galeria) ✅                                 | 3       |
| 8 | Gráfico de evolução do peso ✅ (sem o histórico de metas na tela)     | 3       |
| 9 | Catálogo do IBGE no lugar da TACO + barra de macros + ranking da busca ✅ | 3 |
| 10 | Migration: `food_emoji` opcional + registro do consentimento ✅     | Publicação |
| 11 | ID `dev.gabesiqueira.oz`, nome "Oz", ícone, idade mínima, links no Perfil | Publicação |
| 12 | Consentimento no cadastro e no login com Google ✅                  | Publicação |
| 13 | Banner do AdMob na Home + UMP ✅                                    | Publicação |
| 14 | Assinatura do Android, OAuth de produção, teste fechado no Play     | Publicação |

---

## 14. Novas dependências

| Pacote                        | Uso                                              |
| ----------------------------- | ------------------------------------------------ |
| `drift`, `drift_flutter`      | SQLite tipado, migrations e streams              |
| `drift_dev`, `build_runner`   | Geração de código do drift (dev)                 |
| `supabase_flutter`            | Auth e Postgres (PostgREST/RPC)                  |
| `flutter_secure_storage`      | Armazenamento seguro da sessão                   |
| `connectivity_plus`           | Detectar volta da conexão para sincronizar       |
| `uuid` (já existe)            | IDs v4 e v5 gerados no app                       |
| `fl_chart`                    | Gráfico de evolução do peso                      |
| `flutter_local_notifications`, `timezone`, `flutter_timezone` | Lembretes agendados no fuso do aparelho |
| `mobile_scanner`              | Leitura de código de barras pela câmera          |
| `image_picker`                | Foto da refeição pela câmera ou galeria          |
| `path_provider`               | Pasta de documentos do app, onde ficam as fotos  |
| `flutter_launcher_icons` (dev) | Gera os ícones do Android e do iOS a partir da arte em `assets/icon/` |
| `google_mobile_ads`           | Banner do AdMob na Home e consentimento UMP      |
| `url_launcher`                | Abrir a política e os termos no navegador        |
