import { supabase } from './supabase'

// ========== AUTH ==========

export async function signInAnonymously() {
  const { data, error } = await supabase.auth.signInAnonymously()
  if (error) throw error
  return data
}

export async function getSession() {
  const { data: { session } } = await supabase.auth.getSession()
  return session
}

// ========== ROOM ==========

export async function createRoom(organizerPlays: boolean, organizerName?: string) {
  const { data, error } = await supabase.rpc('create_room', {
    p_organizer_plays: organizerPlays,
    p_organizer_name: organizerName || null,
  })
  if (error) throw error
  return data
}

export async function getRoomByCode(code: string) {
  const { data, error } = await supabase.rpc('get_room_by_code', { p_code: code })
  if (error) throw error
  return data
}

export async function getRoomInfo(roomId: string) {
  const { data, error } = await supabase.rpc('get_room_info', { p_room_id: roomId })
  if (error) throw error
  return data
}

export async function joinRoom(code: string, playerId: string) {
  const { data, error } = await supabase.rpc('join_room', {
    p_code: code,
    p_player_id: playerId,
  })
  if (error) throw error
  return data
}

export async function softDeleteRoom(roomId: string) {
  const { data, error } = await supabase.rpc('soft_delete_room', { p_room_id: roomId })
  if (error) throw error
  return data
}

// ========== PLAYERS ==========

export async function addPlayersBatch(roomId: string, names: string[]) {
  const { data, error } = await supabase.rpc('add_players_batch', {
    p_room_id: roomId,
    p_names: names,
  })
  if (error) throw error
  return data
}

export async function removePlayer(roomId: string, playerId: string) {
  const { data, error } = await supabase.rpc('remove_player', {
    p_room_id: roomId,
    p_player_id: playerId,
  })
  if (error) throw error
  return data
}

// ========== TEAMS ==========

export async function addTeamsBatch(roomId: string, names: string[]) {
  const { data, error } = await supabase.rpc('add_teams_batch', {
    p_room_id: roomId,
    p_names: names,
  })
  if (error) throw error
  return data
}

export async function removeTeam(roomId: string, teamId: string) {
  const { data, error } = await supabase.rpc('remove_team', {
    p_room_id: roomId,
    p_team_id: teamId,
  })
  if (error) throw error
  return data
}

// ========== FORMAT ==========

export async function setFormat(roomId: string, format: string) {
  const { data, error } = await supabase.rpc('set_format', {
    p_room_id: roomId,
    p_format: format,
  })
  if (error) throw error
  return data
}

// ========== DRAFT ==========

export async function createDraft(roomId: string) {
  const { data, error } = await supabase.rpc('create_draft', { p_room_id: roomId })
  if (error) throw error
  return data
}

export async function spinRoulette(roomId: string) {
  const { data, error } = await supabase.rpc('spin_roulette', { p_room_id: roomId })
  if (error) throw error
  return data
}

export async function draftPickTeam(roomId: string, teamId: string) {
  const { data, error } = await supabase.rpc('draft_pick_team', {
    p_room_id: roomId,
    p_team_id: teamId,
  })
  if (error) throw error
  return data
}

export async function draftVetoTeam(roomId: string, teamId: string) {
  const { data, error } = await supabase.rpc('draft_veto_team', {
    p_room_id: roomId,
    p_team_id: teamId,
  })
  if (error) throw error
  return data
}

export async function getDraftState(roomId: string) {
  const { data, error } = await supabase.rpc('get_draft_state', { p_room_id: roomId })
  if (error) throw error
  return data
}

// ========== MATCHES ==========

export async function enterScore(matchId: string, scoreA: number, scoreB: number) {
  const { data, error } = await supabase.rpc('enter_score', {
    p_match_id: matchId,
    p_score_a: scoreA,
    p_score_b: scoreB,
  })
  if (error) throw error
  return data
}

export async function generateSwissRound(roomId: string) {
  const { data, error } = await supabase.rpc('generate_swiss_round', { p_room_id: roomId })
  if (error) throw error
  return data
}

// ========== CHAMPION ==========

export async function getChampion(roomId: string) {
  const { data, error } = await supabase.rpc('get_champion', { p_room_id: roomId })
  if (error) throw error
  return data
}

export async function getMyPlayer(roomId: string) {
  const { data, error } = await supabase.rpc('get_my_player', { p_room_id: roomId })
  if (error) throw error
  return data
}
