-- ============================================================
-- 0001_initial_schema.sql
-- EA FC Championship Platform – Core Schema
-- ============================================================
-- Decisões fechadas (documentadas):
--   D1: Empate controlado por allow_draw por partida
--       (false p/ Eliminação Simples & GSL; true p/ Suíço)
--   D2: Veto é temporário – bloqueia 1 time para o PRÓXIMO jogador
--       (time volta ao pool caso não seja escolhido)
--   D3: GSL exige múltiplo de 4 entre [4–16]; senão cai em Suíço
--   D4: Organizador pode corrigir placar (RLS permite UPDATE)
--   D5: draft_state só é mutável via RPC (security definer)
--   D6: Escolha de time NÃO é feita por UPDATE direto em teams:
--       é uma RPC transacional (ver 0002_draft_functions.sql)
-- ============================================================

-- -----------------------------------------------------------
-- 1. ENUMS
-- -----------------------------------------------------------
create type room_status as enum (
  'cadastro',      -- organizer registering players & teams
  'sorteio',       -- draft phase (roulette + picks + vetoes)
  'em_andamento',  -- championship in progress
  'encerrado'      -- championship finished, room read-only
);

create type tournament_format as enum (
  'eliminacao_simples',
  'gsl',
  'suico'
);

create type draft_phase as enum (
  'roleta',    -- waiting for roulette spin
  'escolha',   -- players picking teams & vetoing
  'concluido'  -- draft complete
);

create type match_status as enum (
  'pendente',
  'concluida'
);

-- -----------------------------------------------------------
-- 2. TABLES
-- -----------------------------------------------------------

-- Rooms
create table rooms (
  id                uuid primary key default gen_random_uuid(),
  code              text not null unique,
  organizer_auth_uid uuid not null,
  organizer_plays   boolean not null default false,
  format            tournament_format,
  status            room_status not null default 'cadastro',
  created_at        timestamptz not null default now(),
  ended_at          timestamptz,   -- set when championship ends (room becomes read-only)
  deleted_at        timestamptz    -- soft delete by organizer (room hidden)
);

create index idx_rooms_code on rooms (code);
create index idx_rooms_organizer on rooms (organizer_auth_uid);

-- Players
create table players (
  id          uuid primary key default gen_random_uuid(),
  room_id     uuid not null references rooms(id) on delete cascade,
  name        text not null,
  auth_uid    uuid,           -- null = free to claim by someone joining
  join_order  int,            -- set by roulette, null before draft
  is_organizer boolean not null default false,
  unique (room_id, name)
);

create index idx_players_room on players (room_id);
create index idx_players_auth on players (auth_uid);

-- Teams (the "pool" of selectable teams)
create table teams (
  id              uuid primary key default gen_random_uuid(),
  room_id         uuid not null references rooms(id) on delete cascade,
  name            text not null,
  owner_player_id uuid references players(id),  -- null = available (assigned via RPC)
  unique (room_id, name)
);

create index idx_teams_room on teams (room_id);
create index idx_teams_owner on teams (owner_player_id);

-- Draft state (1 row per room)
create table draft_state (
  room_id           uuid primary key references rooms(id) on delete cascade,
  turn_order        uuid[] not null,            -- players.id in roulette order
  current_turn_index int not null default 0,
  vetoed_team_id    uuid references teams(id),  -- team vetoed for the current player
  phase             draft_phase not null default 'roleta'
);

-- Matches
create table matches (
  id            uuid primary key default gen_random_uuid(),
  room_id       uuid not null references rooms(id) on delete cascade,
  stage         text not null,                    -- e.g. 'grupo_1_r1', 'suico_r3', 'final_r1'
  round_number  int not null,
  player_a_id   uuid references players(id),
  player_b_id   uuid references players(id),
  score_a       int,
  score_b       int,
  winner_id     uuid references players(id),
  allow_draw    boolean not null default false,
  status        match_status not null default 'pendente',
  created_at    timestamptz not null default now(),
  check (status = 'pendente' or (score_a is not null and score_b is not null)),
  check (allow_draw = true or status = 'pendente' or score_a <> score_b)
);

create index idx_matches_room_status on matches (room_id, status);
create index idx_matches_room_stage on matches (room_id, stage);
create index idx_matches_players on matches (player_a_id, player_b_id);

-- -----------------------------------------------------------
-- 3. RLS ENABLE
-- -----------------------------------------------------------
alter table rooms enable row level security;
alter table players enable row level security;
alter table teams enable row level security;
alter table draft_state enable row level security;
alter table matches enable row level security;

-- -----------------------------------------------------------
-- 4. RLS POLICIES
-- -----------------------------------------------------------

-- ===== ROOMS =====
-- Anyone can read rooms (need code to join)
create policy "Rooms are readable by all"
  on rooms for select
  using (true);

-- Only the organizer can create rooms
create policy "Organizer can insert rooms"
  on rooms for insert
  with check (organizer_auth_uid = auth.uid());

-- Only the organizer can update their room
create policy "Organizer can update rooms"
  on rooms for update
  using (organizer_auth_uid = auth.uid());

-- No one can delete rooms directly (use soft delete via deleted_at)
create policy "No direct delete on rooms"
  on rooms for delete
  using (false);

