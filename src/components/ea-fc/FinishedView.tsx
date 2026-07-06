'use client'

import React, { useEffect, useState } from 'react'
import { getChampion, getRoomInfo } from '@/lib/api'
import { useAppStore } from '@/lib/store'

export function FinishedView() {
  const { roomId, roomCode, reset } = useAppStore()
  const [champion, setChampion] = useState<any>(null)
  const [roomInfo, setRoomInfo] = useState<any>(null)

  useEffect(() => {
    const load = async () => {
      if (!roomId) return
      try {
        const [champ, info] = await Promise.all([
          getChampion(roomId),
          getRoomInfo(roomId),
        ])
        if (champ.ok) setChampion(champ)
        setRoomInfo(info)
      } catch {}
    }
    load()
  }, [roomId])

  const standings = roomInfo?.standings || []

  return (
    <div className="min-h-screen flex flex-col items-center justify-center p-4">
      <div className="w-full max-w-md text-center">
        {/* Trophy */}
        <div className="text-7xl mb-4">🏆</div>
        <h1 className="text-3xl font-black text-white mb-2">Campeonato Encerrado!</h1>

        {champion && (
          <div className="bg-gradient-to-b from-emerald-500/10 to-transparent border border-emerald-500/30 rounded-xl p-6 mb-8">
            <p className="text-zinc-400 text-sm mb-1">Campeão</p>
            <p className="text-2xl font-bold text-emerald-400">{champion.champion_name}</p>
            {champion.team_name && (
              <p className="text-zinc-400 text-sm mt-1">com {champion.team_name}</p>
            )}
          </div>
        )}

        {/* Final Standings */}
        {standings.length > 0 && (
          <div className="bg-zinc-900 rounded-lg border border-zinc-800 overflow-hidden mb-8 text-left">
            <div className="px-4 py-3 border-b border-zinc-800">
              <h3 className="text-zinc-400 text-sm font-medium uppercase tracking-wider">Classificação Final</h3>
            </div>
            <table className="w-full text-sm">
              <tbody>
                {standings.map((s: any, idx: number) => (
                  <tr key={s.player_id} className={`border-b border-zinc-800/50 ${idx === 0 ? 'bg-emerald-500/5' : ''}`}>
                    <td className="py-2.5 px-3 text-zinc-500 w-8">{idx + 1}</td>
                    <td className="py-2.5 px-1 text-white font-medium">{s.name}</td>
                    <td className="py-2.5 px-2 text-right text-zinc-400">{s.points}pts</td>
                    <td className="py-2.5 px-2 text-right text-emerald-400">{s.wins}V</td>
                    <td className="py-2.5 px-2 text-right text-red-400">{s.losses}D</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        <p className="text-zinc-600 text-sm mb-4">Sala: {roomCode}</p>

        <button
          onClick={reset}
          className="py-3 px-8 bg-zinc-800 hover:bg-zinc-700 text-white font-bold rounded-lg transition-all border border-zinc-700"
        >
          Nova Sala
        </button>
      </div>
    </div>
  )
}
