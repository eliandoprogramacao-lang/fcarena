import { create } from 'zustand'

export type AppView =
  | 'home'           // Create or join room
  | 'lobby'          // Registration phase (add players/teams)
  | 'draft'          // Draft phase (roulette + picks + vetoes)
  | 'championship'   // Championship in progress (matches/scores)
  | 'finished'       // Championship ended (results/champion)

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

export const useAppStore = create<AppState>((set) => ({
  userId: null,
  accessToken: null,
  setAuth: (userId, accessToken) => set({ userId, accessToken }),

  roomId: null,
  roomCode: null,
  isOrganizer: false,
  currentView: 'home',
  roomFormat: null,
  roomStatus: null,

  setRoom: (roomId, code, isOrganizer, format, status) =>
    set({ roomId, roomCode: code, isOrganizer, roomFormat: format, roomStatus: status }),

  setView: (currentView) => set({ currentView }),

  reset: () =>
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
    }),

  draftPhase: null,
  currentPlayerId: null,
  currentPlayerName: null,
  setDraftState: (phase, playerId, playerName) =>
    set({ draftPhase: phase, currentPlayerId: playerId, currentPlayerName: playerName }),
}))
