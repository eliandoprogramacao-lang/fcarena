'use client'

import React, { useState, useEffect, useCallback } from 'react'
import { getRoomInfo, addPlayersBatch, addTeamsBatch, removePlayer, removeTeam, setFormat, createDraft } from '@/lib/api'
import { useAppStore } from '@/lib/store'

export function LobbyView() {
  const { roomId, roomCode, isOrganizer, setView, setRoom } = useAppStore()
  const [roomInfo, setRoomInfo] = useState<any>(null)
  const [playerInput, setPlayerInput] = useState('')
  const [teamInput, setTeamInput] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [copied, setCopied] = useState(false)

  const loadRoom = useCallback(async () => {
    if (!roomId) return
    try {
      const info = await getRoomInfo(roomId)
      setRoomInfo(info)
      // Update status if changed
      if (info.room) {
        setRoom(roomId, roomCode!, isOrganizer, info.room.format, info.room.status)
      }
    } catch (e: any) {
      setError(e.message)
    }
  }, [roomId, roomCode, isOrganizer, setRoom])

  useEffect(() => {
    loadRoom()
    const interval = setInterval(loadRoom, 3000)
    return () => clearInterval(interval)
  }, [loadRoom])

  const handleAddPlayers = async () => {
    const names = playerInput.split(',').map(n => n.trim()).filter(Boolean)
    if (!names.length || !roomId) return
    setLoading(true)
    setError(null)
    try {
      const result = await addPlayersBatch(roomId, names)
      if (!result.ok) throw new Error(result.error)
      setPlayerInput('')
      await loadRoom()
    } catch (e: any) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  const handleAddTeams = async () => {
    const names = teamInput.split(',').map(n => n.trim()).filter(Boolean)
    if (!names.length || !roomId) return
    setLoading(true)
    setError(null)
    try {
      const result = await addTeamsBatch(roomId, names)
      if (!result.ok) throw new Error(result.error)
      setTeamInput('')
      await loadRoom()
    } catch (e: any) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  const handleRemovePlayer = async (playerId: string) => {
    if (!roomId) return
    try {
      await removePlayer(roomId, playerId)
      await loadRoom()
    } catch (e: any) {
      setError(e.message)
    }
  }

  const handleRemoveTeam = async (teamId: string) => {
    if (!roomId) return
    try {
      await removeTeam(roomId, teamId)
      await loadRoom()
    } catch (e: any) {
      setError(e.message)
    }
  }

  const handleSetFormat = async (format: string) => {
    if (!roomId) return
    try {
      await setFormat(roomId, format)
      await loadRoom()
    } catch (e: any) {
      setError(e.message)
    }
  }

  const handleStartDraft = async () => {
    if (!roomId) return
    setLoading(true)
    setError(null)
    try {
      const result = await createDraft(roomId)
      if (!result.ok) throw new Error(result.error)
      setRoom(roomId, roomCode!, isOrganizer, result.format, 'sorteio')
      setView('draft')
    } catch (e: any) {
      setError(e.message)
    } finally {
      setLoading(false)
    }
  }

  const handleCopyCode = () => {
    navigator.clipboard.writeText(roomCode || '')
    setCopied(true)
    setTimeout(() => setCopied(false), 2000)
  }

  const players = roomInfo?.players || []
  const teams = roomInfo?.teams || []
  const format = roomInfo?.room?.format
  const playerCount = players.length
  const teamCount = teams.filter((t: any) => !t.owner_player_id).length
  const canStartDraft = playerCount >= 2 && teamCount >= playerCount + 2

  const formatLabel = (f: string | null) => {
    if (!f) return 'Auto'
    if (f === 'eliminacao_simples') return 'Eliminação Simples'
    if (f === 'gsl') return 'GSL'
    if (f === 'suico') return 'Suíço'
    return f
  }

  const suggestFormat = () => {
    if (playerCount < 4) return 'eliminacao_simples'
    if (playerCount <= 16 && playerCount % 4 === 0) return 'gsl'
    return 'suico'
  }

  if (!roomInfo) return <div className="text-zinc-500 text-center p-8">Carregando...</div>

  return (
    <div className="min-h-screen p-4 max-w-lg mx-auto">
      {/* Header */}
      <div className="flex items-center justify-between mb-6">
        <h2 className="text-xl font-bold text-white">Cadastro</h2>
        <button onClick={handleCopyCode} className="bg-zinc-800 px-3 py-1.5 rounded-lg border border-zinc-700 text-sm hover:border-emerald-500 transition-colors">
          <span className="text-zinc-400 mr-2">Código:</span>
          <span className="text-white font-mono tracking-wider">{roomCode}</span>
          {copied && <span className="text-emerald-400 ml-1">✓</span>}
        </button>
      </div>

      {error && (
        <div className="bg-red-500/10 border border-red-500/30 rounded-lg p-3 mb-4 text-red-400 text-sm">
          {error}
        </div>
      )}

      {/* Players Section */}
      <div className="mb-6">
        <h3 className="text-zinc-400 text-sm font-medium mb-2 uppercase tracking-wider">
          Jogadores ({playerCount})
        </h3>
        <div className="space-y-1 mb-3">
          {players.map((p: any) => (
            <div key={p.id} className="flex items-center justify-between bg-zinc-900 rounded-lg px-4 py-2.5 border border-zinc-800">
              <div className="flex items-center gap-2">
                <span className="text-white">{p.name}</span>
                {p.is_organizer && <span className="text-amber-500 text-xs bg-amber-500/10 px-1.5 py-0.5 rounded">ORG</span>}
              </div>
              {isOrganizer && !p.is_organizer && (
                <button onClick={() => handleRemovePlayer(p.id)} className="text-zinc-600 hover:text-red-400 text-sm transition-colors">✕</button>
              )}
            </div>
          ))}
        </div>

        {isOrganizer && (
          <div className="flex gap-2">
            <input
              type="text"
              value={playerInput}
              onChange={(e) => setPlayerInput(e.target.value)}
              placeholder="Nomes separados por vírgula"
              className="flex-1 bg-zinc-900 border border-zinc-700 rounded-lg px-3 py-2 text-white text-sm placeholder-zinc-600 focus:outline-none focus:border-emerald-500"
              onKeyDown={(e) => e.key === 'Enter' && handleAddPlayers()}
            />
            <button onClick={handleAddPlayers} disabled={loading || !playerInput.trim()} className="bg-zinc-800 hover:bg-zinc-700 disabled:opacity-50 text-white px-4 py-2 rounded-lg text-sm font-medium transition-colors">
              +
            </button>
          </div>
        )}
      </div>

      {/* Teams Section */}
      <div className="mb-6">
        <h3 className="text-zinc-400 text-sm font-medium mb-2 uppercase tracking-wider">
          Times ({teamCount} disponíveis, mín. {playerCount + 2})
        </h3>
        <div className="space-y-1 mb-3 max-h-48 overflow-y-auto">
          {teams.map((t: any) => (
            <div key={t.id} className="flex items-center justify-between bg-zinc-900 rounded-lg px-4 py-2.5 border border-zinc-800">
              <span className="text-white">{t.name}</span>
              {isOrganizer && !t.owner_player_id && (
                <button onClick={() => handleRemoveTeam(t.id)} className="text-zinc-600 hover:text-red-400 text-sm transition-colors">✕</button>
              )}
            </div>
          ))}
        </div>

        {isOrganizer && (
          <div className="flex gap-2">
            <input
              type="text"
              value={teamInput}
              onChange={(e) => setTeamInput(e.target.value)}
              placeholder="Times separados por vírgula"
              className="flex-1 bg-zinc-900 border border-zinc-700 rounded-lg px-3 py-2 text-white text-sm placeholder-zinc-600 focus:outline-none focus:border-emerald-500"
              onKeyDown={(e) => e.key === 'Enter' && handleAddTeams()}
            />
            <button onClick={handleAddTeams} disabled={loading || !teamInput.trim()} className="bg-zinc-800 hover:bg-zinc-700 disabled:opacity-50 text-white px-4 py-2 rounded-lg text-sm font-medium transition-colors">
              +
            </button>
          </div>
        )}
      </div>

      {/* Format Selection */}
      {isOrganizer && (
        <div className="mb-6">
          <h3 className="text-zinc-400 text-sm font-medium mb-2 uppercase tracking-wider">Formato</h3>
          <div className="grid grid-cols-3 gap-2">
            {[
              { value: 'eliminacao_simples', label: 'Elim. Simples', desc: '<4 jogadores' },
              { value: 'gsl', label: 'GSL', desc: '4-16 (múlt. 4)' },
              { value: 'suico', label: 'Suíço', desc: 'Qualquer nº' },
            ].map(f => (
              <button
                key={f.value}
                onClick={() => handleSetFormat(f.value)}
                className={`p-3 rounded-lg border text-center transition-all ${
                  format === f.value
                    ? 'border-emerald-500 bg-emerald-500/10'
                    : 'border-zinc-700 bg-zinc-900 hover:border-zinc-500'
                }`}
              >
                <div className="text-white text-sm font-medium">{f.label}</div>
                <div className="text-zinc-500 text-xs">{f.desc}</div>
              </button>
            ))}
          </div>
          {!format && playerCount >= 2 && (
            <p className="text-zinc-500 text-xs mt-2">Sugestão: {formatLabel(suggestFormat())}</p>
          )}
        </div>
      )}

      {/* Start Draft Button */}
      {isOrganizer && (
        <button
          onClick={handleStartDraft}
          disabled={loading || !canStartDraft}
          className="w-full py-4 bg-emerald-500 hover:bg-emerald-400 disabled:bg-zinc-700 disabled:text-zinc-500 text-black font-bold rounded-lg transition-all text-lg"
        >
          {loading ? 'Iniciando...' : canStartDraft ? 'Iniciar Sorteio' : `Precisa de ${playerCount + 2} times (${teamCount}/${playerCount + 2})`}
        </button>
      )}

      {!isOrganizer && (
        <div className="text-center text-zinc-500 py-4">
          Aguardando organizador iniciar o sorteio...
        </div>
      )}
    </div>
  )
}
