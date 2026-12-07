// иммутабельные типы документа, чата, событий сервера и состояния приложения
export type BlockKind = "heading" | "paragraph"
type Role = "human" | "bot"

export interface DocumentBlock {
  readonly id: number
  readonly kind: BlockKind
  readonly text: string
}

export interface OnlineUser {
  readonly name: string
  readonly role: Role
}

export interface ChatMessage {
  readonly id: number
  readonly user: string
  readonly role: Role
  readonly text: string
  readonly ts: string
}

export interface LastChange {
  readonly user: string
  readonly idiom: string
  readonly affected_indices: readonly number[]
}

export interface BotStatus {
  readonly status: "thinking" | "editing" | "idle"
  readonly detail: string
}

export type ServerEvent =
  | {
      readonly type: "state_sync"
      readonly version: number
      readonly blocks: readonly DocumentBlock[]
      readonly users: readonly OnlineUser[]
      readonly messages: readonly ChatMessage[]
      readonly last_change: LastChange | null
    }
  | { readonly type: "chat_event"; readonly message: ChatMessage }
  | ({ readonly type: "bot_status_event" } & BotStatus)
  | { readonly type: "error"; readonly message: string }

export interface AppState {
  readonly connectionStatus: "disconnected" | "connecting" | "connected"
  readonly username: string
  readonly version: number
  readonly blocks: readonly DocumentBlock[]
  readonly users: readonly OnlineUser[]
  readonly messages: readonly ChatMessage[]
  readonly lastChange: LastChange | null
  readonly botStatus: BotStatus
  readonly lastError: string | null
  readonly toast: string | null
}