-- ===== PLAYERS =====
-- Anyone can read players (needed to see who's in room)
create policy "Players are readable by all"
  on players for select
  using (true);

-- Only organizer can insert players (during registration phase)
create policy "Organizer can insert players"
  on players for insert
  with check (
    exists (
      select 1 from rooms r
      where r.id = room_id and r.organizer_auth_uid = auth.uid()
    )
  );

-- Player can claim their identity (set auth_uid) if it's still null
-- OR organizer can update players in their room
create policy "Player can claim identity or organizer can update"
  on players for update
  using (
    -- Player claiming their own unclaimed identity
    (auth_uid is null and auth.uid() is not null)
    or
    -- Organizer managing players in their room
    exists (
      select 1 from rooms r
      where r.id = room_id and r.organizer_auth_uid = auth.uid()
    )
  );

-- No direct delete on players
create policy "No direct delete on players"
  on players for delete
  using (false);

-- ===== TEAMS =====
-- Anyone can read teams
create policy "Teams are readable by all"
  on teams for select
  using (true);

-- Only organizer can insert teams (during registration phase)
create policy "Organizer can insert teams"
  on teams for insert
  with check (
    exists (
      select 1 from rooms r
      where r.id = room_id and r.organizer_auth_uid = auth.uid()
    )
  );

-- NO direct update on teams — team assignment is done via RPC only
-- (see 0002_draft_functions.sql)
create policy "No direct update on teams"
  on teams for update
  using (false);

-- No direct delete on teams
create policy "No direct delete on teams"
  on teams for delete
  using (false);

-- ===== DRAFT_STATE =====
-- Anyone can read draft state (needed for UI)
create policy "Draft state is readable by all"
  on draft_state for select
  using (true);

-- NO direct insert/update on draft_state — managed via RPC only
create policy "No direct insert on draft_state"
  on draft_state for insert
  with check (false);

create policy "No direct update on draft_state"
  on draft_state for update
  using (false);

-- ===== MATCHES =====
-- Anyone can read matches
create policy "Matches are readable by all"
  on matches for select
  using (true);

-- Only organizer can insert matches (via RPC for match generation)
create policy "Organizer can insert matches"
  on matches for insert
  with check (
    exists (
      select 1 from rooms r
      where r.id = room_id and r.organizer_auth_uid = auth.uid()
    )
  );

-- Only organizer can update matches (score entry, status changes)
create policy "Organizer can update matches"
  on matches for update
  using (
    exists (
      select 1 from rooms r
      where r.id = room_id and r.organizer_auth_uid = auth.uid()
    )
  );

-- No direct delete on matches
create policy "No direct delete on matches"
  on matches for delete
  using (false);

-- -----------------------------------------------------------
-- 5. REALTIME
-- -----------------------------------------------------------
-- Enable Realtime for key tables so the frontend can subscribe
alter publication supabase_realtime add table rooms;
alter publication supabase_realtime add table players;
alter publication supabase_realtime add table teams;
alter publication supabase_realtime add table draft_state;
alter publication supabase_realtime add table matches;

-- -----------------------------------------------------------
-- 6. HELPER: auto-generate room code
-- -----------------------------------------------------------
-- Function to generate a unique 6-character room code
create or replace function generate_room_code()
returns text
language plpgsql
as $$
declare
  chars text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';  -- no confusing chars (0/O, 1/I/L)
  code_text text := '';
  attempts int := 0;
begin
  loop
    code_text := '';
    for i in 1..6 loop
      code_text := code_text || substr(chars, ceil(random() * length(chars))::int, 1);
    end loop;

    -- Check uniqueness
    if not exists (select 1 from rooms where rooms.code = code_text) then
      return code_text;
    end if;

    attempts := attempts + 1;
    if attempts > 100 then
      raise exception 'Failed to generate unique room code after 100 attempts';
    end if;
  end loop;
end;
$$;

-- -----------------------------------------------------------
-- 7. TRIGGER: auto-set join_order for organizer if they play
-- -----------------------------------------------------------
-- When room status moves to 'sorteio', ensure organizer player
-- has is_organizer = true (handled in RPC, not trigger)

-- -----------------------------------------------------------
-- 8. HELPER VIEWS for standings
-- -----------------------------------------------------------

-- Swiss/GSL standings view
create or replace view standings as
with match_results as (
  select
    m.room_id,
    m.player_a_id as player_id,
    m.score_a as goals_for,
    m.score_b as goals_against,
    case
      when m.winner_id = m.player_a_id then 'win'
      when m.winner_id is null and m.status = 'concluida' then 'draw'
      else 'loss'
    end as result,
    m.allow_draw
  from matches m
  where m.status = 'concluida'

  union all

  select
    m.room_id,
    m.player_b_id as player_id,
    m.score_b as goals_for,
    m.score_a as goals_against,
    case
      when m.winner_id = m.player_b_id then 'win'
      when m.winner_id is null and m.status = 'concluida' then 'draw'
      else 'loss'
    end as result,
    m.allow_draw
  from matches m
  where m.status = 'concluida'
)
select
  room_id,
  player_id,
  count(*) as matches_played,
  count(*) filter (where result = 'win') as wins,
  count(*) filter (where result = 'draw') as draws,
  count(*) filter (where result = 'loss') as losses,
  sum(goals_for) as goals_for,
  sum(goals_against) as goals_against,
  sum(goals_for) - sum(goals_against) as goal_difference,
  -- Points: win=3, draw=1, loss=0
  (count(*) filter (where result = 'win') * 3 +
   count(*) filter (where result = 'draw') * 1) as points
from match_results
group by room_id, player_id;
