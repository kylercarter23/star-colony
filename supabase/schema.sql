-- Star Colony: Milestone 1 schema. Paste into Supabase SQL Editor and Run.
-- All writes go through security-definer functions; clients can only read their own rows.

create table if not exists worlds (
  id serial primary key,
  name text not null,
  max_players int not null default 500,
  player_count int not null default 0,
  created_at timestamptz not null default now()
);
insert into worlds (name) select 'Sector 1' where not exists (select 1 from worlds);

create table if not exists players (
  user_id uuid primary key references auth.users(id) on delete cascade,
  name text not null unique,
  world_id int not null references worlds(id),
  created_at timestamptz not null default now()
);

create table if not exists planets (
  id bigserial primary key,
  world_id int not null references worlds(id),
  owner_id uuid unique references auth.users(id) on delete cascade,
  x int not null,
  y int not null,
  name text not null,
  metal numeric not null default 500,
  crystal numeric not null default 300,
  deuterium numeric not null default 100,
  updated_at timestamptz not null default now(),
  unique (world_id, x, y)
);

create table if not exists buildings (
  planet_id bigint not null references planets(id) on delete cascade,
  slot int not null,
  type text not null,
  level int not null default 0,
  finish_at timestamptz,
  primary key (planet_id, slot)
);

alter table worlds enable row level security;
alter table players enable row level security;
alter table planets enable row level security;
alter table buildings enable row level security;

drop policy if exists worlds_read on worlds;
create policy worlds_read on worlds for select to authenticated using (true);
drop policy if exists players_own on players;
create policy players_own on players for select to authenticated using (user_id = auth.uid());
drop policy if exists planets_world on planets;
create policy planets_world on planets for select to authenticated
  using (world_id = (select world_id from players where user_id = auth.uid()));
drop policy if exists buildings_own on buildings;
create policy buildings_own on buildings for select to authenticated
  using (planet_id in (select id from planets where owner_id = auth.uid()));

-- ---------- game rules ----------
create or replace function _rate(t text, lvl int) returns numeric language sql immutable as $$
  select case t
    when 'metal_mine' then 60 * lvl * power(1.1, lvl)
    when 'crystal_extractor' then 40 * lvl * power(1.1, lvl)
    when 'deuterium_rig' then 20 * lvl * power(1.1, lvl)
    else 0 end;
$$;

-- cost to upgrade FROM level lvl to lvl+1
create or replace function _cost(t text, lvl int) returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'metal', round(b.m * power(1.6, lvl)),
    'crystal', round(b.c * power(1.6, lvl)),
    'deuterium', round(b.d * power(1.6, lvl)),
    'secs', round(20 * power(1.5, lvl)))
  from (select case t
      when 'command_core' then 200 when 'metal_mine' then 60 when 'crystal_extractor' then 48
      when 'deuterium_rig' then 100 when 'shipyard' then 200 else 100 end as m,
    case t when 'command_core' then 100 when 'metal_mine' then 15 when 'crystal_extractor' then 24
      when 'deuterium_rig' then 50 when 'shipyard' then 100 else 200 end as c,
    case t when 'shipyard' then 50 when 'lab' then 50 else 0 end as d) b;
$$;

-- apply finished upgrades and accrue resources up to now()
create or replace function _settle(pid bigint) returns void language plpgsql as $$
declare hrs numeric; rm numeric := 0; rc numeric := 0; rd numeric := 0;
begin
  select extract(epoch from (now() - updated_at)) / 3600 into hrs from planets where id = pid;
  select coalesce(sum(case type when 'metal_mine' then _rate(type, level) end), 0),
         coalesce(sum(case type when 'crystal_extractor' then _rate(type, level) end), 0),
         coalesce(sum(case type when 'deuterium_rig' then _rate(type, level) end), 0)
    into rm, rc, rd from buildings where planet_id = pid;
  update planets set metal = metal + rm * hrs, crystal = crystal + rc * hrs,
    deuterium = deuterium + rd * hrs, updated_at = now() where id = pid;
  update buildings set level = level + 1, finish_at = null
    where planet_id = pid and finish_at is not null and finish_at <= now();
end $$;

