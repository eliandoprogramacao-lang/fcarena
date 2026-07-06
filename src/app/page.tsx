'use client'

import { useEffect } from 'react'
import { useAppStore } from '@/lib/store'
import { getSession } from '@/lib/api'
import { HomeView } from '@/components/ea-fc/HomeView'
import { LobbyView } from '@/components/ea-fc/LobbyView'
import { DraftView } from '@/components/ea-fc/DraftView'
import { ChampionshipView } from '@/components/ea-fc/ChampionshipView'
import { FinishedView } from '@/components/ea-fc/FinishedView'

export default function Home() {
  const { currentView, setAuth, roomId } = useAppStore()

  // Restore auth session on mount (Supabase persists session in localStorage)
  useEffect(() => {
    const init = async () => {
      try {
        const session = await getSession()
        if (session?.user) {
          setAuth(session.user.id, session.access_token)
        }
      } catch {
        // Not authenticated yet, will auth on action
      }
    }
    init()
  }, [setAuth])

  const views: Record<string, React.ReactNode> = {
    home: <HomeView />,
    lobby: <LobbyView />,
    draft: <DraftView />,
    championship: <ChampionshipView />,
    finished: <FinishedView />,
  }

  // If we have a roomId persisted but no session yet, show loading
  // The view will render once the session is restored by the effect above
  return (
    <main className="min-h-screen bg-zinc-950 text-white">
      {views[currentView] || <HomeView />}
    </main>
  )
}
