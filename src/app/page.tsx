'use client'

import { useEffect } from 'react'
import { useAppStore } from '@/lib/store'
import { signInAnonymously, getSession } from '@/lib/api'
import { HomeView } from '@/components/ea-fc/HomeView'
import { LobbyView } from '@/components/ea-fc/LobbyView'
import { DraftView } from '@/components/ea-fc/DraftView'
import { ChampionshipView } from '@/components/ea-fc/ChampionshipView'
import { FinishedView } from '@/components/ea-fc/FinishedView'

export default function Home() {
  const { currentView, setAuth, setView } = useAppStore()

  // Auto-authenticate on mount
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

  return (
    <main className="min-h-screen bg-zinc-950 text-white">
      {views[currentView] || <HomeView />}
    </main>
  )
}
