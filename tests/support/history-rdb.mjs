import { readFile } from 'node:fs/promises'
import { stripTypeScriptTypes } from 'node:module'

const source = await readFile(new URL('../../entry/src/main/ets/platform/History.ets', import.meta.url), 'utf8')
const code = stripTypeScriptTypes(source.slice(source.indexOf('export interface Settings')).replace(/export /g, ''))
const makeHistory = Function('relationalStore', 'preferences', code + '\nreturn History')

export function historyPlatform(writer, { reader = writer, beforeExecute } = {}) {
  const query = (connection, sql, args) => {
    const rows = connection.prepare(sql).all(...args).map(row => Object.values(row))
    let index = -1
    return {
      goToNextRow: () => ++index < rows.length,
      getLong: column => rows[index][column],
      getString: column => rows[index][column],
      close() {}
    }
  }
  const execute = async (sql, args = []) => {
    if (beforeExecute) await beforeExecute(sql, args)
    return writer.prepare(sql).run(...args)
  }
  const store = {
    beginTransaction: () => writer.exec('BEGIN IMMEDIATE'),
    commit: () => writer.exec('COMMIT'),
    rollBack: () => writer.exec('ROLLBACK'),
    executeSql: execute,
    querySql: async (sql, args = []) => query(reader, sql, args),
    createTransaction: async ({ transactionType }) => {
      if (transactionType !== 1) throw new Error('expected an immediate write transaction')
      writer.exec('BEGIN IMMEDIATE')
      return {
        execute,
        querySql: async (sql, args = []) => query(writer, sql, args),
        commit: async () => writer.exec('COMMIT'),
        rollback: async () => writer.exec('ROLLBACK')
      }
    }
  }
  const prefs = new Map()
  return makeHistory(
    { SecurityLevel: { S3: 3 }, TransactionType: { IMMEDIATE: 1 }, getRdbStore: async () => store },
    {
      getPreferencesSync: () => ({
        getSync: (key, fallback) => prefs.get(key) ?? fallback,
        putSync: (key, value) => prefs.set(key, value),
        flush: async () => {}
      })
    }
  )
}
