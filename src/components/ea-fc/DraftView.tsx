'use client'

import React, { useState, useEffect, useCallback } from 'react'
import { getDraftState, spinRoulette, draftPickTeam, draftVetoTeam, getRoomInfo } from '@/lib/api'
import { useAppStore } from '@/lib/store'

export function DraftView() {
  const { roomId, roomCode, isOrganizer, setView, setRoom, draftPhase, setDraftState } = useAppStore()
  const [draftState, setDraftStateLocal] = useState<any>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [spinning, setSpinning] = useState(false)
  const [rouletteAnim, setRouletteAnim] = useState<string[]>([])

  const loadDraft = useCallback(async () => {
    if (!roomId) return
    try {
      const state = await getDraftState(roomId)
      setDraftStateLocal(state)
      setDraftState(state.phase, state.current_player_id, state.current_player_name)

      if (state.phase === 'concluido') {
        // Draft is complete, move to championship
        setRoom(roomId, roomCode!, isOrganizer, null, 'em_andamento')
        setView('championship')
      }
    } catch (e: any) {
      setError(e.message)
    }
  }, [roomId, roomCode, isOrganizer, setView, setRoom, setDraftState])

  useEffect(() => {
    loadDraft()
    const interval = setInterval(loadDraft, 3000)
    return () => clearInterval(interval)
  }, [loadDraft])

  const handleSpinRoulette = async () => {
    if (!roomId) return
    setSpinning(true)
    setError(null)

    // Animation
    const players = draftState?.turn_order || []
    if (players.length > 0) {
      const anim = []
      for (let i = 0; i < 20; i++) {
        anim.push(players[i % players.length]?.name || '')
      }
      for (let i = 0; i < anim.length; i++) {
        setTimeout(() => setRouletteAnim([anim[i]]), i * 100)
      }
    }

    try {
      const result = await spinRoulette(roomId)
      if (!result.ok) throw new Error(result.error)
      setTimeout(() => {
        setSpinning(false)
        loadDraft()
      }, 2200)
    } catch (e: any) {
      setSpinning(false)
      setError(e.message)
    }
  }

  const handlePick = async (teamId: string) => {
    if (!roomId) return
    setLoading(true)
    setError(null)
    try {
      const result = await draftPickTeam(roomId, teamId)
      if (!result.ok) throw new Error(result.error)
      await loadDraft()
    } catch (e: any) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  const handleVeto = async (teamId: string) => {
    if (!roomId) return
    setLoading(true)
    setError(null)
    try {
      const result = await draftVetoTeam(roomId, teamId)
      if (!result.ok) throw new Error(result.error)
      await loadDraft()
    } catch (e: any) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  if (!draftState) return <div className="text-zinc-500 text-center p-8">Carregando sorteio...</div>

  const turnOrder = draftState.turn_order || []
  const availableTeams = draftState.available_teams || []
  const vetoedTeamId = draftState.vetoed_team_id
  const phase = draftState.phase
  const currentPlayerName = draftState.current_player_name
  const currentPlayerId = draftState.current_player_id

  // Determine if current player has picked (has a team assigned)
  const currentPlayerHasTeam = turnOrder.find(
    (p: any) => p.player_id === currentPlayerId && p.team_name
  )

  return (
    <div className="min-h-screen p-4 max-w-lg mx-auto">
      <div className="flex items-center justify-between mb-6">
        <h2 className="text-xl font-bold text-white">Sorteio</h2>
        <span className="text-zinc-500 text-sm font-mono">{roomCode}</span>
      </div>

      {error && (
        <div className="bg-red-500/10 border border-red-500/30 rounded-lg p-3 mb-4 text-red-400 text-sm">
          {error}
        </div>
      )}

      {/* Phase: Roleta */}
      {phase === 'roleta' && (
        <div className="text-center py-10">
          <div className="text-6xl mb-6">🎰</div>
          <h3 className="text-2xl font-bold text-white mb-2">Hora da Roleta!</h3>
          <p className="text-zinc-400 mb-8">A ordem de escolha será sorteada aleatoriamente</p>

          {spinning && (
            <div className="bg-zinc-900 rounded-xl p-8 border border-zinc-700 mb-6">
              <div className="text-3xl font-bold text-emerald-400 animate-pulse">
                {rouletteAnim[0] || '...'}
              </div>
            </div>
          )}

          {isOrganizer && (
            <button
              onClick={handleSpinRoulette}
              disabled={spinning}
              className="py-4 px-10 bg-emerald-500 hover:bg-emerald-400 disabled:bg-zinc-700 text-black font-bold rounded-lg transition-all text-lg"
            >
              {spinning ? 'Girando...' : 'Girar Roleta'}
            </button>
          )}
        </div>
      )}

      {/* Phase: Escolha */}
      {phase === 'escolha' && (
        <>
          {/* Turn Order */}
          <div className="mb-6">
            <h3 className="text-zinc-400 text-sm font-medium mb-2 uppercase tracking-wider">Ordem de Escolha</h3>
            <div className="space-y-1">
              {turnOrder.map((p: any, idx: number) => (
                <div
                  key={p.player_id}
                  className={`flex items-center justify-between rounded-lg px-4 py-2.5 border transition-all ${
                    p.player_id === currentPlayerId
                      ? 'border-emerald-500 bg-emerald-500/10'
                      : 'border-zinc-800 bg-zinc-900'
                  }`}
                >
                  <div className="flex items-center gap-3">
                    <span className="text-zinc-500 text-sm font-mono w-6">{p.join_order}.</span>
                    <span className="text-white">{p.name}</span>
                  </div>
                  {p.team_name && (
                    <span className="text-emerald-400 text-sm font-medium">{p.team_name}</span>
                  )}
                </div>
              ))}
            </div>
          </div>

          {/* Current Action */}
          <div className="bg-zinc-900 rounded-xl p-5 border border-zinc-700 mb-6">
            <div className="text-center">
              <p className="text-zinc-400 text-sm">Vez de</p>
              <p className="text-2xl font-bold text-white">{currentPlayerName}</p>

              {draftState.vetoed_team_name && (
                <div className="mt-2 bg-red-500/10 border border-red-500/30 rounded-lg px-3 py-2 text-red-400 text-sm">
                  ❌ {draftState.vetoed_team_name} vetado para você
                </div>
              )}

              {!currentPlayerHasTeam ? (
                <p className="text-emerald-400 text-sm mt-2">Escolha um time abaixo</p>
              ) : (
                <p className="text-amber-400 text-sm mt-2">Vete um time para o próximo jogador</p>
              )}
            </div>
          </div>

          {/* Available Teams */}
          <div className="mb-6">
            <h3 className="text-zinc-400 text-sm font-medium mb-2 uppercase tracking-wider">
              Times Disponíveis ({availableTeams.length})
            </h3>
            <div className="grid grid-cols-2 gap-2">
              {availableTeams.map((t: any) => {
                const isVetoed = t.id === vetoedTeamId
                const canPick = !currentPlayerHasTeam && !isVetoed
                const canVeto = !!currentPlayerHasTeam && !isVetoed

                return (
                  <div
                    key={t.id}
                    className={`rounded-lg px-4 py-3 border text-center transition-all ${
                      isVetoed
                        ? 'border-red-500/30 bg-red-500/5 text-red-400 line-through'
                        : 'border-zinc-700 bg-zinc-900 text-white'
                    }`}
                  >
                    <div className="font-medium">{t.name}</div>
                    {isOrganizer && (
                      <div className="flex gap-1 mt-2">
                        {canPick && (
                          <button
                            onClick={() => handlePick(t.id)}
                            disabled={loading}
                            className="flex-1 text-xs py-1.5 bg-emerald-500 hover:bg-emerald-400 text-black font-bold rounded transition-colors disabled:opacity-50"
                          >
                            Escolher
                          </button>
                        )}
                        {canVeto && (
                          <button
                            onClick={() => handleVeto(t.id)}
                            disabled={loading}
                            className="flex-1 text-xs py-1.5 bg-red-500/20 hover:bg-red-500/30 text-red-400 font-bold rounded transition-colors border border-red-500/30 disabled:opacity-50"
                          >
                            Vetar
                          </button>
                        )}
                      </div>
                    )}
                  </div>
                )
              })}
            </div>
          </div>

          {!isOrganizer && (
            <div className="text-center text-zinc-500 py-4">
              Aguardando organizador realizar as escolhas...
            </div>
          )}
        </>
      )}
    </div>
  )
}
