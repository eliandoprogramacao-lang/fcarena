-- ============================================================
-- 0005_rls_select_restrict.sql
-- Fix: Restrict SELECT policies to room members only
-- Previously: using(true) allowed any authenticated user
--   to read ALL rooms, players, teams, matches, draft_state
-- Now: Only the room organizer or a player in that room can read.
-- Note: RPCs use SECURITY DEFINER and bypass RLS, so the
--   get_room_by_code join flow still works without public SELECT.
-- ============================================================

-- ===== ROOMS =====
-- Users can read rooms they organize or belong to as a player.
-- Also allow reading any non-deleted room (needed before joining,
-- since the user doesn't have a player record yet — but only
-- via RPC get_room_by_code which is security definer).
-- For direct REST API access, restrict to organizer/member.
DROP POLICY IF EXISTS "Rooms are readable by all" ON rooms;
CREATE POLICY "Rooms readable by organizer or room member"
  ON rooms FOR SELECT
  USING (
    organizer_auth_uid = auth.uid()
    OR
    exists (
      select 1 from players p
      where p.room_id = rooms.id and p.auth_uid = auth.uid()
    )
  );

-- ===== PLAYERS =====
DROP POLICY IF EXISTS "Players are readable by all" ON players;
CREATE POLICY "Players readable by organizer or room member"
  ON players FOR SELECT
  USING (
    exists (
      select 1 from rooms r
      where r.id = players.room_id and r.organizer_auth_uid = auth.uid()
    )
    OR
    exists (
      select 1 from players p
      where p.room_id = players.room_id and p.auth_uid = auth.uid()
    )
  );

-- ===== TEAMS =====
DROP POLICY IF EXISTS "Teams are readable by all" ON teams;
CREATE POLICY "Teams readable by organizer or room member"
  ON teams FOR SELECT
  USING (
    exists (
      select 1 from rooms r
      where r.id = teams.room_id and r.organizer_auth_uid = auth.uid()
    )
    OR
    exists (
      select 1 from players p
      where p.room_id = teams.room_id and p.auth_uid = auth.uid()
    )
  );

-- ===== DRAFT_STATE =====
DROP POLICY IF EXISTS "Draft state is readable by all" ON draft_state;
CREATE POLICY "Draft state readable by organizer or room member"
  ON draft_state FOR SELECT
  USING (
    exists (
      select 1 from rooms r
      where r.id = draft_state.room_id and r.organizer_auth_uid = auth.uid()
    )
    OR
    exists (
      select 1 from players p
      where p.room_id = draft_state.room_id and p.auth_uid = auth.uid()
    )
  );

-- ===== MATCHES =====
DROP POLICY IF EXISTS "Matches are readable by all" ON matches;
CREATE POLICY "Matches readable by organizer or room member"
  ON matches FOR SELECT
  USING (
    exists (
      select 1 from rooms r
      where r.id = matches.room_id and r.organizer_auth_uid = auth.uid()
    )
    OR
    exists (
      select 1 from players p
      where p.room_id = matches.room_id and p.auth_uid = auth.uid()
    )
  );
