import { create } from 'zustand'

export type AppView =
  | 'home'           // Create or join room
  | 'lobby'          // Registration phase (add players/teams)
  | 'draft'          // Draft phase (roulette + picks + vetoes)
  | 'championship'   // Championship in progress (matches/scores)
  | 'finished'       // Championship ended (results/champion)

// Keys persisted to localStorage
const PERSIST_KEYS = ['roomId', 'roomCode', 'isOrganizer', 'currentView', 'roomFormat', 'roomStatus'] as const

interface AppState {
  // Auth
  userId: string | null
  accessToken: string | null
  setAuth: (userId: string, accessToken: string) => void

  // Current room
  roomId: string | null
  roomCode: string | null
  isOrganizer: boolean
  currentView: AppView
  roomFormat: string | null
  roomStatus: string | null

  // Navigation
  setRoom: (roomId: string, code: string, isOrganizer: boolean, format: string | null, status: string) => void
  setView: (view: AppView) => void
  reset: () => void

  // Draft state
  draftPhase: string | null
  currentPlayerId: string | null
  currentPlayerName: string | null
  setDraftState: (phase: string, playerId: string | null, playerName: string | null) => void
}

// Load persisted state from localStorage
function loadPersistedState(): Partial<AppState> {
  if (typeof window === 'undefined') return {}
  try {
    const saved = localStorage.getItem('fc_arena_state')
    if (!saved) return {}
    const parsed = JSON.parse(saved)
    return {
      roomId: parsed.roomId || null,
      roomCode: parsed.roomCode || null,
      isOrganizer: parsed.isOrganizer || false,
      currentView: parsed.currentView || 'home',
      roomFormat: parsed.roomFormat || null,
      roomStatus: parsed.roomStatus || null,
    }
  } catch {
    return {}
  }
}

// Save relevant state to localStorage
function persistState(state: Partial<AppState>) {
  if (typeof window === 'undefined') return
  try {
    const toSave: Record<string, any> = {}
    for (const key of PERSIST_KEYS) {
      toSave[key] = state[key]
    }
    localStorage.setItem('fc_arena_state', JSON.stringify(toSave))
  } catch {
    // localStorage might be unavailable
  }
}

// Clear persisted state
function clearPersistedState() {
  if (typeof window === 'undefined') return
  try {
    localStorage.removeItem('fc_arena_state')
  } catch {}
}

const persisted = loadPersistedState()

export const useAppStore = create<AppState>((set, get) => ({
  userId: null,
  accessToken: null,
  setAuth: (userId, accessToken) => set({ userId, accessToken }),

  roomId: persisted.roomId || null,
  roomCode: persisted.roomCode || null,
  isOrganizer: persisted.isOrganizer || false,
  currentView: persisted.currentView || 'home',
  roomFormat: persisted.roomFormat || null,
  roomStatus: persisted.roomStatus || null,

  setRoom: (roomId, code, isOrganizer, format, status) => {
    const newState = { roomId, roomCode: code, isOrganizer, roomFormat: format, roomStatus: status }
    set(newState)
    persistState({ ...get(), ...newState })
  },

  setView: (currentView) => {
    set({ currentView })
    persistState({ ...get(), currentView })
  },

  reset: () => {
    clearPersistedState()
    set({
      roomId: null,
      roomCode: null,
      isOrganizer: false,
      currentView: 'home',
      roomFormat: null,
      roomStatus: null,
      draftPhase: null,
      currentPlayerId: null,
      currentPlayerName: null,
    })
  },

  draftPhase: null,
  currentPlayerId: null,
  currentPlayerName: null,
  setDraftState: (phase, playerId, playerName) =>
    set({ draftPhase: phase, currentPlayerId: playerId, currentPlayerName: playerName }),
}))
