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
