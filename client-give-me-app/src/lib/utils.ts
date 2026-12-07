export const isPresent = (data: unknown): boolean => {
  if (data == null) return false
  if (typeof data === 'string' || Array.isArray(data)) return data.length > 0
  if (typeof data === 'object') return Object.keys(data as object).length > 0
  return true
}

/** Групування масиву за ключем обʼєкта. */
export function groupBy<T extends object>(items: T[], key: keyof T): Record<string, T[]> {
  return items.reduce<Record<string, T[]>>((acc, item) => {
    const k = String(item[key] ?? '')
    ;(acc[k] ??= []).push(item)
    return acc
  }, {})
}
