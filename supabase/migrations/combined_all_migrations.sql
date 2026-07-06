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
-- ============================================================
-- 0002_draft_functions.sql
-- EA FC Championship Platform – Draft System RPCs
-- ============================================================
-- All draft mutations go through security-definer functions.
-- The RLS blocks direct INSERT/UPDATE on draft_state and teams.
-- ============================================================

-- -----------------------------------------------------------
-- 1. CREATE DRAFT STATE
-- Called after organizer finalizes registration and triggers draft.
-- Validates: room in 'cadastro', enough teams (>= players + 2),
--            organizer has a player record if they play.
-- Sets room status to 'sorteio' and creates draft_state row.
-- -----------------------------------------------------------
create or replace function create_draft(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_player_count int;
  v_team_count int;
  v_organizer_player_id uuid;
begin
  -- Load room
  select * into v_room from rooms where id = p_room_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  -- Must be organizer
  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode iniciar o sorteio');
  end if;

  -- Room must be in 'cadastro'
  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está na fase de cadastro');
  end if;

  -- Count players and teams
  select count(*) into v_player_count from players where room_id = p_room_id;
  select count(*) into v_team_count from teams where room_id = p_room_id;

  -- Validate: at least 2 players
  if v_player_count < 2 then
    return jsonb_build_object('ok', false, 'error', 'Mínimo de 2 jogadores necessário');
  end if;

  -- Validate: teams >= players + 2
  if v_team_count < v_player_count + 2 then
    return jsonb_build_object('ok', false, 'error',
      format('Precisa de pelo menos %s times para %s jogadores', v_player_count + 2, v_player_count));
  end if;

  -- If organizer plays, verify they have a player record
  if v_room.organizer_plays then
    select id into v_organizer_player_id
    from players
    where room_id = p_room_id and is_organizer = true;

    if v_organizer_player_id is null then
      return jsonb_build_object('ok', false, 'error', 'Organizador joga mas não tem registro de jogador');
    end if;
  end if;

  -- Auto-suggest format if not set
  if v_room.format is null then
    update rooms set format = suggest_format(v_player_count) where id = p_room_id
    returning format into v_room.format;
  end if;

  -- Move room to sorteio phase
  update rooms set status = 'sorteio' where id = p_room_id;

  -- Create draft_state (empty turn_order, phase = roleta)
  insert into draft_state (room_id, turn_order, current_turn_index, phase)
  values (p_room_id, '{}', 0, 'roleta');

  return jsonb_build_object(
    'ok', true,
    'room_id', p_room_id,
    'format', v_room.format::text,
    'player_count', v_player_count,
    'team_count', v_team_count
  );
end;
$$;

-- -----------------------------------------------------------
-- 2. SUGGEST FORMAT (helper)
-- <4 → eliminacao_simples
-- multiple of 4 in [4–16] → gsl
-- all others → suico
-- -----------------------------------------------------------
create or replace function suggest_format(p_player_count int)
returns tournament_format
language plpgsql
immutable
as $$
begin
  if p_player_count < 4 then
    return 'eliminacao_simples';
  elsif p_player_count <= 16 and p_player_count % 4 = 0 then
    return 'gsl';
  else
    return 'suico';
  end if;
end;
$$;

-- -----------------------------------------------------------
-- 3. SPIN ROULETTE
-- Generates random turn order for the draft.
-- Must be called by organizer when phase = 'roleta'.
-- Sets join_order on players and moves phase to 'escolha'.
-- -----------------------------------------------------------
create or replace function spin_roulette(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_draft draft_state%rowtype;
  v_player_ids uuid[];
  v_shuffled uuid[];
  v_i int;
  v_j int;
  v_temp uuid;
begin
  -- Load room
  select * into v_room from rooms where id = p_room_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  -- Must be organizer
  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode girar a roleta');
  end if;

  -- Load draft state
  select * into v_draft from draft_state where room_id = p_room_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'Estado do sorteio não encontrado');
  end if;

  -- Must be in roleta phase
  if v_draft.phase != 'roleta' then
    return jsonb_build_object('ok', false, 'error', 'Fase da roleta já foi concluída');
  end if;

  -- Get all player IDs in this room
  select array_agg(id order by name) into v_player_ids
  from players
  where room_id = p_room_id;

  -- Fisher-Yates shuffle
  v_shuffled := v_player_ids;
  for v_i in reverse array_length(v_shuffled, 1)..2 loop
    v_j := floor(random() * v_i + 1)::int;
    v_temp := v_shuffled[v_i];
    v_shuffled[v_i] := v_shuffled[v_j];
    v_shuffled[v_j] := v_temp;
  end loop;

  -- Set join_order on each player
  for v_i in 1..array_length(v_shuffled, 1) loop
    update players set join_order = v_i where id = v_shuffled[v_i];
  end loop;

  -- Update draft_state with turn order and move to escolha phase
  update draft_state
  set turn_order = v_shuffled,
      current_turn_index = 0,
      phase = 'escolha'
  where room_id = p_room_id;

  -- Return the ordered list with player names
  return jsonb_build_object(
    'ok', true,
    'turn_order', (
      select jsonb_agg(jsonb_build_object(
        'player_id', p.id,
        'name', p.name,
        'join_order', p.join_order
      ) order by p.join_order)
      from players p
      where p.room_id = p_room_id and p.join_order is not null
    )
  );
end;
$$;

-- -----------------------------------------------------------
-- 4. DRAFT PICK TEAM
-- Current player picks an available team.
-- Validates: player's turn, team available, team not vetoed.
-- Atomic: assigns team to player and advances turn.
-- Last player picks but does NOT veto.
-- -----------------------------------------------------------
create or replace function draft_pick_team(p_room_id uuid, p_team_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_draft draft_state%rowtype;
  v_current_player_id uuid;
  v_current_player players%rowtype;
  v_team teams%rowtype;
  v_total_players int;
  v_is_last_player boolean;
  v_next_player_id uuid;
begin
  -- Load room
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  -- Must be organizer (only organizer advances draft)
  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode registrar escolhas');
  end if;

  -- Room must be in sorteio
  if v_room.status != 'sorteio' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está na fase de sorteio');
  end if;

  -- Load draft state
  select * into v_draft from draft_state where room_id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Estado do sorteio não encontrado');
  end if;

  -- Must be in escolha phase
  if v_draft.phase != 'escolha' then
    return jsonb_build_object('ok', false, 'error', 'Não está na fase de escolha');
  end if;

  -- Get current player
  v_current_player_id := v_draft.turn_order[v_draft.current_turn_index + 1]; -- 1-based array
  select * into v_current_player from players where id = v_current_player_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Jogador atual não encontrado');
  end if;

  -- Verify the team
  select * into v_team from teams where id = p_team_id and room_id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Time não encontrado nesta sala');
  end if;

  -- Team must be available (no owner)
  if v_team.owner_player_id is not null then
    return jsonb_build_object('ok', false, 'error', 'Time já foi escolhido por outro jogador');
  end if;

  -- Team must not be vetoed for the current player
  if v_draft.vetoed_team_id = p_team_id then
    return jsonb_build_object('ok', false, 'error', 'Este time foi vetado para você');
  end if;

  -- Count total players
  select count(*) into v_total_players from players where room_id = p_room_id;
  v_is_last_player := (v_draft.current_turn_index + 1 >= v_total_players);

  -- === ATOMIC PICK ===
  -- Assign team to player
  update teams set owner_player_id = v_current_player_id where id = p_team_id;

  if v_is_last_player then
    -- Last player: pick only, no veto. Draft complete.
    update draft_state
    set current_turn_index = v_draft.current_turn_index + 1,
        vetoed_team_id = null,
        phase = 'concluido'
    where room_id = p_room_id;

    -- Move room to em_andamento and generate matches
    update rooms set status = 'em_andamento' where id = p_room_id;

    -- Generate matches based on format
    case v_room.format
      when 'eliminacao_simples' then
        perform generate_elimination_bracket(p_room_id);
      when 'gsl' then
        perform generate_gsl_groups(p_room_id);
      when 'suico' then
        perform generate_swiss_round(p_room_id);
    end case;

    return jsonb_build_object(
      'ok', true,
      'action', 'draft_complete',
      'player_id', v_current_player_id,
      'player_name', v_current_player.name,
      'team_id', p_team_id,
      'team_name', v_team.name
    );
  else
    -- Not last player: pick done, waiting for veto
    update draft_state
    set vetoed_team_id = null  -- clear any previous veto, waiting for current player's veto
    where room_id = p_room_id;

    return jsonb_build_object(
      'ok', true,
      'action', 'pick_done_awaiting_veto',
      'player_id', v_current_player_id,
      'player_name', v_current_player.name,
      'team_id', p_team_id,
      'team_name', v_team.name,
      'must_veto', true
    );
  end if;
end;
$$;

-- -----------------------------------------------------------
-- 5. DRAFT VETO TEAM
-- Current player vetoes one available team for the NEXT player.
-- Must be called after draft_pick_team (when not last player).
-- -----------------------------------------------------------
create or replace function draft_veto_team(p_room_id uuid, p_team_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_draft draft_state%rowtype;
  v_current_player_id uuid;
  v_current_player players%rowtype;
  v_team teams%rowtype;
  v_total_players int;
  v_next_player_id uuid;
  v_next_player players%rowtype;
  v_available_teams_count int;
begin
  -- Load room
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  -- Must be organizer
  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode registrar vetos');
  end if;

  -- Room must be in sorteio
  if v_room.status != 'sorteio' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está na fase de sorteio');
  end if;

  -- Load draft state
  select * into v_draft from draft_state where room_id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Estado do sorteio não encontrado');
  end if;

  -- Must be in escolha phase
  if v_draft.phase != 'escolha' then
    return jsonb_build_object('ok', false, 'error', 'Não está na fase de escolha');
  end if;

  -- Current player must have already picked (vetoed_team_id should be null
  -- meaning pick was done and we're waiting for veto)
  -- We know a pick happened if the current player already has a team
  v_current_player_id := v_draft.turn_order[v_draft.current_turn_index + 1];
  select * into v_current_player from players where id = v_current_player_id;

  -- Verify current player already has a team (pick was done)
  if not exists (select 1 from teams where room_id = p_room_id and owner_player_id = v_current_player_id) then
    return jsonb_build_object('ok', false, 'error', 'Jogador atual ainda não escolheu um time');
  end if;

  -- Verify the team to veto
  select * into v_team from teams where id = p_team_id and room_id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Time não encontrado nesta sala');
  end if;

  -- Team must be available
  if v_team.owner_player_id is not null then
    return jsonb_build_object('ok', false, 'error', 'Não pode vetar um time já escolhido');
  end if;

  -- Count available teams (must leave at least 1 for next player after veto)
  select count(*) into v_available_teams_count
  from teams
  where room_id = p_room_id and owner_player_id is null;

  if v_available_teams_count < 2 then
    return jsonb_build_object('ok', false, 'error', 'Times insuficientes para vetar');
  end if;

  -- Count total players and identify next player
  select count(*) into v_total_players from players where room_id = p_room_id;

  -- === ATOMIC VETO + ADVANCE TURN ===
  -- Set the veto for the next player
  update draft_state
  set vetoed_team_id = p_team_id,
      current_turn_index = v_draft.current_turn_index + 1
  where room_id = p_room_id;

  -- Get next player info
  v_next_player_id := v_draft.turn_order[v_draft.current_turn_index + 2]; -- next index
  if v_next_player_id is not null then
    select * into v_next_player from players where id = v_next_player_id;
  end if;

  return jsonb_build_object(
    'ok', true,
    'action', 'veto_done',
    'vetoed_by_player_id', v_current_player_id,
    'vetoed_by_player_name', v_current_player.name,
    'vetoed_team_id', p_team_id,
    'vetoed_team_name', v_team.name,
    'next_player_id', v_next_player_id,
    'next_player_name', v_next_player.name
  );
end;
$$;

-- -----------------------------------------------------------
-- 6. GET DRAFT STATE (convenience)
-- Returns full draft state with player and team info
-- -----------------------------------------------------------
create or replace function get_draft_state(p_room_id uuid)
returns jsonb
language plpgsql
stable
as $$
declare
  v_draft draft_state%rowtype;
  v_result jsonb;
begin
  select * into v_draft from draft_state where room_id = p_room_id;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'Estado do sorteio não encontrado');
  end if;

  select jsonb_build_object(
    'ok', true,
    'phase', v_draft.phase::text,
    'current_turn_index', v_draft.current_turn_index,
    'vetoed_team_id', v_draft.vetoed_team_id,
    'vetoed_team_name', (select name from teams where id = v_draft.vetoed_team_id),
    'current_player_id', v_draft.turn_order[v_draft.current_turn_index + 1],
    'current_player_name', (
      select name from players
      where id = v_draft.turn_order[v_draft.current_turn_index + 1]
    ),
    'turn_order', (
      select jsonb_agg(
        jsonb_build_object(
          'player_id', p.id,
          'name', p.name,
          'join_order', p.join_order,
          'team_id', (select id from teams where owner_player_id = p.id and room_id = p_room_id),
          'team_name', (select name from teams where owner_player_id = p.id and room_id = p_room_id)
        ) order by p.join_order
      )
      from players p
      where p.room_id = p_room_id and p.join_order is not null
    ),
    'available_teams', (
      select jsonb_agg(jsonb_build_object(
        'id', t.id,
        'name', t.name
      ) order by t.name)
      from teams t
      where t.room_id = p_room_id and t.owner_player_id is null
    )
  ) into v_result;

  return v_result;
end;
$$;
-- ============================================================
-- 0003_match_generation.sql
-- EA FC Championship Platform – Match Generation RPCs
-- ============================================================
-- Generates matches for each tournament format.
-- Called atomically at the end of the draft (by draft_pick_team)
-- or on-demand for subsequent rounds (Swiss, GSL playoffs).
-- ============================================================

-- -----------------------------------------------------------
-- 1. SINGLE ELIMINATION BRACKET
-- Generates all rounds of a single-elimination bracket.
-- First round: players paired by join_order (1v2, 3v4, ...).
-- Subsequent rounds: placeholders with null player_a/b,
--   filled in when previous round completes.
-- Byes: if player count is not a power of 2, top seeds get byes.
-- -----------------------------------------------------------
create or replace function generate_elimination_bracket(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_players uuid[];
  v_player_count int;
  v_bracket_size int;
  v_byes int;
  v_rounds int;
  v_round int;
  v_match_idx int;
  v_matches_per_round int;
  v_first_round_matches int;
  v_seed_a int;
  v_seed_b int;
  v_player_a_id uuid;
  v_player_b_id uuid;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  -- Get players sorted by join_order (roulette order = seeding)
  select array_agg(id order by join_order) into v_players
  from players where room_id = p_room_id and join_order is not null;

  v_player_count := array_length(v_players, 1);

  -- Calculate bracket size (next power of 2)
  v_bracket_size := 1;
  while v_bracket_size < v_player_count loop
    v_bracket_size := v_bracket_size * 2;
  end loop;

  v_rounds := ceil(log(2, v_bracket_size))::int;
  v_byes := v_bracket_size - v_player_count;

  -- Delete any existing matches for this room (idempotent)
  delete from matches where room_id = p_room_id;

  -- Generate Round 1
  -- Pair seeds: 1vN, 2v(N-1), 3v(N-2), etc. (standard bracket seeding)
  -- But with byes, top seeds advance automatically
  v_first_round_matches := (v_bracket_size - v_byes) / 2;

  for v_match_idx in 1..v_first_round_matches loop
    -- Standard bracket pairing: seed vs (bracket_size - seed + 1)
    -- Only non-bye players play in round 1
    -- Bye players are those with seed <= v_byes
    -- Non-bye seeds start from v_byes+1

    -- We pair from the bottom of the bracket:
    -- First non-bye vs last non-bye, second non-bye vs second-to-last, etc.
    v_seed_a := v_byes + v_match_idx;
    v_seed_b := v_player_count - v_match_idx + 1;

    -- Clamp to actual player count
    if v_seed_a <= v_player_count and v_seed_b <= v_player_count then
      v_player_a_id := v_players[v_seed_a];
      v_player_b_id := v_players[v_seed_b];
    else
      v_player_a_id := null;
      v_player_b_id := null;
    end if;

    if v_player_a_id is not null and v_player_b_id is not null then
      insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
      values (
        p_room_id,
        format('elim_r1_m%s', v_match_idx),
        1,
        v_player_a_id,
        v_player_b_id,
        false,  -- no draws in elimination
        'pendente'
      );
    end if;
  end loop;

  -- Handle byes: create matches with only player_a (auto-advance)
  for v_match_idx in 1..v_byes loop
    insert into matches (room_id, stage, round_number, player_a_id, player_b_id, score_a, score_b, winner_id, allow_draw, status)
    values (
      p_room_id,
      format('elim_r1_bye_%s', v_match_idx),
      1,
      v_players[v_match_idx],
      null,     -- no opponent (bye)
      1, 0,     -- 1-0 (not 0-0 which violates draw check constraint)
      v_players[v_match_idx],  -- auto-winner
      false,
      'concluida'
    );
  end loop;

  -- Generate subsequent rounds with placeholder matches
  for v_round in 2..v_rounds loop
    v_matches_per_round := v_bracket_size / power(2, v_round);

    for v_match_idx in 1..v_matches_per_round loop
      insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
      values (
        p_room_id,
        format('elim_r%s_m%s', v_round, v_match_idx),
        v_round,
        null,   -- filled when previous round completes
        null,
        false,
        'pendente'
      );
    end loop;
  end loop;

  -- Label the final round
  if v_rounds >= 2 then
    update matches
    set stage = 'elim_final'
    where room_id = p_room_id and round_number = v_rounds;
  end if;

  return jsonb_build_object(
    'ok', true,
    'format', 'eliminacao_simples',
    'player_count', v_player_count,
    'bracket_size', v_bracket_size,
    'byes', v_byes,
    'rounds', v_rounds
  );
end;
$$;

-- -----------------------------------------------------------
-- 2. GSL GROUPS
-- Groups of 4, round-robin within each group.
-- Top from each group advances to playoffs.
-- Non-multiple-of-4 should NOT reach here (handled by suggest_format).
-- -----------------------------------------------------------
create or replace function generate_gsl_groups(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_players uuid[];
  v_player_names text[];
  v_player_count int;
  v_group_count int;
  v_group_idx int;
  v_p_idx int;
  v_group_players uuid[];
  v_round_num int;
  v_match_idx int;
  v_pa uuid;
  v_pb uuid;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  -- Get players sorted by join_order
  select array_agg(id order by join_order),
         array_agg(name order by join_order)
  into v_players, v_player_names
  from players where room_id = p_room_id and join_order is not null;

  v_player_count := array_length(v_players, 1);
  v_group_count := v_player_count / 4;

  if v_player_count % 4 != 0 then
    return jsonb_build_object('ok', false, 'error',
      format('GSL requer múltiplo de 4 jogadores. Tem %s.', v_player_count));
  end if;

  -- Delete existing matches (idempotent)
  delete from matches where room_id = p_room_id;

  -- Create groups
  for v_group_idx in 1..v_group_count loop
    -- Extract 4 players for this group
    v_group_players := array[
      v_players[(v_group_idx - 1) * 4 + 1],
      v_players[(v_group_idx - 1) * 4 + 2],
      v_players[(v_group_idx - 1) * 4 + 3],
      v_players[(v_group_idx - 1) * 4 + 4]
    ];

    -- Round-robin: 6 matches per group (4 choose 2)
    -- Round 1: P1vP2, P3vP4
    -- Round 2: P1vP3, P2vP4
    -- Round 3: P1vP4, P2vP3

    -- Round 1
    insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
    values
      (p_room_id, format('grupo_%s_r1_m1', v_group_idx), 1, v_group_players[1], v_group_players[2], false, 'pendente'),
      (p_room_id, format('grupo_%s_r1_m2', v_group_idx), 1, v_group_players[3], v_group_players[4], false, 'pendente');

    -- Round 2
    insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
    values
      (p_room_id, format('grupo_%s_r2_m1', v_group_idx), 2, v_group_players[1], v_group_players[3], false, 'pendente'),
      (p_room_id, format('grupo_%s_r2_m2', v_group_idx), 2, v_group_players[2], v_group_players[4], false, 'pendente');

    -- Round 3
    insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
    values
      (p_room_id, format('grupo_%s_r3_m1', v_group_idx), 3, v_group_players[1], v_group_players[4], false, 'pendente'),
      (p_room_id, format('grupo_%s_r3_m2', v_group_idx), 3, v_group_players[2], v_group_players[3], false, 'pendente');
  end loop;

  return jsonb_build_object(
    'ok', true,
    'format', 'gsl',
    'player_count', v_player_count,
    'group_count', v_group_count,
    'matches_per_group', 6
  );
end;
$$;

-- -----------------------------------------------------------
-- 3. GSL PLAYOFF GENERATION
-- After group stage completes, generate elimination bracket
-- for group winners + best runner(s)-up.
-- -----------------------------------------------------------
create or replace function generate_gsl_playoffs(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_group_count int;
  v_group_idx int;
  v_winner_id uuid;
  v_runners_up uuid[];
  v_best_runner uuid;
  v_qualified uuid[];
  v_bracket_size int;
  v_rounds int;
  v_round int;
  v_match_idx int;
  v_matches_per_round int;
  v_q_count int;
  v_byes int;
  v_seed int;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode gerar playoffs');
  end if;

  -- Count groups
  select count(distinct substring(stage from 'grupo_(\d+)'))::int
  into v_group_count
  from matches where room_id = p_room_id and stage like 'grupo_%';

  -- Get group winners (most points in standings)
  v_qualified := '{}';
  for v_group_idx in 1..v_group_count loop
    select s.player_id into v_winner_id
    from standings s
    join players p on p.id = s.player_id and p.room_id = p_room_id
    join matches m on m.room_id = p_room_id and m.stage like format('grupo_%s_%%', v_group_idx)
      and (m.player_a_id = s.player_id or m.player_b_id = s.player_id)
    group by s.player_id, s.points, s.goal_difference
    order by s.points desc, s.goal_difference desc
    limit 1;

    v_qualified := array_append(v_qualified, v_winner_id);
  end loop;

  -- Get runners-up (2nd place in each group, sorted by goal difference)
  select array_agg(sub.player_id order by sub.goal_difference desc)
  into v_runners_up
  from (
    select s.player_id, s.goal_difference, s.points,
           row_number() over (
             partition by substring(m.stage from 'grupo_(\d+)')
             order by s.points desc, s.goal_difference desc
           ) as group_rank
    from standings s
    join players p on p.id = s.player_id and p.room_id = p_room_id
    join matches m on m.room_id = p_room_id and m.stage like 'grupo_%'
      and (m.player_a_id = s.player_id or m.player_b_id = s.player_id)
  ) sub
  where sub.group_rank = 2;

  -- For a full bracket we need a power of 2.
  -- Add best runners-up to fill the bracket.
  v_q_count := array_length(v_qualified, 1);

  -- Bracket size: next power of 2 >= number of qualified (group winners)
  v_bracket_size := 1;
  while v_bracket_size < v_q_count loop
    v_bracket_size := v_bracket_size * 2;
  end loop;

  -- Fill remaining spots with best runners-up
  if v_runners_up is not null then
    while array_length(v_qualified, 1) < v_bracket_size and array_length(v_runners_up, 1) > 0 loop
      v_qualified := array_append(v_qualified, v_runners_up[1]);
      v_runners_up := v_runners_up[2:];
    end loop;
  end if;

  v_q_count := array_length(v_qualified, 1);
  v_rounds := ceil(log(2, v_q_count))::int;
  v_byes := v_bracket_size - v_q_count;

  -- Generate playoff bracket
  v_seed := 1;
  for v_match_idx in 1..(v_bracket_size / 2) loop
    declare
      v_a uuid;
      v_b uuid;
    begin
      v_a := v_qualified[v_seed];
      v_seed := v_seed + 1;

      if v_seed <= v_q_count then
        v_b := v_qualified[v_seed];
        v_seed := v_seed + 1;
      else
        v_b := null;
      end if;

      if v_b is null then
        -- Bye: auto-advance
        insert into matches (room_id, stage, round_number, player_a_id, player_b_id, score_a, score_b, winner_id, allow_draw, status)
        values (p_room_id, format('gsl_playoff_r1_m%s', v_match_idx), 1, v_a, null, 1, 0, v_a, false, 'concluida');
      else
        insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
        values (p_room_id, format('gsl_playoff_r1_m%s', v_match_idx), 1, v_a, v_b, false, 'pendente');
      end if;
    end;
  end loop;

  -- Subsequent rounds (placeholders)
  for v_round in 2..v_rounds loop
    v_matches_per_round := v_bracket_size / power(2, v_round);
    for v_match_idx in 1..v_matches_per_round loop
      insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
      values (p_room_id, format('gsl_playoff_r%s_m%s', v_round, v_match_idx), v_round, null, null, false, 'pendente');
    end loop;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'qualified_count', v_q_count,
    'bracket_size', v_bracket_size,
    'rounds', v_rounds
  );
end;
$$;

-- -----------------------------------------------------------
-- 4. SWISS ROUND GENERATION
-- Generates next Swiss round based on current standings.
-- Players sorted by: points desc, goal difference desc.
-- Pairing: 1v2, 3v4, 5v6, etc.
-- Avoids rematches when possible.
-- Swiss allows draws (allow_draw = true).
-- -----------------------------------------------------------
create or replace function generate_swiss_round(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_current_round int;
  v_player_ids uuid[];
  v_player_count int;
  v_match_idx int;
  v_max_rounds int;
  v_pairs_count int;
  v_pa uuid;
  v_pb uuid;
  v_already_played boolean;
  v_attempts int;
  v_swap_idx int;
  v_temp uuid;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode gerar rodadas');
  end if;

  -- Determine current round number
  select coalesce(max(round_number), 0) into v_current_round
  from matches where room_id = p_room_id;

  v_current_round := v_current_round + 1;

  -- Max rounds for Swiss: ceil(log2(n)) — ensures a clear winner
  select count(*) into v_player_count from players where room_id = p_room_id;
  v_max_rounds := ceil(log(2, v_player_count))::int;
  if v_max_rounds < 3 then
    v_max_rounds := 3;  -- minimum 3 rounds
  end if;

  if v_current_round > v_max_rounds then
    -- Championship should be ended
    return jsonb_build_object('ok', false, 'error',
      format('Máximo de rodadas atingido (%s). Encerre o campeonato.', v_max_rounds));
  end if;

  -- Get players sorted by standings (points desc, GD desc)
  -- For round 1, use join_order; for subsequent rounds, use standings
  if v_current_round = 1 then
    select array_agg(id order by join_order)
    into v_player_ids
    from players where room_id = p_room_id and join_order is not null;
  else
    select array_agg(s.player_id order by s.points desc, s.goal_difference desc, s.goals_for desc)
    into v_player_ids
    from standings s
    join players p on p.id = s.player_id and p.room_id = p_room_id;

    -- Add players with no matches yet (0 points) at the end
    -- (shouldn't happen normally but handles edge cases)
    v_player_ids := array(
      select coalesce(s.player_id, pl.id)
      from players pl
      left join standings s on s.player_id = pl.id and s.room_id = p_room_id
      where pl.room_id = p_room_id
      order by coalesce(s.points, 0) desc, coalesce(s.goal_difference, 0) desc, coalesce(s.goals_for, 0) desc
    );
  end if;

  v_player_count := array_length(v_player_ids, 1);

  -- Odd player count: add a "bye" for the last player
  v_pairs_count := v_player_count / 2;

  -- Swiss pairing with rematch avoidance
  -- Simple greedy approach: pair adjacent players, try to avoid rematches
  -- If rematch detected, try swapping with next available player
  for v_match_idx in 1..v_pairs_count loop
    v_pa := v_player_ids[v_match_idx * 2 - 1];
    v_pb := v_player_ids[v_match_idx * 2];

    -- Check if they already played each other
    select exists(
      select 1 from matches
      where room_id = p_room_id
        and status = 'concluida'
        and ((player_a_id = v_pa and player_b_id = v_pb)
          or (player_a_id = v_pb and player_b_id = v_pa))
    ) into v_already_played;

    -- If rematch, try to swap with a later pair
    v_attempts := 0;
    while v_already_played and v_attempts < v_pairs_count - v_match_idx loop
      v_swap_idx := v_match_idx + v_attempts + 1;

      if v_swap_idx * 2 <= v_player_count then
        -- Swap player_b with the player_a of a later pair
        v_temp := v_player_ids[v_match_idx * 2];
        v_player_ids[v_match_idx * 2] := v_player_ids[v_swap_idx * 2 - 1];
        v_player_ids[v_swap_idx * 2 - 1] := v_temp;

        v_pb := v_player_ids[v_match_idx * 2];

        select exists(
          select 1 from matches
          where room_id = p_room_id
            and status = 'concluida'
            and ((player_a_id = v_pa and player_b_id = v_pb)
              or (player_a_id = v_pb and player_b_id = v_pa))
        ) into v_already_played;
      end if;

      v_attempts := v_attempts + 1;
    end loop;
  end loop;

  -- Create matches for this round
  for v_match_idx in 1..v_pairs_count loop
    v_pa := v_player_ids[v_match_idx * 2 - 1];
    v_pb := v_player_ids[v_match_idx * 2];

    if v_pa is not null and v_pb is not null then
      insert into matches (room_id, stage, round_number, player_a_id, player_b_id, allow_draw, status)
      values (
        p_room_id,
        format('suico_r%s_m%s', v_current_round, v_match_idx),
        v_current_round,
        v_pa,
        v_pb,
        true,  -- Swiss allows draws
        'pendente'
      );
    end if;
  end loop;

  -- Handle odd player count: give bye to last player
  if v_player_count % 2 = 1 then
    insert into matches (room_id, stage, round_number, player_a_id, player_b_id, score_a, score_b, winner_id, allow_draw, status)
    values (
      p_room_id,
      format('suico_r%s_bye', v_current_round),
      v_current_round,
      v_player_ids[v_player_count],  -- last unpaired player
      null,
      1, 0,  -- 1-0 (not 0-0 to avoid constraint violation)
      v_player_ids[v_player_count],
      true,
      'concluida'
    );
  end if;

  return jsonb_build_object(
    'ok', true,
    'format', 'suico',
    'round', v_current_round,
    'max_rounds', v_max_rounds,
    'matches_created', v_pairs_count + (case when v_player_count % 2 = 1 then 1 else 0 end)
  );
end;
$$;

-- -----------------------------------------------------------
-- 5. ADVANCE ELIMINATION BRACKET
-- After a match concludes in elimination format,
-- advance the winner to the next round's match.
-- Called by enter_score (in 0004).
-- -----------------------------------------------------------
create or replace function advance_elimination_bracket(
  p_room_id uuid,
  p_match_id uuid,
  p_winner_id uuid
)
returns boolean
language plpgsql
security definer
as $$
declare
  v_match matches%rowtype;
  v_next_round int;
  v_next_match_idx int;
  v_next_stage text;
  v_next_match matches%rowtype;
  v_round_match_count int;
  v_match_position int;
begin
  select * into v_match from matches where id = p_match_id and room_id = p_room_id;
  if not found then return false; end if;

  v_next_round := v_match.round_number + 1;

  -- Calculate which match in the next round this winner goes to
  -- Count matches in the same round before this one to determine position
  select count(*) into v_match_position
  from matches
  where room_id = p_room_id
    and round_number = v_match.round_number
    and created_at < v_match.created_at;

  v_next_match_idx := (v_match_position / 2) + 1;

  -- Determine next stage name
  if v_match.stage like 'elim_%' then
    v_next_stage := format('elim_r%s_m%s', v_next_round, v_next_match_idx);
  elsif v_match.stage like 'gsl_playoff_%' then
    v_next_stage := format('gsl_playoff_r%s_m%s', v_next_round, v_next_match_idx);
  else
    return false;
  end if;

  -- Find the next round match
  select * into v_next_match
  from matches
  where room_id = p_room_id and stage = v_next_stage
  limit 1;

  if not found then
    -- No next round match exists — this was the final
    return true;
  end if;

  -- Place winner in the next match (player_a or player_b)
  if v_next_match.player_a_id is null then
    update matches set player_a_id = p_winner_id where id = v_next_match.id;
  elsif v_next_match.player_b_id is null then
    update matches set player_b_id = p_winner_id where id = v_next_match.id;
  else
    -- Both slots filled? Shouldn't happen
    return false;
  end if;

  return true;
end;
$$;

-- -----------------------------------------------------------
-- 6. CHECK ROUND COMPLETION
-- Checks if all matches in a given round/stage are complete.
-- Used to trigger next round generation or championship end.
-- -----------------------------------------------------------
create or replace function check_round_completion(p_room_id uuid, p_stage_prefix text)
returns jsonb
language plpgsql
stable
as $$
declare
  v_total int;
  v_completed int;
  v_all_done boolean;
begin
  select count(*), count(*) filter (where status = 'concluida')
  into v_total, v_completed
  from matches
  where room_id = p_room_id and stage like p_stage_prefix || '%';

  v_all_done := (v_total > 0 and v_total = v_completed);

  return jsonb_build_object(
    'ok', true,
    'stage_prefix', p_stage_prefix,
    'total', v_total,
    'completed', v_completed,
    'all_done', v_all_done
  );
end;
$$;

-- -----------------------------------------------------------
-- 7. CHECK GSL GROUP STAGE COMPLETE
-- Returns group standings and checks if all group matches done.
-- -----------------------------------------------------------
create or replace function check_gsl_group_stage(p_room_id uuid)
returns jsonb
language plpgsql
stable
as $$
declare
  v_group_count int;
  v_all_complete boolean;
  v_group_idx int;
  v_group_complete boolean;
  v_groups jsonb;
begin
  -- Count distinct groups
  select count(distinct substring(stage from 'grupo_(\d+)'))::int
  into v_group_count
  from matches where room_id = p_room_id and stage like 'grupo_%';

  v_all_complete := true;

  select jsonb_agg(jsonb_build_object(
    'group_num', sub.group_num,
    'matches', sub.matches
  )) into v_groups
  from (
    select
      substring(m.stage from 'grupo_(\d+)') as group_num,
      jsonb_agg(
        jsonb_build_object(
          'stage', m.stage,
          'status', m.status::text,
          'player_a', (select name from players where id = m.player_a_id),
          'player_b', (select name from players where id = m.player_b_id),
          'score_a', m.score_a,
          'score_b', m.score_b,
          'winner', (select name from players where id = m.winner_id)
        ) order by m.round_number
      ) as matches
    from matches m
    where m.room_id = p_room_id and m.stage like 'grupo_%'
    group by substring(m.stage from 'grupo_(\d+)')
  ) sub;

  -- Check if all group matches are done
  select not exists(
    select 1 from matches
    where room_id = p_room_id
      and stage like 'grupo_%'
      and status = 'pendente'
  ) into v_all_complete;

  return jsonb_build_object(
    'ok', true,
    'group_count', v_group_count,
    'all_complete', v_all_complete,
    'groups', coalesce(v_groups, '[]'::jsonb)
  );
end;
$$;
-- ============================================================
-- 0004_room_management.sql
-- EA FC Championship Platform – Room Lifecycle, Score Entry,
-- Organizer Operations
-- ============================================================

-- -----------------------------------------------------------
-- 1. CREATE ROOM
-- Organizer creates a room with auto-generated code.
-- Optionally adds themselves as a player.
-- Returns room code for sharing.
-- -----------------------------------------------------------
create or replace function create_room(
  p_organizer_plays boolean,
  p_organizer_name text default null
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_code text;
  v_room_id uuid;
  v_organizer_player_id uuid;
begin
  -- Must be authenticated
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'error', 'Autenticação necessária');
  end if;

  -- Generate unique room code
  v_code := generate_room_code();

  -- Create room
  insert into rooms (code, organizer_auth_uid, organizer_plays, status)
  values (v_code, auth.uid(), p_organizer_plays, 'cadastro')
  returning id into v_room_id;

  -- If organizer plays, create their player record
  if p_organizer_plays then
    if p_organizer_name is null or trim(p_organizer_name) = '' then
      p_organizer_name := 'Organizador';
    end if;

    insert into players (room_id, name, auth_uid, is_organizer)
    values (v_room_id, p_organizer_name, auth.uid(), true)
    returning id into v_organizer_player_id;
  end if;

  return jsonb_build_object(
    'ok', true,
    'room_id', v_room_id,
    'code', v_code,
    'organizer_plays', p_organizer_plays,
    'organizer_player_id', v_organizer_player_id
  );
end;
$$;

-- -----------------------------------------------------------
-- 2. ADD PLAYER
-- Organizer adds a player to the room (during cadastro phase).
-- -----------------------------------------------------------
create or replace function add_player(
  p_room_id uuid,
  p_name text
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_player_id uuid;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode adicionar jogadores');
  end if;

  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está na fase de cadastro');
  end if;

  -- Check for duplicate name
  if exists (select 1 from players where room_id = p_room_id and name = p_name) then
    return jsonb_build_object('ok', false, 'error', 'Já existe um jogador com esse nome nesta sala');
  end if;

  insert into players (room_id, name, is_organizer)
  values (p_room_id, p_name, false)
  returning id into v_player_id;

  return jsonb_build_object(
    'ok', true,
    'player_id', v_player_id,
    'name', p_name
  );
end;
$$;

-- -----------------------------------------------------------
-- 3. ADD TEAM
-- Organizer adds a team to the pool (during cadastro phase).
-- -----------------------------------------------------------
create or replace function add_team(
  p_room_id uuid,
  p_name text
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_team_id uuid;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode adicionar times');
  end if;

  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está na fase de cadastro');
  end if;

  -- Check for duplicate name
  if exists (select 1 from teams where room_id = p_room_id and name = p_name) then
    return jsonb_build_object('ok', false, 'error', 'Já existe um time com esse nome nesta sala');
  end if;

  insert into teams (room_id, name)
  values (p_room_id, p_name)
  returning id into v_team_id;

  return jsonb_build_object(
    'ok', true,
    'team_id', v_team_id,
    'name', p_name
  );
end;
$$;

-- -----------------------------------------------------------
-- 4. ADD PLAYERS BATCH
-- Organizer adds multiple players at once.
-- Names passed as array.
-- -----------------------------------------------------------
create or replace function add_players_batch(
  p_room_id uuid,
  p_names text[]
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_result jsonb := '[]'::jsonb;
  v_name text;
  v_player_id uuid;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode adicionar jogadores');
  end if;

  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está na fase de cadastro');
  end if;

  foreach v_name in array p_names loop
    if trim(v_name) != '' and not exists (
      select 1 from players where room_id = p_room_id and name = v_name
    ) then
      insert into players (room_id, name, is_organizer)
      values (p_room_id, v_name, false)
      returning id into v_player_id;

      v_result := v_result || jsonb_build_object(
        'player_id', v_player_id,
        'name', v_name
      );
    end if;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'added', jsonb_array_length(v_result),
    'players', v_result
  );
end;
$$;

-- -----------------------------------------------------------
-- 5. ADD TEAMS BATCH
-- Organizer adds multiple teams at once.
-- -----------------------------------------------------------
create or replace function add_teams_batch(
  p_room_id uuid,
  p_names text[]
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_result jsonb := '[]'::jsonb;
  v_name text;
  v_team_id uuid;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode adicionar times');
  end if;

  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está na fase de cadastro');
  end if;

  foreach v_name in array p_names loop
    if trim(v_name) != '' and not exists (
      select 1 from teams where room_id = p_room_id and name = v_name
    ) then
      insert into teams (room_id, name)
      values (p_room_id, v_name)
      returning id into v_team_id;

      v_result := v_result || jsonb_build_object(
        'team_id', v_team_id,
        'name', v_name
      );
    end if;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'added', jsonb_array_length(v_result),
    'teams', v_result
  );
end;
$$;

-- -----------------------------------------------------------
-- 6. SET FORMAT
-- Organizer explicitly sets the tournament format.
-- -----------------------------------------------------------
create or replace function set_format(
  p_room_id uuid,
  p_format tournament_format
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_player_count int;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode definir o formato');
  end if;

  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Formato só pode ser definido na fase de cadastro');
  end if;

  -- Validate GSL constraint
  if p_format = 'gsl' then
    select count(*) into v_player_count from players where room_id = p_room_id;
    if v_player_count % 4 != 0 or v_player_count < 4 or v_player_count > 16 then
      return jsonb_build_object('ok', false, 'error',
        'GSL requer entre 4 e 16 jogadores em múltiplos de 4');
    end if;
  end if;

  update rooms set format = p_format where id = p_room_id;

  return jsonb_build_object(
    'ok', true,
    'format', p_format::text
  );
end;
$$;

-- -----------------------------------------------------------
-- 7. JOIN ROOM
-- Player joins a room using the code and selects their name.
-- Sets auth_uid on the player record (claim identity).
-- -----------------------------------------------------------
create or replace function join_room(
  p_code text,
  p_player_id uuid
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_player players%rowtype;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'error', 'Autenticação necessária');
  end if;

  -- Find room by code
  select * into v_room from rooms where code = p_code and deleted_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Código de sala inválido');
  end if;

  -- Room must not be ended
  if v_room.status = 'encerrado' then
    return jsonb_build_object('ok', false, 'error', 'Sala já encerrada');
  end if;

  -- Find the player
  select * into v_player from players where id = p_player_id and room_id = v_room.id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Jogador não encontrado nesta sala');
  end if;

  -- Player must be unclaimed
  if v_player.auth_uid is not null then
    if v_player.auth_uid = auth.uid() then
      -- Already linked to this device
      return jsonb_build_object(
        'ok', true,
        'already_linked', true,
        'room_id', v_room.id,
        'player_id', v_player.id,
        'name', v_player.name
      );
    else
      return jsonb_build_object('ok', false, 'error', 'Esse jogador já foi vinculado a outro dispositivo');
    end if;
  end if;

  -- Claim the player identity
  update players set auth_uid = auth.uid() where id = p_player_id;

  return jsonb_build_object(
    'ok', true,
    'room_id', v_room.id,
    'player_id', v_player.id,
    'name', v_player.name,
    'is_organizer', v_player.is_organizer
  );
end;
$$;

-- -----------------------------------------------------------
-- 8. ENTER SCORE
-- Organizer enters the score for a match.
-- Validates: match belongs to room, organizer is authenticated,
-- score is valid (no draw if allow_draw = false).
-- Triggers bracket advancement for elimination formats.
-- -----------------------------------------------------------
create or replace function enter_score(
  p_match_id uuid,
  p_score_a int,
  p_score_b int
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_match matches%rowtype;
  v_room rooms%rowtype;
  v_winner_id uuid;
  v_format tournament_format;
  v_round_check jsonb;
  v_next_round int;
  v_all_rounds_done boolean;
begin
  -- Load match
  select * into v_match from matches where id = p_match_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Partida não encontrada');
  end if;

  -- Load room
  select * into v_room from rooms where id = v_match.room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  -- Must be organizer
  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode registrar placares');
  end if;

  -- Room must be in progress
  if v_room.status != 'em_andamento' then
    return jsonb_build_object('ok', false, 'error', 'Sala não está em andamento');
  end if;

  -- Match must be pending
  if v_match.status != 'pendente' then
    return jsonb_build_object('ok', false, 'error', 'Partida já foi concluída');
  end if;

  -- Validate scores
  if p_score_a < 0 or p_score_b < 0 then
    return jsonb_build_object('ok', false, 'error', 'Placar não pode ser negativo');
  end if;

  -- Validate no draw when not allowed
  if p_score_a = p_score_b and v_match.allow_draw = false then
    return jsonb_build_object('ok', false, 'error', 'Empate não é permitido neste formato');
  end if;

  -- Determine winner
  if p_score_a > p_score_b then
    v_winner_id := v_match.player_a_id;
  elsif p_score_b > p_score_a then
    v_winner_id := v_match.player_b_id;
  else
    v_winner_id := null;  -- draw
  end if;

  -- Update match
  update matches
  set score_a = p_score_a,
      score_b = p_score_b,
      winner_id = v_winner_id,
      status = 'concluida'
  where id = p_match_id;

  -- Handle bracket advancement for elimination formats
  v_format := v_room.format;

  if v_format = 'eliminacao_simples' and v_winner_id is not null then
    -- Advance winner in the bracket
    perform advance_elimination_bracket(v_room.id, p_match_id, v_winner_id);

    -- Check if final was played
    if v_match.stage = 'elim_final' then
      perform end_championship(v_room.id);
      return jsonb_build_object(
        'ok', true,
        'champion', (select name from players where id = v_winner_id),
        'championship_ended', true
      );
    end if;

  elsif v_format = 'gsl' then
    -- If group stage match
    if v_match.stage like 'grupo_%' then
      -- Check if all group matches are done
      v_round_check := check_gsl_group_stage(v_room.id);
      if (v_round_check->>'all_done')::boolean then
        -- Generate playoffs
        perform generate_gsl_playoffs(v_room.id);
      end if;
    elsif v_match.stage like 'gsl_playoff_%' and v_winner_id is not null then
      -- Advance in playoff bracket
      perform advance_elimination_bracket(v_room.id, p_match_id, v_winner_id);

      -- Check if final
      if v_match.stage like '%_final' then
        perform end_championship(v_room.id);
        return jsonb_build_object(
          'ok', true,
          'champion', (select name from players where id = v_winner_id),
          'championship_ended', true
        );
      end if;
    end if;

  elsif v_format = 'suico' then
    -- Check if current Swiss round is complete
    v_round_check := check_round_completion(
      v_room.id,
      'suico_r' || v_match.round_number::text
    );

    if (v_round_check->>'all_done')::boolean then
      -- Check if we need another round or can end championship
      v_next_round := v_match.round_number + 1;
      declare
        v_max_rounds int;
        v_player_count int;
        v_unique_winners int;
        v_top_points int;
        v_second_points int;
      begin
        select count(*) into v_player_count from players where room_id = v_room.id;
        v_max_rounds := ceil(log(2, v_player_count))::int;
        if v_max_rounds < 3 then v_max_rounds := 3; end if;

        -- Check if there's a clear winner (top point gap > remaining possible points)
        select max(points), max(points) filter (where rn = 2)
        into v_top_points, v_second_points
        from (
          select points, row_number() over (order by points desc, goal_difference desc) as rn
          from standings where room_id = v_room.id
        ) sub;

        -- Generate next round if:
        -- 1. Haven't reached max rounds, AND
        -- 2. No clear winner yet (top 2 gap <= 3, since max gain per round = 3)
        if v_next_round <= v_max_rounds then
          if v_second_points is null or (v_top_points - v_second_points) <= 3 then
            perform generate_swiss_round(v_room.id);
          else
            -- Clear winner, end championship
            perform end_championship(v_room.id);
            return jsonb_build_object(
              'ok', true,
              'championship_ended', true
            );
          end if;
        else
          -- Max rounds reached
          perform end_championship(v_room.id);
          return jsonb_build_object(
            'ok', true,
            'championship_ended', true
          );
        end if;
      end;
    end if;
  end if;

  return jsonb_build_object(
    'ok', true,
    'match_id', p_match_id,
    'score_a', p_score_a,
    'score_b', p_score_b,
    'winner_id', v_winner_id,
    'winner_name', (select name from players where id = v_winner_id)
  );
end;
$$;

-- -----------------------------------------------------------
-- 9. END CHAMPIONSHIP
-- Marks room as 'encerrado' and sets ended_at.
-- Room becomes read-only (code expires).
-- -----------------------------------------------------------
create or replace function end_championship(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_champion_id uuid;
  v_champion_name text;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode encerrar');
  end if;

  -- Determine champion based on format
  case v_room.format
    when 'eliminacao_simples' then
      -- Winner of the final match
      select winner_id into v_champion_id
      from matches where room_id = p_room_id and stage = 'elim_final';
    when 'gsl' then
      -- Winner of the playoff final
      select winner_id into v_champion_id
      from matches where room_id = p_room_id and stage like '%_final'
      order by created_at desc limit 1;
    when 'suico' then
      -- Top of standings
      select player_id into v_champion_id
      from standings where room_id = p_room_id
      order by points desc, goal_difference desc, goals_for desc
      limit 1;
  end case;

  if v_champion_id is not null then
    select name into v_champion_name from players where id = v_champion_id;
  end if;

  -- End the room
  update rooms
  set status = 'encerrado',
      ended_at = now()
  where id = p_room_id;

  return jsonb_build_object(
    'ok', true,
    'champion_id', v_champion_id,
    'champion_name', v_champion_name,
    'ended_at', now()
  );
end;
$$;

-- -----------------------------------------------------------
-- 10. SOFT DELETE ROOM
-- Organizer hides the room (sets deleted_at).
-- Room is no longer visible but data is preserved.
-- -----------------------------------------------------------
create or replace function soft_delete_room(p_room_id uuid)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode excluir a sala');
  end if;

  update rooms set deleted_at = now() where id = p_room_id;

  return jsonb_build_object('ok', true, 'deleted_at', now());
end;
$$;

-- -----------------------------------------------------------
-- 11. RELINK PLAYER
-- Organizer rebinds a player to a new device/auth_uid.
-- Used when a player changes device or loses their session.
-- -----------------------------------------------------------
create or replace function relink_player(
  p_player_id uuid,
  p_new_auth_uid uuid
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_player players%rowtype;
  v_room rooms%rowtype;
begin
  select * into v_player from players where id = p_player_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Jogador não encontrado');
  end if;

  select * into v_room from rooms where id = v_player.room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode revincular jogadores');
  end if;

  -- Update the player's auth_uid
  update players set auth_uid = p_new_auth_uid where id = p_player_id;

  return jsonb_build_object(
    'ok', true,
    'player_id', p_player_id,
    'name', v_player.name,
    'new_auth_uid', p_new_auth_uid
  );
end;
$$;

-- -----------------------------------------------------------
-- 12. REMOVE PLAYER
-- Organizer removes a player during cadastro phase.
-- Cannot remove organizer-player if they play.
-- -----------------------------------------------------------
create or replace function remove_player(
  p_room_id uuid,
  p_player_id uuid
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_player players%rowtype;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode remover jogadores');
  end if;

  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Só é possível remover jogadores na fase de cadastro');
  end if;

  select * into v_player from players where id = p_player_id and room_id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Jogador não encontrado nesta sala');
  end if;

  if v_player.is_organizer then
    return jsonb_build_object('ok', false, 'error', 'Não é possível remover o organizador');
  end if;

  -- Delete the player (cascade will handle teams if assigned)
  delete from players where id = p_player_id;

  return jsonb_build_object('ok', true, 'removed_player_id', p_player_id);
end;
$$;

-- -----------------------------------------------------------
-- 13. REMOVE TEAM
-- Organizer removes a team during cadastro phase.
-- Cannot remove an already assigned team.
-- -----------------------------------------------------------
create or replace function remove_team(
  p_room_id uuid,
  p_team_id uuid
)
returns jsonb
language plpgsql
security definer
as $$
declare
  v_room rooms%rowtype;
  v_team teams%rowtype;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.organizer_auth_uid != auth.uid() then
    return jsonb_build_object('ok', false, 'error', 'Apenas o organizador pode remover times');
  end if;

  if v_room.status != 'cadastro' then
    return jsonb_build_object('ok', false, 'error', 'Só é possível remover times na fase de cadastro');
  end if;

  select * into v_team from teams where id = p_team_id and room_id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Time não encontrado nesta sala');
  end if;

  if v_team.owner_player_id is not null then
    return jsonb_build_object('ok', false, 'error', 'Não é possível remover um time já escolhido');
  end if;

  delete from teams where id = p_team_id;

  return jsonb_build_object('ok', true, 'removed_team_id', p_team_id);
end;
$$;

-- -----------------------------------------------------------
-- 14. GET ROOM INFO
-- Returns comprehensive room info including players, teams,
-- and current status. Useful for initial page load.
-- -----------------------------------------------------------
create or replace function get_room_info(p_room_id uuid)
returns jsonb
language plpgsql
stable
as $$
declare
  v_room rooms%rowtype;
begin
  select * into v_room from rooms where id = p_room_id and deleted_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  return jsonb_build_object(
    'ok', true,
    'room', row_to_json(v_room),
    'players', (
      select jsonb_agg(jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'auth_uid', p.auth_uid,
        'join_order', p.join_order,
        'is_organizer', p.is_organizer,
        'team_id', (select id from teams where owner_player_id = p.id and room_id = p_room_id),
        'team_name', (select name from teams where owner_player_id = p.id and room_id = p_room_id)
      ) order by p.join_order nulls first, p.name)
      from players p where p.room_id = p_room_id
    ),
    'teams', (
      select jsonb_agg(jsonb_build_object(
        'id', t.id,
        'name', t.name,
        'owner_player_id', t.owner_player_id,
        'owner_name', (select name from players where id = t.owner_player_id)
      ) order by t.name)
      from teams t where t.room_id = p_room_id
    ),
    'standings', (
      select jsonb_agg(jsonb_build_object(
        'player_id', s.player_id,
        'name', (select name from players where id = s.player_id),
        'matches_played', s.matches_played,
        'wins', s.wins,
        'draws', s.draws,
        'losses', s.losses,
        'goals_for', s.goals_for,
        'goals_against', s.goals_against,
        'goal_difference', s.goal_difference,
        'points', s.points
      ) order by s.points desc, s.goal_difference desc, s.goals_for desc)
      from standings s where s.room_id = p_room_id
    )
  );
end;
$$;

-- -----------------------------------------------------------
-- 15. GET ROOM BY CODE
-- Lookup room info by code (for joining).
-- -----------------------------------------------------------
create or replace function get_room_by_code(p_code text)
returns jsonb
language plpgsql
stable
as $$
declare
  v_room rooms%rowtype;
  v_room_id uuid;
begin
  select * into v_room from rooms where code = p_code and deleted_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Código de sala inválido ou sala excluída');
  end if;

  v_room_id := v_room.id;

  return jsonb_build_object(
    'ok', true,
    'room_id', v_room_id,
    'code', v_room.code,
    'status', v_room.status::text,
    'format', v_room.format::text,
    'organizer_plays', v_room.organizer_plays,
    'players', (
      select jsonb_agg(jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'is_organizer', p.is_organizer,
        'auth_uid_set', (p.auth_uid is not null)
      ) order by p.name)
      from players p where p.room_id = v_room_id
    )
  );
end;
$$;

-- -----------------------------------------------------------
-- 16. GET CHAMPION
-- Returns the champion of an ended championship.
-- -----------------------------------------------------------
create or replace function get_champion(p_room_id uuid)
returns jsonb
language plpgsql
stable
as $$
declare
  v_room rooms%rowtype;
  v_champion_id uuid;
  v_champion_name text;
  v_team_name text;
begin
  select * into v_room from rooms where id = p_room_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sala não encontrada');
  end if;

  if v_room.status != 'encerrado' then
    return jsonb_build_object('ok', false, 'error', 'Campeonato ainda não encerrado');
  end if;

  -- Determine champion based on format
  case v_room.format
    when 'eliminacao_simples' then
      select winner_id into v_champion_id
      from matches where room_id = p_room_id and stage = 'elim_final';
    when 'gsl' then
      select winner_id into v_champion_id
      from matches where room_id = p_room_id and stage like '%_final'
      order by created_at desc limit 1;
    when 'suico' then
      select player_id into v_champion_id
      from standings where room_id = p_room_id
      order by points desc, goal_difference desc, goals_for desc
      limit 1;
  end case;

  if v_champion_id is not null then
    select name into v_champion_name from players where id = v_champion_id;
    select name into v_team_name from teams where owner_player_id = v_champion_id and room_id = p_room_id;
  end if;

  return jsonb_build_object(
    'ok', true,
    'champion_id', v_champion_id,
    'champion_name', v_champion_name,
    'team_name', v_team_name
  );
end;
$$;

-- -----------------------------------------------------------
-- 17. ANONYMOUS AUTH HELPER
-- This function doesn't create auth users - that's handled by
-- the Supabase client SDK. But we provide a function to
-- verify/refresh the link between auth_uid and player.
-- -----------------------------------------------------------
create or replace function get_my_player(p_room_id uuid)
returns jsonb
language plpgsql
stable
as $$
declare
  v_player players%rowtype;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'error', 'Não autenticado');
  end if;

  select * into v_player
  from players
  where room_id = p_room_id and auth_uid = auth.uid();

  if not found then
    return jsonb_build_object('ok', false, 'error', 'Jogador não vinculado a este dispositivo');
  end if;

  return jsonb_build_object(
    'ok', true,
    'player_id', v_player.id,
    'name', v_player.name,
    'is_organizer', v_player.is_organizer,
    'join_order', v_player.join_order,
    'team_id', (select id from teams where owner_player_id = v_player.id and room_id = p_room_id),
    'team_name', (select name from teams where owner_player_id = v_player.id and room_id = p_room_id)
  );
end;
$$;