create or replace function join_world(p_name text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); w worlds; px int; py int; pid bigint; tries int := 0;
begin
  if uid is null then raise exception 'Not logged in'; end if;
  if exists (select 1 from players where user_id = uid) then raise exception 'Already joined'; end if;
  if length(p_name) < 3 or length(p_name) > 16 then raise exception 'Name must be 3-16 characters'; end if;
  if exists (select 1 from players where lower(name) = lower(p_name)) then raise exception 'Name taken'; end if;

  -- first world with room; otherwise open a new server automatically
  select * into w from worlds where player_count < max_players order by id limit 1 for update;
  if not found then
    insert into worlds (name) values ('Sector ' || ((select count(*) from worlds) + 1)) returning * into w;
  end if;

  loop
    px := floor(random() * 500)::int; py := floor(random() * 500)::int;
    exit when not exists (select 1 from planets where world_id = w.id and x = px and y = py);
    tries := tries + 1;
    if tries > 200 then raise exception 'World full'; end if;
  end loop;

  insert into players (user_id, name, world_id) values (uid, p_name, w.id);
  insert into planets (world_id, owner_id, x, y, name) values (w.id, uid, px, py, p_name || '''s Colony') returning id into pid;
  insert into buildings (planet_id, slot, type, level) values
    (pid, 0, 'command_core', 1), (pid, 1, 'metal_mine', 1), (pid, 2, 'crystal_extractor', 1),
    (pid, 3, 'deuterium_rig', 0), (pid, 4, 'shipyard', 0), (pid, 5, 'lab', 0);
  update worlds set player_count = player_count + 1 where id = w.id;
end $$;

create or replace function get_planet() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); p planets; w worlds; res jsonb;
begin
  select * into p from planets where owner_id = uid;
  if not found then raise exception 'No planet'; end if;
  perform _settle(p.id);
  select * into p from planets where id = p.id;
  select * into w from worlds where id = p.world_id;
  select jsonb_build_object(
    'name', p.name, 'x', p.x, 'y', p.y, 'world', w.name,
    'metal', p.metal, 'crystal', p.crystal, 'deuterium', p.deuterium,
    'rates', jsonb_build_object(
      'metal', coalesce((select sum(_rate(type, level)) from buildings where planet_id = p.id and type = 'metal_mine'), 0),
      'crystal', coalesce((select sum(_rate(type, level)) from buildings where planet_id = p.id and type = 'crystal_extractor'), 0),
      'deuterium', coalesce((select sum(_rate(type, level)) from buildings where planet_id = p.id and type = 'deuterium_rig'), 0)),
    'buildings', (select jsonb_agg(jsonb_build_object('slot', slot, 'type', type, 'level', level,
        'finish_at', finish_at, 'next', _cost(type, level)) order by slot) from buildings where planet_id = p.id),
    'now', now()) into res;
  return res;
end $$;

create or replace function upgrade_building(p_slot int) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); p planets; b buildings; c jsonb;
begin
  select * into p from planets where owner_id = uid for update;
  if not found then raise exception 'No planet'; end if;
  perform _settle(p.id);
  select * into p from planets where id = p.id;
  if exists (select 1 from buildings where planet_id = p.id and finish_at is not null) then
    raise exception 'Construction queue is busy';
  end if;
  select * into b from buildings where planet_id = p.id and slot = p_slot;
  if not found then raise exception 'No such building'; end if;
  c := _cost(b.type, b.level);
  if p.metal < (c->>'metal')::numeric or p.crystal < (c->>'crystal')::numeric or p.deuterium < (c->>'deuterium')::numeric then
    raise exception 'Not enough resources';
  end if;
  update planets set metal = metal - (c->>'metal')::numeric, crystal = crystal - (c->>'crystal')::numeric,
    deuterium = deuterium - (c->>'deuterium')::numeric where id = p.id;
  update buildings set finish_at = now() + make_interval(secs => (c->>'secs')::int)
    where planet_id = p.id and slot = p_slot;
end $$;

revoke all on function join_world(text), get_planet(), upgrade_building(int) from public;
grant execute on function join_world(text), get_planet(), upgrade_building(int) to authenticated;
