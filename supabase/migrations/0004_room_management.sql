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
