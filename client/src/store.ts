// функциональное управление состоянием клиента: начальное состояние и чистый редьюсер
import type { AppState, LastChange, ServerEvent } from "./types"

export const USERNAME_STORAGE_KEY = "codoc.username"

// sessionStorage вместо localStorage, чтобы две вкладки на одном ноутбуке входили под разными именами
function readUsername(): string {
  try {
    return globalThis.sessionStorage?.getItem(USERNAME_STORAGE_KEY) ?? ""
  } catch {
    return ""
  }
}

export const initialState: AppState = {
  connectionStatus: "disconnected",
  username: readUsername(),
  version: 0,
  blocks: [],
  users: [],
  messages: [],
  lastChange: null,
  botStatus: { status: "idle", detail: "" },
  lastError: null,
  toast: null
}

export type AppAction =
  | { type: "WS_STATUS"; status: AppState["connectionStatus"] }
  | { type: "SERVER_EVENT"; event: ServerEvent }
  | { type: "SET_USER"; username: string }
  | { type: "CLEAR_ERROR" }
  | { type: "DISMISS_TOAST" }

// проверяем, изменился ли lastChange, чтобы не перезапускать подсветку блока на лишних state_sync
function sameChange(previous: LastChange | null, incoming: LastChange | null): boolean {
  if (!previous || !incoming) return previous === incoming
  return previous.user === incoming.user && previous.idiom === incoming.idiom &&
    previous.affected_indices.length === incoming.affected_indices.length &&
    previous.affected_indices.every((id, index) => id === incoming.affected_indices[index])
}

// иммутабельно применяет входящее событие сервера к состоянию
function applyServerEvent(state: AppState, event: ServerEvent): AppState {
  switch (event.type) {
    case "state_sync":
      return {
        ...state,
        version: event.version,
        blocks: event.blocks,
        users: event.users,
        messages: event.messages,
        lastChange: state.version === event.version && sameChange(state.lastChange, event.last_change)
          ? state.lastChange
          : event.last_change
      }
    case "chat_event":
      return { ...state, messages: [...state.messages, event.message] }
    case "bot_status_event":
      return { ...state, botStatus: { status: event.status, detail: event.detail } }
    case "error":
      return { ...state, lastError: event.message, toast: event.message }
  }
}

// чистый редьюсер: возвращает новый объект состояния без мутаций (фп-стиль)
export function appReducer(state: AppState, action: AppAction): AppState {
  switch (action.type) {
    case "WS_STATUS":
      return { ...state, connectionStatus: action.status }
    case "SERVER_EVENT":
      return applyServerEvent(state, action.event)
    case "SET_USER":
      return { ...state, username: action.username }
    case "CLEAR_ERROR":
      return { ...state, lastError: null }
    case "DISMISS_TOAST":
      return { ...state, toast: null }
  }
}
