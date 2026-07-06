'use client'

import React, { useState, useEffect, useCallback } from 'react'
import { getRoomInfo, enterScore, getChampion } from '@/lib/api'
import { useAppStore } from '@/lib/store'

export function ChampionshipView() {
  const { roomId, roomCode, isOrganizer, setView, setRoom } = useAppStore()
  const [roomInfo, setRoomInfo] = useState<any>(null)
  const [matches, setMatches] = useState<any[]>([])
  const [standings, setStandings] = useState<any[]>([])
  const [champion, setChampionData] = useState<any>(null)
  const [scoreInput, setScoreInput] = useState<Record<string, { a: string; b: string }>>({})
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [activeTab, setActiveTab] = useState<'matches' | 'standings'>('matches')

  const loadRoom = useCallback(async () => {
    if (!roomId) return
    try {
      const info = await getRoomInfo(roomId)
      setRoomInfo(info)
      setStandings(info.standings || [])

      if (info.room?.status === 'encerrado') {
        setRoom(roomId, roomCode!, isOrganizer, info.room.format, 'encerrado')
        try {
          const champ = await getChampion(roomId)
          if (champ.ok) setChampionData(champ)
        } catch {}
        setView('finished')
        return
      }

      // Fetch matches via Supabase client
      const { supabase } = await import('@/lib/supabase')
      const { data: matchData } = await supabase
        .from('matches')
        .select('id,stage,round_number,player_a_id,player_b_id,score_a,score_b,winner_id,allow_draw,status')
        .eq('room_id', roomId)
        .order('round_number', { ascending: true })
      
      if (matchData) {
        setMatches(matchData)
      }
    } catch (e: any) {
      setError(e.message)
    }
  }, [roomId, roomCode, isOrganizer, setView, setRoom])

  useEffect(() => {
    loadRoom()
    const interval = setInterval(loadRoom, 5000)
    return () => clearInterval(interval)
  }, [loadRoom])

  const handleEnterScore = async (matchId: string) => {
    const input = scoreInput[matchId]
    if (!input) return
    const scoreA = parseInt(input.a)
    const scoreB = parseInt(input.b)
    if (isNaN(scoreA) || isNaN(scoreB)) return

    setLoading(true)
    setError(null)
    try {
      const result = await enterScore(matchId, scoreA, scoreB)
      if (!result.ok) throw new Error(result.error)
      await loadRoom()
    } catch (e: any) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  const formatLabel = (format: string | null) => {
    if (!format) return ''
    if (format === 'eliminacao_simples') return 'Eliminação Simples'
    if (format === 'gsl') return 'GSL'
    if (format === 'suico') return 'Suíço'
    return format
  }

  const playerName = (id: string | null) => {
    if (!id) return 'TBD'
    const p = roomInfo?.players?.find((pl: any) => pl.id === id)
    return p?.name || '???'
  }

  const playerTeam = (id: string | null) => {
    if (!id) return ''
    const p = roomInfo?.players?.find((pl: any) => pl.id === id)
    return p?.team_name || ''
  }

  const stageLabel = (stage: string) => {
    if (stage === 'elim_final') return '🏆 Final'
    if (stage.startsWith('elim_r')) return `Rodada ${stage.match(/r(\d+)/)?.[1]}`
    if (stage.startsWith('grupo_')) {
      const m = stage.match(/grupo_(\d+)_r(\d+)/)
      if (m) return `Grupo ${m[1]} · R${m[2]}`
    }
    if (stage.startsWith('suico_r')) {
      const m = stage.match(/suico_r(\d+)/)
      if (m) return `Rodada ${m[1]}`
    }
    if (stage.startsWith('gsl_playoff')) {
      if (stage.includes('final')) return '🏆 Playoff Final'
      const m = stage.match(/r(\d+)/)
      if (m) return `Playoff R${m[1]}`
    }
    return stage
  }

  // Group matches by stage prefix for better organization
  const groupedMatches: Record<string, any[]> = {}
  for (const m of matches) {
    let key: string
    if (m.stage.startsWith('grupo_')) {
      const groupNum = m.stage.match(/grupo_(\d+)/)?.[1] || '?'
      key = `Grupo ${groupNum}`
    } else if (m.stage.startsWith('elim_')) {
      key = 'Eliminação'
    } else if (m.stage.startsWith('suico_')) {
      const roundNum = m.stage.match(/suico_r(\d+)/)?.[1] || '?'
      key = `Rodada ${roundNum}`
    } else if (m.stage.startsWith('gsl_playoff')) {
      key = 'Playoffs'
    } else {
      key = m.stage
    }
    if (!groupedMatches[key]) groupedMatches[key] = []
    groupedMatches[key].push(m)
  }

  if (!roomInfo) return <div className="text-zinc-500 text-center p-8">Carregando...</div>

  return (
    <div className="min-h-screen p-4 max-w-lg mx-auto">
      <div className="flex items-center justify-between mb-4">
        <h2 className="text-xl font-bold text-white">Campeonato</h2>
        <div className="flex items-center gap-2">
          <span className="text-xs bg-zinc-800 px-2 py-1 rounded text-zinc-400">{formatLabel(roomInfo.room?.format)}</span>
          <span className="text-zinc-500 text-sm font-mono">{roomCode}</span>
        </div>
      </div>

      {error && (
        <div className="bg-red-500/10 border border-red-500/30 rounded-lg p-3 mb-4 text-red-400 text-sm">{error}</div>
      )}

      {/* Tabs */}
      <div className="flex gap-1 mb-4 bg-zinc-900 rounded-lg p-1">
        <button
          onClick={() => setActiveTab('matches')}
          className={`flex-1 py-2 rounded-md text-sm font-medium transition-colors ${activeTab === 'matches' ? 'bg-zinc-700 text-white' : 'text-zinc-500'}`}
        >
          Partidas
        </button>
        <button
          onClick={() => setActiveTab('standings')}
          className={`flex-1 py-2 rounded-md text-sm font-medium transition-colors ${activeTab === 'standings' ? 'bg-zinc-700 text-white' : 'text-zinc-500'}`}
        >
          Classificação
        </button>
      </div>

      {/* Matches Tab */}
      {activeTab === 'matches' && (
        <div className="space-y-4">
          {Object.entries(groupedMatches).map(([groupKey, groupMatches]) => (
            <div key={groupKey}>
              <h3 className="text-zinc-400 text-sm font-medium mb-2 uppercase tracking-wider">{groupKey}</h3>
              <div className="space-y-2">
                {groupMatches.map((m: any) => {
                  const isPending = m.status === 'pendente' && m.player_a_id && m.player_b_id
                  const isCompleted = m.status === 'concluida'
                  const isBye = !m.player_b_id

                  return (
                    <div
                      key={m.id}
                      className={`rounded-lg border p-3 ${
                        isCompleted ? 'bg-zinc-900/50 border-zinc-800' :
                        isBye ? 'bg-zinc-900/30 border-zinc-800' :
                        'bg-zinc-900 border-zinc-700'
                      }`}
                    >
                      <div className="flex items-center justify-between mb-1">
                        <span className="text-zinc-500 text-xs">{stageLabel(m.stage)}</span>
                        {isBye && <span className="text-zinc-600 text-xs">BYE</span>}
                      </div>

                      <div className="flex items-center justify-between">
                        <div className="flex-1">
                          <div className={`font-medium ${m.winner_id === m.player_a_id ? 'text-emerald-400' : 'text-white'}`}>
                            {playerName(m.player_a_id)}
                          </div>
                          <div className="text-zinc-500 text-xs">{playerTeam(m.player_a_id)}</div>
                        </div>

                        <div className="px-4 text-center">
                          {isCompleted ? (
                            <div className="text-xl font-bold font-mono">
                              <span className={m.winner_id === m.player_a_id ? 'text-emerald-400' : 'text-white'}>{m.score_a}</span>
                              <span className="text-zinc-600 mx-1">×</span>
                              <span className={m.winner_id === m.player_b_id ? 'text-emerald-400' : 'text-white'}>{m.score_b}</span>
                            </div>
                          ) : isPending ? (
                            <div className="text-zinc-500 text-sm">vs</div>
                          ) : (
                            <div className="text-zinc-600 text-sm">—</div>
                          )}
                        </div>

                        <div className="flex-1 text-right">
                          <div className={`font-medium ${m.winner_id === m.player_b_id ? 'text-emerald-400' : 'text-white'}`}>
                            {playerName(m.player_b_id)}
                          </div>
                          <div className="text-zinc-500 text-xs">{playerTeam(m.player_b_id)}</div>
                        </div>
                      </div>

                      {/* Score Entry */}
                      {isOrganizer && isPending && (
                        <div className="mt-3 pt-3 border-t border-zinc-800">
                          <div className="flex items-center gap-2">
                            <input
                              type="number"
                              min="0"
                              placeholder="0"
                              value={scoreInput[m.id]?.a || ''}
                              onChange={(e) => setScoreInput(prev => ({ ...prev, [m.id]: { ...prev[m.id], a: e.target.value } }))}
                              className="w-16 bg-zinc-800 border border-zinc-700 rounded px-2 py-1.5 text-white text-center text-sm focus:outline-none focus:border-emerald-500"
                            />
                            <span className="text-zinc-500">×</span>
                            <input
                              type="number"
                              min="0"
                              placeholder="0"
                              value={scoreInput[m.id]?.b || ''}
                              onChange={(e) => setScoreInput(prev => ({ ...prev, [m.id]: { ...prev[m.id], b: e.target.value } }))}
                              className="w-16 bg-zinc-800 border border-zinc-700 rounded px-2 py-1.5 text-white text-center text-sm focus:outline-none focus:border-emerald-500"
                            />
                            <button
                              onClick={() => handleEnterScore(m.id)}
                              disabled={loading || !scoreInput[m.id]?.a || !scoreInput[m.id]?.b}
                              className="flex-1 py-1.5 bg-emerald-500 hover:bg-emerald-400 disabled:bg-zinc-700 disabled:text-zinc-500 text-black text-sm font-bold rounded transition-colors"
                            >
                              Salvar
                            </button>
                          </div>
                        </div>
                      )}
                    </div>
                  )
                })}
              </div>
            </div>
          ))}
        </div>
      )}

      {/* Standings Tab */}
      {activeTab === 'standings' && (
        <div>
          {standings.length === 0 ? (
            <p className="text-zinc-500 text-center py-8">Nenhuma partida concluída ainda</p>
          ) : (
            <div className="bg-zinc-900 rounded-lg border border-zinc-800 overflow-hidden">
              <table className="w-full text-sm">
                <thead>
                  <tr className="border-b border-zinc-800">
                    <th className="text-left text-zinc-500 font-medium py-3 px-3">#</th>
                    <th className="text-left text-zinc-500 font-medium py-3 px-1">Jogador</th>
                    <th className="text-center text-zinc-500 font-medium py-3 px-1">J</th>
                    <th className="text-center text-zinc-500 font-medium py-3 px-1">V</th>
                    <th className="text-center text-zinc-500 font-medium py-3 px-1">E</th>
                    <th className="text-center text-zinc-500 font-medium py-3 px-1">D</th>
                    <th className="text-center text-zinc-500 font-medium py-3 px-1">SG</th>
                    <th className="text-center text-zinc-500 font-medium py-3 px-1">Pts</th>
                  </tr>
                </thead>
                <tbody>
                  {standings.map((s: any, idx: number) => {
                    const player = roomInfo?.players?.find((p: any) => p.id === s.player_id)
                    return (
                      <tr key={s.player_id} className={`border-b border-zinc-800/50 ${idx === 0 ? 'bg-emerald-500/5' : ''}`}>
                        <td className="py-2.5 px-3 text-zinc-500">{idx + 1}</td>
                        <td className="py-2.5 px-1">
                          <div className="text-white font-medium">{s.name}</div>
                          <div className="text-zinc-600 text-xs">{player?.team_name || ''}</div>
                        </td>
                        <td className="text-center py-2.5 px-1 text-zinc-400">{s.matches_played}</td>
                        <td className="text-center py-2.5 px-1 text-emerald-400">{s.wins}</td>
                        <td className="text-center py-2.5 px-1 text-zinc-400">{s.draws}</td>
                        <td className="text-center py-2.5 px-1 text-red-400">{s.losses}</td>
                        <td className="text-center py-2.5 px-1 text-zinc-400">{s.goal_difference > 0 ? '+' : ''}{s.goal_difference}</td>
                        <td className="text-center py-2.5 px-1 text-white font-bold">{s.points}</td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}
    </div>
  )
}
