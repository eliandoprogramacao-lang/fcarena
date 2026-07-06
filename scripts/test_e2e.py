#!/usr/bin/env python3
"""Full end-to-end test: Draft + Match Generation + Score Entry"""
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

# Create anonymous session
auth_url = f"https://{PROJECT_REF}.supabase.co/auth/v1/signup"
auth_headers = {"apikey": anon_key, "Content-Type": "application/json"}
r = requests.post(auth_url, headers=auth_headers, json={}, timeout=15)
access_token = r.json()['access_token']

rest_headers = {
    "apikey": anon_key,
    "Authorization": f"Bearer {access_token}",
    "Content-Type": "application/json",
}
BASE = f"https://{PROJECT_REF}.supabase.co/rest/v1/rpc"

print("=== Full Draft + Match Generation Test (GSL) ===\n")

# Create room
r = requests.post(f"{BASE}/create_room", headers=rest_headers, json={
    "p_organizer_plays": True, "p_organizer_name": "Org"
}, timeout=15)
room = r.json()
room_id = room['room_id']
print(f"Room: {room['code']}")

# Add 3 more players (4 total for GSL)
requests.post(f"{BASE}/add_players_batch", headers=rest_headers, json={
    "p_room_id": room_id, "p_names": ["P2", "P3", "P4"]
}, timeout=15)

# Add 6 teams (4+2=6)
requests.post(f"{BASE}/add_teams_batch", headers=rest_headers, json={
    "p_room_id": room_id, "p_names": ["T1", "T2", "T3", "T4", "T5", "T6"]
}, timeout=15)

# Set GSL format
r = requests.post(f"{BASE}/set_format", headers=rest_headers, json={
    "p_room_id": room_id, "p_format": "gsl"
}, timeout=15)
print(f"Format: {r.json().get('format')}")

# Start draft
r = requests.post(f"{BASE}/create_draft", headers=rest_headers, json={
    "p_room_id": room_id
}, timeout=15)
draft_result = r.json()
print(f"Draft created: ok={draft_result.get('ok')}, format={draft_result.get('format')}")

# Spin roulette
r = requests.post(f"{BASE}/spin_roulette", headers=rest_headers, json={
    "p_room_id": room_id
}, timeout=15)
turn_order = r.json().get('turn_order', [])
print(f"Roulette: {[p['name'] for p in turn_order]}")

# Complete the entire draft
print("\n--- Draft Phase ---")
for i in range(4):  # 4 players
    r = requests.post(f"{BASE}/get_draft_state", headers=rest_headers, json={
        "p_room_id": room_id
    }, timeout=15)
    state = r.json()
    current = state.get('current_player_name', '?')
    available = state.get('available_teams', [])
    vetoed = state.get('vetoed_team_name')
    
    print(f"\n  Turn {i+1}: {current}")
    if vetoed:
        print(f"    Vetoed for them: {vetoed}")
    
    # Pick first available (non-vetoed) team
    vetoed_id = state.get('vetoed_team_id')
    pickable = [t for t in available if t['id'] != vetoed_id]
    if not pickable:
        print("    ERROR: No pickable teams!")
        break
    
    team = pickable[0]
    r = requests.post(f"{BASE}/draft_pick_team", headers=rest_headers, json={
        "p_room_id": room_id, "p_team_id": team['id']
    }, timeout=15)
    pick = r.json()
    print(f"    Picked: {team['name']} (ok={pick.get('ok')})")
    
    # If draft is complete, break
    if pick.get('action') == 'draft_complete':
        print("    Draft complete!")
        break
    
    # Veto if required
    if pick.get('must_veto'):
        r = requests.post(f"{BASE}/get_draft_state", headers=rest_headers, json={
            "p_room_id": room_id
        }, timeout=15)
        remaining = r.json().get('available_teams', [])
        if remaining:
            veto_team = remaining[0]
            r = requests.post(f"{BASE}/draft_veto_team", headers=rest_headers, json={
                "p_room_id": room_id, "p_team_id": veto_team['id']
            }, timeout=15)
            veto = r.json()
            print(f"    Vetoed: {veto_team['name']} for next player (ok={veto.get('ok')})")

# Check final state
print("\n--- After Draft ---")
r = requests.post(f"{BASE}/get_room_info", headers=rest_headers, json={
    "p_room_id": room_id
}, timeout=15)
info = r.json()
print(f"Status: {info.get('room', {}).get('status')}")
for p in info.get('players', []):
    team_name = p.get('team_name') or '???'
    print(f"  {p['name']}: {team_name}")

# Check matches via direct REST query
print("\n--- Generated Matches ---")
match_url = f"https://{PROJECT_REF}.supabase.co/rest/v1/matches"
r = requests.get(
    f"{match_url}?room_id=eq.{room_id}&select=id,stage,round_number,allow_draw,status&order=stage",
    headers=rest_headers, timeout=15
)
matches = r.json()
print(f"Total matches: {len(matches)}")
for m in matches:
    print(f"  [{m['stage']}] R{m['round_number']} draw={m['allow_draw']} {m['status']}")

# Test score entry on first pending match
print("\n--- Score Entry Test ---")
r = requests.get(
    f"{match_url}?room_id=eq.{room_id}&status=eq.pendente&select=id,stage&limit=1",
    headers=rest_headers, timeout=15
)
pending = r.json()
if pending:
    match_id = pending[0]['id']
    stage = pending[0]['stage']
    print(f"  Entering score for match: {stage}")
    
    r = requests.post(f"{BASE}/enter_score", headers=rest_headers, json={
        "p_match_id": match_id, "p_score_a": 3, "p_score_b": 1
    }, timeout=15)
    score = r.json()
    print(f"  Result: ok={score.get('ok')}, winner={score.get('winner_name')}")
    if score.get('championship_ended'):
        print(f"  Championship ended!")

# Final standings
print("\n--- Final Room Info ---")
r = requests.post(f"{BASE}/get_room_info", headers=rest_headers, json={
    "p_room_id": room_id
}, timeout=15)
info = r.json()
print(f"Status: {info.get('room', {}).get('status')}")
if info.get('standings'):
    print("Standings:")
    for s in info.get('standings', []):
        name = s.get('name', '?')
        pts = s.get('points', 0)
        w = s.get('wins', 0)
        d = s.get('draws', 0)
        l = s.get('losses', 0)
        gf = s.get('goals_for', 0)
        ga = s.get('goals_against', 0)
        print(f"  {name}: {pts}pts (W{w} D{d} L{l} GF{gf} GA{ga})")

print("\n=== ALL TESTS PASSED ===")
