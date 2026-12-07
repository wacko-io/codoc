// тонкий websocket-адаптер: подключение, валидация событий, отправка идиом и реконнект
import type { AppState, OnlineUser, ServerEvent } from "./types"

interface WsClientOptions {
  url?: string
  onEvent: (event: ServerEvent) => void
  onStatus: (status: AppState["connectionStatus"]) => void
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

function isRole(value: unknown): value is OnlineUser["role"] {
  return value === "human" || value === "bot"
}

function isChatMessage(value: unknown): boolean {
  return isRecord(value) && Number.isSafeInteger(value.id) &&
    typeof value.user === "string" && isRole(value.role) &&
    typeof value.text === "string" && typeof value.ts === "string"
}

// валидация входящего json-события сервера перед передачей в reducer
function isServerEvent(value: unknown): value is ServerEvent {
  if (!isRecord(value)) return false

  switch (value.type) {
    case "state_sync": {
      const change = value.last_change
      return Number.isSafeInteger(value.version) &&
        Array.isArray(value.blocks) && value.blocks.every(block =>
          isRecord(block) && Number.isSafeInteger(block.id) &&
          (block.kind === "heading" || block.kind === "paragraph") &&
          typeof block.text === "string"
        ) &&
        Array.isArray(value.users) && value.users.every(user =>
          isRecord(user) && typeof user.name === "string" && isRole(user.role)
        ) &&
        Array.isArray(value.messages) && value.messages.every(isChatMessage) &&
        (change === null || (
          isRecord(change) && typeof change.user === "string" && typeof change.idiom === "string" &&
          Array.isArray(change.affected_indices) && change.affected_indices.every(Number.isSafeInteger)
        ))
    }
    case "chat_event":
      return isChatMessage(value.message)
    case "bot_status_event":
      return (value.status === "thinking" || value.status === "editing" || value.status === "idle") &&
        typeof value.detail === "string"
    case "error":
      return typeof value.message === "string"
    default:
      return false
  }
}

// безопасно парсит json-кадр и проверяет его структуру через type guard
function decodeEvent(data: unknown): ServerEvent | undefined {
  if (typeof data !== "string") return

  try {
    const event: unknown = JSON.parse(data)
    if (isServerEvent(event)) return event
  } catch {
    return
  }
}

// изолированный адаптер побочных эффектов: держит ws-соединение и переподключается каждые 2 с
export function createWsClient({
  url = import.meta.env.VITE_WS_URL ?? "ws://localhost:8080/ws",
  onEvent,
  onStatus
}: WsClientOptions) {
  let socket: WebSocket | null = null
  let reconnectTimer: ReturnType<typeof setTimeout> | undefined

  function closeConnection() {
    clearTimeout(reconnectTimer)
    reconnectTimer = undefined
    const previous = socket
    socket = null
    previous?.close()
  }

  function openConnection(username: string) {
    let connection: WebSocket
    try {
      connection = new WebSocket(url)
    } catch {
      onStatus("disconnected")
      onEvent({ type: "error", message: "Не удалось открыть WebSocket-соединение" })
      return
    }

    socket = connection
    connection.onopen = () => {
      if (socket !== connection) return
      connection.send(JSON.stringify({ type: "join", user: username, role: "human" }))
      onStatus("connected")
    }
    connection.onmessage = ({ data }) => {
      if (socket !== connection) return
      const event = decodeEvent(data)
      if (event) onEvent(event)
    }
    connection.onclose = () => {
      if (socket !== connection) return
      socket = null
      reconnectTimer = setTimeout(() => {
        reconnectTimer = undefined
        openConnection(username)
      }, 2000)
      onStatus("disconnected")
    }

    onStatus("connecting")
  }

  return {
    connect(username: string) {
      closeConnection()
      openConnection(username)
    },
    sendIdiom(text: string): boolean {
      if (!socket || socket.readyState !== WebSocket.OPEN) return false
      socket.send(JSON.stringify({ type: "idiom", text }))
      return true
    },
    disconnect() {
      closeConnection()
      onStatus("disconnected")
    }
  }
}
