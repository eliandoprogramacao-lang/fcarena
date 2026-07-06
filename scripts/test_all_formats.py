#!/usr/bin/env python3
"""Test all 3 formats + join room flow"""
import requests, json, os

PROJECT_REF = "rbtxkyddcvnlgxmjpedd"

# Get API keys
keys_url = f"https://api.supabase.com/v1/projects/{PROJECT_REF}/api-keys"
keys_headers = {
    "Authorization": f"Bearer {os.environ.get('SUPABASE_ACCESS_TOKEN', '')}",
    "Content-Type": "application/json",
}
r = requests.get(keys_url, headers=keys_headers, timeout=30)
keys = r.json()
anon_key = [k['api_key'] for k in keys if k['name'] == 'anon'][0]

def new_session():
    """Create a new anonymous auth session."""
    auth_url = f"https://{PROJECT_REF}.supabase.co/auth/v1/signup"
    auth_headers = {"apikey": anon_key, "Content-Type": "application/json"}
    r = requests.post(auth_url, headers=auth_headers, json={}, timeout=15)
    token = r.json()['access_token']
    return {
        "apikey": anon_key,
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
    }

BASE = f"https://{PROJECT_REF}.supabase.co/rest/v1/rpc"

def complete_draft(headers, room_id, player_count):
    """Complete the full draft for a room."""
    r = requests.post(f"{BASE}/spin_roulette", headers=headers, json={"p_room_id": room_id}, timeout=15)
    if not r.json().get('ok'):
        print(f"  Roulette failed: {r.json()}")
        return

    for i in range(player_count):
        r = requests.post(f"{BASE}/get_draft_state", headers=headers, json={"p_room_id": room_id}, timeout=15)
        state = r.json()
        if state.get('phase') == 'concluido':
            break
        available = state.get('available_teams', [])
        vetoed_id = state.get('vetoed_team_id')
        pickable = [t for t in available if t['id'] != vetoed_id]
        if not pickable:
            break
        r = requests.post(f"{BASE}/draft_pick_team", headers=headers, json={
            "p_room_id": room_id, "p_team_id": pickable[0]['id']
        }, timeout=15)
        pick = r.json()
        if pick.get('action') == 'draft_complete':
            break
        if pick.get('must_veto'):
            r = requests.post(f"{BASE}/get_draft_state", headers=headers, json={"p_room_id": room_id}, timeout=15)
            remaining = r.json().get('available_teams', [])
            if remaining:
                requests.post(f"{BASE}/draft_veto_team", headers=headers, json={
                    "p_room_id": room_id, "p_team_id": remaining[0]['id']
                }, timeout=15)

# ============= TEST 1: Eliminação Simples (3 players) =============
print("=" * 50)
print("TEST 1: Eliminação Simples (3 players)")
print("=" * 50)

h = new_session()
r = requests.post(f"{BASE}/create_room", headers=h, json={
    "p_organizer_plays": True, "p_organizer_name": "Org"
}, timeout=15)
room_id = r.json()['room_id']
code = r.json()['code']

requests.post(f"{BASE}/add_players_batch", headers=h, json={
    "p_room_id": room_id, "p_names": ["P2", "P3"]
}, timeout=15)
requests.post(f"{BASE}/add_teams_batch", headers=h, json={
    "p_room_id": room_id, "p_names": ["T1", "T2", "T3", "T4", "T5"]
}, timeout=15)
requests.post(f"{BASE}/create_draft", headers=h, json={"p_room_id": room_id}, timeout=15)
complete_draft(h, room_id, 3)

# Check matches
match_url = f"https://{PROJECT_REF}.supabase.co/rest/v1/matches"
r = requests.get(f"{match_url}?room_id=eq.{room_id}&select=stage,round_number,status&order=round_number,stage", headers=h, timeout=15)
matches = r.json()
print(f"Matches: {len(matches)}")
for m in matches:
    print(f"  [{m['stage']}] R{m['round_number']} - {m['status']}")

# Enter all scores to complete bracket
r = requests.get(f"{match_url}?room_id=eq.{room_id}&status=eq.pendente&player_a_id=not.is.null&player_b_id=not.is.null&select=id,stage&limit=1", headers=h, timeout=15)
if r.json():
    match_id = r.json()[0]['id']
    requests.post(f"{BASE}/enter_score", headers=h, json={"p_match_id": match_id, "p_score_a": 2, "p_score_b": 1}, timeout=15)

# Check room status
r = requests.post(f"{BASE}/get_room_info", headers=h, json={"p_room_id": room_id}, timeout=15)
print(f"Room status: {r.json().get('room', {}).get('status')}")

# ============= TEST 2: Suíço (5 players) =============
print("\n" + "=" * 50)
print("TEST 2: Suíço (5 players)")
print("=" * 50)

h = new_session()
r = requests.post(f"{BASE}/create_room", headers=h, json={
    "p_organizer_plays": True, "p_organizer_name": "Org"
}, timeout=15)
room_id = r.json()['room_id']

