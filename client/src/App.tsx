import { useCallback, useEffect, useReducer, useRef, useState } from "react"
import type { FormEvent, SyntheticEvent } from "react"
import { BlockEditor } from "./components/BlockEditor"
import { ChatPanel } from "./components/ChatPanel"
import { HeaderBar } from "./components/HeaderBar"
import { IdiomBar } from "./components/IdiomBar"
import { ToastStack } from "./components/ToastStack"
import type { ToastItem, ToastTone } from "./components/ToastStack"
import { idiomUndo } from "./idioms"
import { USERNAME_STORAGE_KEY, appReducer, initialState } from "./store"
import type { DocumentBlock } from "./types"
import { createWsClient } from "./ws"

function persistUsername(name: string): void {
  try {
    globalThis.sessionStorage?.setItem(USERNAME_STORAGE_KEY, name)
  } catch {
    // sessionStorage unavailable
  }
}

export function blocksToMarkdown(blocks: readonly DocumentBlock[]): string {
  const sections = blocks.map(block =>
    block.kind === "heading" ? `# ${block.text}` : block.text
  )
  return sections.length > 0 ? `${sections.join("\n\n")}\n` : ""
}

export function App() {
  const [state, dispatch] = useReducer(appReducer, initialState)
  const [isNameModalOpen, setIsNameModalOpen] = useState(!initialState.username)
  const [nameDraft, setNameDraft] = useState(initialState.username)
  const [toasts, setToasts] = useState<readonly ToastItem[]>([])
  const toastIdRef = useRef(1)
  const dialogRef = useRef<HTMLDialogElement>(null)
  const wsRef = useRef<ReturnType<typeof createWsClient> | null>(null)

  const pushToast = useCallback((tone: ToastTone, text: string) => {
    const id = toastIdRef.current++
    setToasts(prev => [...prev.slice(-3), { id, tone, text }])
  }, [])

  const dismissToast = useCallback((id: number) => {
    setToasts(prev => prev.filter(item => item.id !== id))
  }, [])

  useEffect(() => {
    const client = createWsClient({
      onEvent: event => dispatch({ type: "SERVER_EVENT", event }),
      onStatus: status => dispatch({ type: "WS_STATUS", status })
    })
    wsRef.current = client
    return () => {
      client.disconnect()
      wsRef.current = null
    }
  }, [])

  useEffect(() => {
    if (!state.username) return
    wsRef.current?.connect(state.username)
  }, [state.username])

  useEffect(() => {
    const dialog = dialogRef.current
    if (!dialog) return

    if (isNameModalOpen && !dialog.open) {
      dialog.showModal()
    } else if (!isNameModalOpen && dialog.open) {
      dialog.close()
    }
  }, [isNameModalOpen])

  function handleOpenRename() {
    setNameDraft(state.username)
    setIsNameModalOpen(true)
  }

  function handleNameSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const trimmed = nameDraft.trim()
    if (!trimmed) return

    persistUsername(trimmed)
    dispatch({ type: "SET_USER", username: trimmed })
    setIsNameModalOpen(false)
  }

  function handleDialogCancel(event: SyntheticEvent<HTMLDialogElement>) {
    if (!state.username) {
      event.preventDefault()
      return
    }
    setIsNameModalOpen(false)
  }

  useEffect(() => {
    if (!state.toast) return
    pushToast("danger", state.toast)
    dispatch({ type: "DISMISS_TOAST" })
  }, [state.toast, pushToast])

  useEffect(() => {
    function handleGlobalKeyDown(event: KeyboardEvent) {
      if (isNameModalOpen || (!event.ctrlKey && !event.metaKey) || event.altKey) {
        return
      }
      const key = event.key.toLowerCase()
      if (key === "k") {
        event.preventDefault()
        document.getElementById("codoc-idiom-input")?.focus()
      } else if (key === "m") {
        event.preventDefault()
        document.getElementById("codoc-chat-input")?.focus()
      }
    }

    window.addEventListener("keydown", handleGlobalKeyDown)
    return () => window.removeEventListener("keydown", handleGlobalKeyDown)
  }, [isNameModalOpen])

  function handleSendIdiom(idiom: string) {
    wsRef.current?.sendIdiom(idiom)
  }

  function handleExportMarkdown() {
    if (state.blocks.length === 0) return
    const markdown = blocksToMarkdown(state.blocks)
    const blob = new Blob([markdown], { type: "text/markdown;charset=utf-8" })
    const url = URL.createObjectURL(blob)
    const link = document.createElement("a")
    link.href = url
    link.download = "codoc-document.md"
    document.body.appendChild(link)
    link.click()
    link.remove()
    URL.revokeObjectURL(url)
    pushToast("success", "Экспортировано в codoc-document.md")
  }

  return (
    <div className="app-shell">
      <HeaderBar
        username={state.username}
        connectionStatus={state.connectionStatus}
        users={state.users}
        canExport={state.blocks.length > 0}
        onExportMarkdown={handleExportMarkdown}
        onChangeName={handleOpenRename}
      />

      <main className="workspace-grid">
        <section className="editor-pane" aria-label="Редактор документа">
          <div className="pane-header">
            <div className="pane-header-left">
              <h2 className="pane-title">Документ</h2>
              <button
                type="button"
                className="btn btn--icon-text"
                disabled={state.connectionStatus !== "connected" || state.version <= 1}
                onClick={() => handleSendIdiom(idiomUndo())}
                title="Отменить последнее изменение (STM Undo)"
                aria-label="Отменить последнее изменение"
              >
                <span aria-hidden="true">↶</span>
                <span>Отменить</span>
              </button>
            </div>
            <span className="pane-meta">
              блоков: {state.blocks.length} ·{" "}
              <span title="Ревизия документа в STM">v{state.version}</span> ·{" "}
              <kbd className="kbd">Ctrl+K</kbd> идиомы
            </span>
          </div>

          <div className="pane-body scroll-area">
            <BlockEditor
              blocks={state.blocks}
              version={state.version}
              lastChange={state.lastChange}
              username={state.username}
              isConnecting={state.connectionStatus === "connecting"}
              disabled={state.connectionStatus !== "connected"}
              onSendIdiom={handleSendIdiom}
            />
          </div>

          <div className="pane-footer">
            <IdiomBar
              disabled={state.connectionStatus !== "connected"}
              onSendIdiom={handleSendIdiom}
            />
          </div>
        </section>

        <aside className="chat-pane" aria-label="Чат и бот">
          <div className="pane-header">
            <h2 className="pane-title">Чат и @bot</h2>
            <span className="pane-meta">
              сообщений: {state.messages.length} · <kbd className="kbd">Ctrl+M</kbd> чат
            </span>
          </div>

          <ChatPanel
            messages={state.messages}
            username={state.username}
            botStatus={state.botStatus}
            disabled={state.connectionStatus !== "connected"}
            onSendIdiom={handleSendIdiom}
          />
        </aside>
      </main>

      <ToastStack
        toasts={toasts}
        suppressed={isNameModalOpen}
        onDismiss={dismissToast}
      />

      <dialog
        ref={dialogRef}
        className="user-dialog"
        aria-labelledby="user-dialog-title"
        onCancel={handleDialogCancel}
      >
        <form className="dialog-body" onSubmit={handleNameSubmit}>
          <h1 id="user-dialog-title" className="dialog-title">
            {state.username ? "Сменить имя" : "Вход в codoc"}
          </h1>
          <p className="dialog-subtitle">
            Имя отобразится у всех участников документа и в чате.
          </p>

          <div className="field-group">
            <label htmlFor="codoc-username" className="field-label">
              Ваше имя
            </label>
            <input
              id="codoc-username"
              type="text"
              className="text-input"
              value={nameDraft}
              onChange={event => setNameDraft(event.target.value)}
              placeholder="Например, Матвеев"
              maxLength={32}
              required
              autoFocus
            />
          </div>

          <div className="dialog-actions">
            {state.username && (
              <button
                type="button"
                className="btn btn--ghost"
                onClick={() => setIsNameModalOpen(false)}
              >
                Отмена
              </button>
            )}
            <button type="submit" className="btn btn--primary">
              {state.username ? "Сохранить" : "Подключиться"}
            </button>
          </div>
        </form>
      </dialog>
    </div>
  )
}