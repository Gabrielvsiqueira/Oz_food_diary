-- Registro do consentimento e food_emoji opcional
-- (ver docs/arquitetura.md, seção 10).

-- Os alimentos não têm mais emoji: a coluna fica só para o histórico.
alter table public.meal_items alter column food_emoji drop not null;

-- Um aceite da política de privacidade por usuário e versão. É a prova do
-- consentimento para os dados de saúde (LGPD, art. 8º, § 2º), então é só
-- inserção: não há policy de update nem de delete, e as linhas só somem com
-- a exclusão da conta (cascata a partir de auth.users). As colunas de sync
-- existem para o download funcionar como nas outras tabelas; deleted_at é
-- sempre nulo.
create table public.privacy_consents (
  id                uuid primary key,
  user_id           uuid not null default auth.uid() references auth.users on delete cascade,
  policy_version    text not null check (length(trim(policy_version)) > 0),
  accepted_at       timestamptz not null,
  created_at        timestamptz not null,
  updated_at        timestamptz not null,
  deleted_at        timestamptz check (deleted_at is null),
  server_updated_at timestamptz not null default now(),
  unique (user_id, policy_version)
);

create index privacy_consents_sync on public.privacy_consents (user_id, server_updated_at);

create trigger touch_server_updated_at before insert or update on public.privacy_consents
  for each row execute function public.touch_server_updated_at();

alter table public.privacy_consents enable row level security;

create policy "privacy_consents: leitura" on public.privacy_consents
  for select to authenticated using (public.can_read_user(user_id));
create policy "privacy_consents: criação pelo dono" on public.privacy_consents
  for insert to authenticated with check (user_id = (select auth.uid()));

-- push_changes passa a gravar também os aceites.
create or replace function public.push_changes(changes jsonb)
returns void
language plpgsql
set search_path = ''
as $$
begin
  insert into public.profiles as t (
    id, name, goal, gender, birth_date, activity_level, height_cm,
    created_at, updated_at, deleted_at
  )
  select
    r.id, r.name, r.goal, r.gender, r.birth_date, r.activity_level, r.height_cm,
    r.created_at, r.updated_at, r.deleted_at
  from jsonb_populate_recordset(null::public.profiles,
         coalesce(changes -> 'profiles', '[]')) r
  on conflict (id) do update set
    name = excluded.name,
    goal = excluded.goal,
    gender = excluded.gender,
    birth_date = excluded.birth_date,
    activity_level = excluded.activity_level,
    height_cm = excluded.height_cm,
    updated_at = excluded.updated_at,
    deleted_at = excluded.deleted_at
  where t.updated_at < excluded.updated_at;

  insert into public.nutrition_goals as t (
    id, user_id, calories, carbs_g, protein_g, fat_g, effective_from,
    created_at, updated_at, deleted_at
  )
  select
    r.id, (select auth.uid()), r.calories, r.carbs_g, r.protein_g, r.fat_g,
    r.effective_from, r.created_at, r.updated_at, r.deleted_at
  from jsonb_populate_recordset(null::public.nutrition_goals,
         coalesce(changes -> 'nutrition_goals', '[]')) r
  on conflict (id) do update set
    calories = excluded.calories,
    carbs_g = excluded.carbs_g,
    protein_g = excluded.protein_g,
    fat_g = excluded.fat_g,
    effective_from = excluded.effective_from,
    updated_at = excluded.updated_at,
    deleted_at = excluded.deleted_at
  where t.updated_at < excluded.updated_at;

  insert into public.weight_entries as t (
    id, user_id, measured_on, weight_kg, created_at, updated_at, deleted_at
  )
  select
    r.id, (select auth.uid()), r.measured_on, r.weight_kg,
    r.created_at, r.updated_at, r.deleted_at
  from jsonb_populate_recordset(null::public.weight_entries,
         coalesce(changes -> 'weight_entries', '[]')) r
  on conflict (id) do update set
    measured_on = excluded.measured_on,
    weight_kg = excluded.weight_kg,
    updated_at = excluded.updated_at,
    deleted_at = excluded.deleted_at
  where t.updated_at < excluded.updated_at;

  -- Refeições antes dos itens: o item precisa da refeição já gravada.
  insert into public.meals as t (
    id, user_id, type, eaten_at, local_date, created_at, updated_at, deleted_at
  )
  select
    r.id, (select auth.uid()), r.type, r.eaten_at, r.local_date,
    r.created_at, r.updated_at, r.deleted_at
  from jsonb_populate_recordset(null::public.meals,
         coalesce(changes -> 'meals', '[]')) r
  on conflict (id) do update set
    type = excluded.type,
    eaten_at = excluded.eaten_at,
    local_date = excluded.local_date,
    updated_at = excluded.updated_at,
    deleted_at = excluded.deleted_at
  where t.updated_at < excluded.updated_at;

  insert into public.meal_items as t (
    id, user_id, meal_id, food_id, position, food_name, food_emoji,
    kcal_100g, carbs_100g, protein_100g, fat_100g,
    portion_unit, portion_grams, quantity, created_at, updated_at, deleted_at
  )
  select
    r.id, (select auth.uid()), r.meal_id, r.food_id, r.position, r.food_name,
    r.food_emoji, r.kcal_100g, r.carbs_100g, r.protein_100g, r.fat_100g,
    r.portion_unit, r.portion_grams, r.quantity,
    r.created_at, r.updated_at, r.deleted_at
  from jsonb_populate_recordset(null::public.meal_items,
         coalesce(changes -> 'meal_items', '[]')) r
  on conflict (id) do update set
    meal_id = excluded.meal_id,
    food_id = excluded.food_id,
    position = excluded.position,
    food_name = excluded.food_name,
    food_emoji = excluded.food_emoji,
    kcal_100g = excluded.kcal_100g,
    carbs_100g = excluded.carbs_100g,
    protein_100g = excluded.protein_100g,
    fat_100g = excluded.fat_100g,
    portion_unit = excluded.portion_unit,
    portion_grams = excluded.portion_grams,
    quantity = excluded.quantity,
    updated_at = excluded.updated_at,
    deleted_at = excluded.deleted_at
  where t.updated_at < excluded.updated_at;

  -- Aceites da política: só inserção. Reenviar o mesmo aceite (mesmo id,
  -- derivado do usuário e da versão) não muda nada.
  insert into public.privacy_consents (
    id, user_id, policy_version, accepted_at, created_at, updated_at
  )
  select
    r.id, (select auth.uid()), r.policy_version, r.accepted_at,
    r.created_at, r.updated_at
  from jsonb_populate_recordset(null::public.privacy_consents,
         coalesce(changes -> 'privacy_consents', '[]')) r
  on conflict do nothing;
end;
$$;

revoke execute on function public.push_changes(jsonb) from public, anon;
grant execute on function public.push_changes(jsonb) to authenticated;
