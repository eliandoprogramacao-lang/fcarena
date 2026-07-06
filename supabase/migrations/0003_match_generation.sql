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
