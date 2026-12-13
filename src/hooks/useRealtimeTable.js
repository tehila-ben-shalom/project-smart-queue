import { useEffect, useEffectEvent } from 'react'
import { subscribeToTable } from '../services/realtimeService.js'

/**
 * Listen to realtime changes on a table for as long as the component is mounted.
 *
 * @param {'queues' | 'tickets'} table
 * @param {(payload: object) => void} onChange
 * @param {{ event?: '*' | 'INSERT' | 'UPDATE' | 'DELETE', filter?: string, enabled?: boolean }} [options]
 */
export function useRealtimeTable(table, onChange, { event = '*', filter, enabled = true } = {}) {
  const handleChange = useEffectEvent(onChange)

  useEffect(() => {
    if (!enabled) return undefined

    return subscribeToTable({
      table,
      event,
      filter,
      onChange: (payload) => handleChange(payload),
    })
  }, [table, event, filter, enabled])
}
