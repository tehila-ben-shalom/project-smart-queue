import { supabase } from './supabaseClient.js'

let channelCounter = 0

/**
 * Subscribe to database changes on a table. RLS applies: a user only receives
 * inserts and updates for rows they are allowed to read.
 *
 * @param {object} options
 * @param {'queues' | 'tickets'} options.table
 * @param {'*' | 'INSERT' | 'UPDATE' | 'DELETE'} [options.event]
 * @param {string} [options.filter] For example: `queue_id=eq.<uuid>`
 * @param {(payload: object) => void} options.onChange
 * @param {(status: string, error?: Error) => void} [options.onStatus]
 * @returns {() => void} Unsubscribe function
 */
export function subscribeToTable({ table, event = '*', filter, onChange, onStatus }) {
  // Unique name, so several subscribers to the same table never share a channel.
  channelCounter += 1

  const channel = supabase
    .channel(`db-${table}-${channelCounter}`)
    .on(
      'postgres_changes',
      { event, schema: 'public', table, ...(filter && { filter }) },
      onChange,
    )
    .subscribe(onStatus)

  return () => {
    supabase.removeChannel(channel)
  }
}
