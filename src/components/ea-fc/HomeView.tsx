'use client'

import React, { useState } from 'react'
import { signInAnonymously, createRoom, getRoomByCode, joinRoom, getSession } from '@/lib/api'
import { useAppStore } from '@/lib/store'

export function HomeView() {
  const [mode, setMode] = useState<'choose' | 'create' | 'join'>('choose')
  const [organizerPlays, setOrganizerPlays] = useState(true)
  const [organizerName, setOrganizerName] = useState('')
  const [joinCode, setJoinCode] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [joinRoomData, setJoinRoomData] = useState<any>(null)
  const [selectedPlayerId, setSelectedPlayerId] = useState<string | null>(null)

  const { setAuth, setRoom, setView, userId } = useAppStore()

  // Ensure we have an authenticated session before any action.
  // If we already have a userId in the store, reuse it.
  // Otherwise, try to restore from Supabase's persisted session.
  // Only call signInAnonymously() as a last resort (new user).
  const ensureAuth = async () => {
    // Already have a user ID in store
    if (userId) return

    // Try to restore existing Supabase session (survives page refresh)
    try {
      const session = await getSession()
      if (session?.user) {
        setAuth(session.user.id, session.access_token)
        return
      }
    } catch {}

    // No existing session — create a new anonymous one
    const auth = await signInAnonymously()
    if (!auth.user) throw new Error('Auth failed')
    setAuth(auth.user.id, auth.access_token!)
  }

  const handleCreate = async () => {
    setLoading(true)
    setError(null)
    try {
      await ensureAuth()

      const result = await createRoom(organizerPlays, organizerName || undefined)
      if (!result.ok) throw new Error(result.error)

      setRoom(result.room_id, result.code, true, null, 'cadastro')
      setView('lobby')
    } catch (e: any) {
      setError(e.message || 'Erro ao criar sala')
    } finally {
      setLoading(false)
    }
  }

  const handleLookupRoom = async () => {
    setLoading(true)
    setError(null)
    try {
      await ensureAuth()

      const result = await getRoomByCode(joinCode.toUpperCase())
      if (!result.ok) throw new Error(result.error)

      setJoinRoomData(result)
    } catch (e: any) {
      setError(e.message || 'Erro ao buscar sala')
    } finally {
      setLoading(false)
    }
  }

  const handleJoinRoom = async () => {
    if (!selectedPlayerId || !joinRoomData) return
    setLoading(true)
    setError(null)
    try {
      const result = await joinRoom(joinRoomData.code, selectedPlayerId)
      if (!result.ok) throw new Error(result.error)

      setRoom(joinRoomData.room_id, joinRoomData.code, result.is_organizer, joinRoomData.format, joinRoomData.status)

      // Navigate based on status
      const status = joinRoomData.status
      if (status === 'cadastro') setView('lobby')
      else if (status === 'sorteio') setView('draft')
      else if (status === 'em_andamento') setView('championship')
      else if (status === 'encerrado') setView('finished')
    } catch (e: any) {
      setError(e.message || 'Erro ao entrar na sala')
    } finally {
      setLoading(false)
    }
  }

  return (
    <div className="min-h-screen flex flex-col items-center justify-center p-4">
      <div className="w-full max-w-md">
        {/* Logo */}
        <div className="text-center mb-10">
          <h1 className="text-5xl font-black tracking-tighter text-white">
            FC<span className="text-emerald-400">ARENA</span>
          </h1>
          <p className="text-zinc-500 text-sm mt-2 tracking-wide uppercase">
            Campeonatos entre amigos
          </p>
        </div>

        {mode === 'choose' && (
          <div className="space-y-4">
            <button
              onClick={() => setMode('create')}
              className="w-full py-4 px-6 bg-emerald-500 hover:bg-emerald-400 text-black font-bold rounded-lg transition-all text-lg"
            >
              Criar Sala
            </button>
            <button
              onClick={() => setMode('join')}
              className="w-full py-4 px-6 bg-zinc-800 hover:bg-zinc-700 text-white font-bold rounded-lg transition-all text-lg border border-zinc-700"
            >
              Entrar na Sala
            </button>
          </div>
        )}

        {mode === 'create' && (
          <div className="space-y-5">
            <button onClick={() => setMode('choose')} className="text-zinc-500 hover:text-white text-sm transition-colors">
              ← Voltar
            </button>

            <div>
              <label className="block text-zinc-400 text-sm mb-2">Seu nome (organizador)</label>
              <input
                type="text"
                value={organizerName}
                onChange={(e) => setOrganizerName(e.target.value)}
                placeholder="Ex: João"
                className="w-full bg-zinc-900 border border-zinc-700 rounded-lg px-4 py-3 text-white placeholder-zinc-600 focus:outline-none focus:border-emerald-500"
              />
            </div>

            <div className="flex items-center gap-3">
              <button
                onClick={() => setOrganizerPlays(!organizerPlays)}
                className={`w-12 h-7 rounded-full transition-colors ${organizerPlays ? 'bg-emerald-500' : 'bg-zinc-700'} relative`}
              >
                <span className={`absolute top-0.5 w-6 h-6 rounded-full bg-white transition-transform ${organizerPlays ? 'translate-x-5' : 'translate-x-0.5'}`} />
              </button>
              <span className="text-zinc-300 text-sm">Vou jogar também</span>
            </div>

            {error && <p className="text-red-400 text-sm">{error}</p>}

            <button
              onClick={handleCreate}
              disabled={loading || (organizerPlays && !organizerName.trim())}
              className="w-full py-4 px-6 bg-emerald-500 hover:bg-emerald-400 disabled:bg-zinc-700 disabled:text-zinc-500 text-black font-bold rounded-lg transition-all text-lg"
            >
              {loading ? 'Criando...' : 'Criar Sala'}
            </button>
          </div>
        )}

        {mode === 'join' && !joinRoomData && (
          <div className="space-y-5">
            <button onClick={() => setMode('choose')} className="text-zinc-500 hover:text-white text-sm transition-colors">
              ← Voltar
            </button>

            <div>
              <label className="block text-zinc-400 text-sm mb-2">Código da sala</label>
              <input
                type="text"
                value={joinCode}
                onChange={(e) => setJoinCode(e.target.value.toUpperCase())}
                placeholder="Ex: ABC123"
                maxLength={6}
                className="w-full bg-zinc-900 border border-zinc-700 rounded-lg px-4 py-3 text-white text-center text-2xl tracking-[0.3em] placeholder-zinc-600 focus:outline-none focus:border-emerald-500"
              />
            </div>

            {error && <p className="text-red-400 text-sm">{error}</p>}

            <button
              onClick={handleLookupRoom}
              disabled={loading || joinCode.length < 6}
              className="w-full py-4 px-6 bg-emerald-500 hover:bg-emerald-400 disabled:bg-zinc-700 disabled:text-zinc-500 text-black font-bold rounded-lg transition-all text-lg"
            >
              {loading ? 'Buscando...' : 'Buscar Sala'}
            </button>
          </div>
        )}

        {mode === 'join' && joinRoomData && (
          <div className="space-y-5">
            <button onClick={() => { setJoinRoomData(null); setSelectedPlayerId(null) }} className="text-zinc-500 hover:text-white text-sm transition-colors">
              ← Voltar
            </button>

            <div className="bg-zinc-900 rounded-lg p-4 border border-zinc-800">
              <p className="text-zinc-400 text-sm">Sala encontrada</p>
              <p className="text-2xl font-bold text-white tracking-widest">{joinRoomData.code}</p>
              <p className="text-zinc-500 text-sm mt-1">
                Status: {joinRoomData.status === 'cadastro' ? 'Cadastro' :
                  joinRoomData.status === 'sorteio' ? 'Sorteio' :
                  joinRoomData.status === 'em_andamento' ? 'Em andamento' : 'Encerrado'}
              </p>
            </div>

            <div>
              <label className="block text-zinc-400 text-sm mb-3">Selecione seu nome</label>
              <div className="space-y-2 max-h-60 overflow-y-auto">
                {joinRoomData.players?.map((p: any) => (
                  <button
                    key={p.id}
                    onClick={() => !p.auth_uid_set && setSelectedPlayerId(p.id)}
                    disabled={p.auth_uid_set}
                    className={`w-full text-left px-4 py-3 rounded-lg transition-all ${
                      selectedPlayerId === p.id
                        ? 'bg-emerald-500/20 border-emerald-500 text-white'
                        : p.auth_uid_set
                          ? 'bg-zinc-900/50 border-zinc-800 text-zinc-600 cursor-not-allowed'
                          : 'bg-zinc-900 border-zinc-700 text-white hover:border-zinc-500'
                    } border`}
                  >
                    <span>{p.name}</span>
                    {p.auth_uid_set && <span className="text-zinc-600 text-xs ml-2">já conectado</span>}
                    {p.is_organizer && <span className="text-amber-500 text-xs ml-2">organizador</span>}
                  </button>
                ))}
              </div>
            </div>

            {error && <p className="text-red-400 text-sm">{error}</p>}

            <button
              onClick={handleJoinRoom}
              disabled={loading || !selectedPlayerId}
              className="w-full py-4 px-6 bg-emerald-500 hover:bg-emerald-400 disabled:bg-zinc-700 disabled:text-zinc-500 text-black font-bold rounded-lg transition-all text-lg"
            >
              {loading ? 'Entrando...' : 'Entrar'}
            </button>
          </div>
        )}
      </div>
    </div>
  )
}