requests.post(f"{BASE}/add_players_batch", headers=h, json={
    "p_room_id": room_id, "p_names": ["P2", "P3", "P4", "P5"]
}, timeout=15)
requests.post(f"{BASE}/add_teams_batch", headers=h, json={
    "p_room_id": room_id, "p_names": ["T1", "T2", "T3", "T4", "T5", "T6", "T7"]
}, timeout=15)
requests.post(f"{BASE}/create_draft", headers=h, json={"p_room_id": room_id}, timeout=15)
complete_draft(h, room_id, 5)

r = requests.get(f"{match_url}?room_id=eq.{room_id}&select=stage,round_number,allow_draw,status&order=stage", headers=h, timeout=15)
matches = r.json()
print(f"Round 1 matches: {len(matches)}")
for m in matches:
    print(f"  [{m['stage']}] R{m['round_number']} draw={m['allow_draw']} {m['status']}")

# Enter a score with draw
r = requests.get(f"{match_url}?room_id=eq.{room_id}&status=eq.pendente&select=id&limit=1", headers=h, timeout=15)
if r.json():
    match_id = r.json()[0]['id']
    r = requests.post(f"{BASE}/enter_score", headers=h, json={"p_match_id": match_id, "p_score_a": 1, "p_score_b": 1}, timeout=15)
    print(f"Draw entry: ok={r.json().get('ok')}")

# ============= TEST 3: Join Room =============
print("\n" + "=" * 50)
print("TEST 3: Join Room Flow")
print("=" * 50)

# Get room by code
h = new_session()
r = requests.post(f"{BASE}/create_room", headers=h, json={
    "p_organizer_plays": False, "p_organizer_name": None
}, timeout=15)
room_id = r.json()['room_id']
code = r.json()['code']

requests.post(f"{BASE}/add_players_batch", headers=h, json={
    "p_room_id": room_id, "p_names": ["João", "Maria", "Pedro"]
}, timeout=15)

# Another user joins
h2 = new_session()
r = requests.post(f"{BASE}/get_room_by_code", headers=h2, json={"p_code": code}, timeout=15)
room_info = r.json()
print(f"Room lookup: ok={room_info.get('ok')}, status={room_info.get('status')}")
players = room_info.get('players', [])
print(f"Available players:")
for p in players:
    claimed = p.get('auth_uid_set', False)
    print(f"  {p['name']} (id={p['id']}, claimed={claimed})")

# Join as João
joao_id = [p['id'] for p in players if p['name'] == 'João'][0]
r = requests.post(f"{BASE}/join_room", headers=h2, json={
    "p_code": code, "p_player_id": joao_id
}, timeout=15)
join_result = r.json()
print(f"\nJoin as João: ok={join_result.get('ok')}, name={join_result.get('name')}")

# Check player identity
r = requests.post(f"{BASE}/get_my_player", headers=h2, json={"p_room_id": room_id}, timeout=15)
my_player = r.json()
print(f"My player: ok={my_player.get('ok')}, name={my_player.get('name')}")

# ============= TEST 4: Room lifecycle =============
print("\n" + "=" * 50)
print("TEST 4: Room Lifecycle")
print("=" * 50)

h = new_session()
r = requests.post(f"{BASE}/create_room", headers=h, json={
    "p_organizer_plays": True, "p_organizer_name": "Org"
}, timeout=15)
room_id = r.json()['room_id']

requests.post(f"{BASE}/add_players_batch", headers=h, json={
    "p_room_id": room_id, "p_names": ["P2"]
}, timeout=15)
requests.post(f"{BASE}/add_teams_batch", headers=h, json={
    "p_room_id": room_id, "p_names": ["T1", "T2", "T3"]
}, timeout=15)

# Test remove player and team
r = requests.get(f"https://{PROJECT_REF}.supabase.co/rest/v1/players?room_id=eq.{room_id}&is_organizer=eq.false&select=id,name&limit=1", headers=h, timeout=15)
p_to_remove = r.json()[0]['id']
r = requests.post(f"{BASE}/remove_player", headers=h, json={"p_room_id": room_id, "p_player_id": p_to_remove}, timeout=15)
print(f"Remove player: ok={r.json().get('ok')}")

r = requests.get(f"https://{PROJECT_REF}.supabase.co/rest/v1/teams?room_id=eq.{room_id}&owner_player_id=is.null&select=id,name&limit=1", headers=h, timeout=15)
t_to_remove = r.json()[0]['id']
r = requests.post(f"{BASE}/remove_team", headers=h, json={"p_room_id": room_id, "p_team_id": t_to_remove}, timeout=15)
print(f"Remove team: ok={r.json().get('ok')}")

# Test soft delete
r = requests.post(f"{BASE}/soft_delete_room", headers=h, json={"p_room_id": room_id}, timeout=15)
print(f"Soft delete: ok={r.json().get('ok')}")

print("\n" + "=" * 50)
print("ALL TESTS COMPLETED!")
print("=" * 50)
